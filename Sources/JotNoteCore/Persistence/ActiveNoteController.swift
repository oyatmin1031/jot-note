import Foundation

/// Observable save state of the Active Note.
public enum ActiveNoteSaveStatus: Equatable {
    case idle
    case saving
    case saved
    case failed(String)

    public var displayText: String {
        switch self {
        case .idle:
            return ""
        case .saving:
            return "Saving…"
        case .saved:
            return "Saved"
        case .failed:
            return "Save Failed"
        }
    }
}

/// Snapshot emitted whenever Active Note metadata, content, or save status changes.
public struct ActiveNoteState: Equatable {
    public let noteURL: URL?
    public let text: String
    public let saveStatus: ActiveNoteSaveStatus
    public let displayTitle: String

    public init(
        noteURL: URL?,
        text: String,
        saveStatus: ActiveNoteSaveStatus,
        displayTitle: String? = nil
    ) {
        self.noteURL = noteURL
        self.text = text
        self.saveStatus = saveStatus
        self.displayTitle = displayTitle ?? noteURL?.lastPathComponent ?? "Untitled"
    }
}

/// Owns the Active Note lifecycle: restoration, lazy file creation, debounced atomic autosave,
/// IME-safe debounced renaming, flush, and cleanup.
@MainActor
public final class ActiveNoteController {
    public nonisolated static let defaultAutosaveDelay: TimeInterval = 0.25
    public nonisolated static let defaultRenameDelay: TimeInterval = 0.40

    public var onStateDidChange: ((ActiveNoteState) -> Void)?
    public var onTextReloaded: ((String) -> Void)?
    public var isComposingIME: () -> Bool

    public private(set) var activeNoteURL: URL?
    public private(set) var text: String = ""
    public private(set) var saveStatus: ActiveNoteSaveStatus = .idle

    private let preferences: PreferencesStore
    public let folderManager: NoteFolderManager
    private let autosaveScheduler: DebounceScheduler
    private let renameScheduler: DebounceScheduler
    private let fileWatcher: ActiveNoteFileWatching
    private let autosaveDelay: TimeInterval
    private let renameDelay: TimeInterval
    private let now: () -> Date
    private var hasPendingWrite = false
    private var hasPendingRename = false
    private var isPerformingSelfWrite = false
    private var noteCreationDate: Date?
    private var liveDerivedTitle: String?

    public init(
        preferences: PreferencesStore,
        folderManager: NoteFolderManager? = nil,
        autosaveScheduler: DebounceScheduler? = nil,
        renameScheduler: DebounceScheduler? = nil,
        fileWatcher: ActiveNoteFileWatching? = nil,
        autosaveDelay: TimeInterval = ActiveNoteController.defaultAutosaveDelay,
        renameDelay: TimeInterval = ActiveNoteController.defaultRenameDelay,
        isComposingIME: @escaping () -> Bool = { false },
        now: @escaping () -> Date = Date.init
    ) {
        self.preferences = preferences
        self.folderManager = folderManager ?? NoteFolderManager(preferences: preferences)
        self.autosaveScheduler = autosaveScheduler ?? DispatchDebounceScheduler()
        self.renameScheduler = renameScheduler ?? DispatchDebounceScheduler()
        self.fileWatcher = fileWatcher ?? ActiveNoteFileWatcher()
        self.autosaveDelay = autosaveDelay
        self.renameDelay = renameDelay
        self.isComposingIME = isComposingIME
        self.now = now
    }

    public var currentState: ActiveNoteState {
        let resolvedTitle = liveDerivedTitle ?? activeNoteURL?.lastPathComponent ?? "Untitled"
        return ActiveNoteState(
            noteURL: activeNoteURL,
            text: text,
            saveStatus: saveStatus,
            displayTitle: resolvedTitle
        )
    }

    /// Ensures the Note Folder exists and restores the last Active Note if its `.md` file still exists in the folder.
    public func restoreActiveNote() throws {
        try folderManager.ensureNoteFolderExists()
        autosaveScheduler.cancel()
        renameScheduler.cancel()
        hasPendingWrite = false
        hasPendingRename = false
        liveDerivedTitle = nil
        noteCreationDate = nil

        if let savedPath = preferences.activeNotePath {
            let candidateURL = URL(fileURLWithPath: savedPath).standardizedFileURL
            if folderManager.contains(candidateURL),
               FileManager.default.fileExists(atPath: candidateURL.path),
               let loadedText = try? folderManager.readNote(at: candidateURL) {
                activeNoteURL = candidateURL
                text = loadedText
                noteCreationDate = creationDate(for: candidateURL)
                saveStatus = .saved
                startWatchingActiveNote(at: candidateURL)
                emitState(reloadEditorText: true)
                return
            }
        }

        fileWatcher.stopWatching()
        preferences.activeNotePath = nil
        activeNoteURL = nil
        text = ""
        saveStatus = .idle
        emitState(reloadEditorText: true)
    }

    /// Called whenever the user edits Markdown text in the editor.
    public func editorTextDidChange(_ newText: String) {
        text = newText

        if activeNoteURL == nil && newText.isEmpty {
            autosaveScheduler.cancel()
            renameScheduler.cancel()
            hasPendingWrite = false
            hasPendingRename = false
            liveDerivedTitle = nil
            noteCreationDate = nil
            saveStatus = .idle
            emitState(reloadEditorText: false)
            return
        }

        if newText.isEmpty {
            renameScheduler.cancel()
            hasPendingRename = false
            liveDerivedTitle = "Untitled"
        } else {
            let creationDate = ensureCreationDate()
            let derivedBase = NoteFilenameDeriver.deriveBaseName(from: newText, fallbackDate: creationDate)
            let derivedFilename = "\(derivedBase).md"

            if let currentURL = activeNoteURL {
                let currentBase = currentURL.deletingPathExtension().lastPathComponent
                if derivedBase != currentBase {
                    hasPendingRename = true
                    liveDerivedTitle = derivedFilename
                    renameScheduler.schedule(after: renameDelay) { [weak self] in
                        self?.performPendingRename()
                    }
                } else {
                    hasPendingRename = false
                    renameScheduler.cancel()
                    liveDerivedTitle = nil
                }
            } else {
                liveDerivedTitle = derivedFilename
                hasPendingRename = isComposingIME()
            }
        }

        hasPendingWrite = true
        saveStatus = .saving
        emitState(reloadEditorText: false)

        autosaveScheduler.schedule(after: autosaveDelay) { [weak self] in
            self?.performAutosaveWrite()
        }
    }

    /// Notifies the controller that IME composition ended so any deferred rename can be scheduled.
    public func imeCompositionDidEnd() {
        guard hasPendingRename, !isComposingIME(), !text.isEmpty else { return }
        renameScheduler.schedule(after: renameDelay) { [weak self] in
            self?.performPendingRename()
        }
    }

    /// Flushes any pending edits and renames immediately (or deletes the empty file if cleared).
    public func handlePanelWillHide() {
        flush()
    }

    /// Flushes any pending edits and renames immediately on app termination (or deletes the empty file if cleared).
    public func handleApplicationWillTerminate() {
        flush()
    }

    /// Flushes or cleans up the current Active Note, then switches to a fresh empty Note.
    public func startNewNote() {
        flush()
        resetToFreshEmptyNote()
    }

    /// Flushes the current Active Note, switches to `newFolderURL` (leaving old Notes untouched),
    /// ensures the new Note Folder exists, and starts a fresh empty Active Note there.
    public func switchNoteFolder(to newFolderURL: URL) throws {
        let targetURL = newFolderURL.standardizedFileURL
        if targetURL.resolvingSymlinksInPath().standardizedFileURL == folderManager.noteFolderURL {
            try folderManager.ensureNoteFolderExists()
            return
        }

        flush()

        let previousPath = preferences.noteFolderPath
        preferences.noteFolderPath = targetURL.path
        do {
            try folderManager.ensureNoteFolderExists()
        } catch {
            preferences.noteFolderPath = previousPath
            throw error
        }

        resetToFreshEmptyNote()
    }

    private func resetToFreshEmptyNote() {
        autosaveScheduler.cancel()
        renameScheduler.cancel()
        fileWatcher.stopWatching()
        activeNoteURL = nil
        text = ""
        hasPendingWrite = false
        hasPendingRename = false
        liveDerivedTitle = nil
        noteCreationDate = nil
        preferences.activeNotePath = nil
        saveStatus = .idle
        emitState(reloadEditorText: true)
    }

    /// Reconciles disk changes for the Active Note (reloading external edits when idle,
    /// suppressing self-writes, and preserving in-memory text if deleted externally).
    public func checkExternalFileChanges() {
        guard !isPerformingSelfWrite, let currentURL = activeNoteURL else { return }

        if !FileManager.default.fileExists(atPath: currentURL.path) {
            fileWatcher.stopWatching()
            renameScheduler.cancel()
            hasPendingRename = false
            activeNoteURL = nil
            preferences.activeNotePath = nil
            hasPendingWrite = !text.isEmpty
            liveDerivedTitle = text.isEmpty
                ? nil
                : NoteFilenameDeriver.deriveFilename(from: text, fallbackDate: ensureCreationDate())
            saveStatus = .idle
            emitState(reloadEditorText: false)
            return
        }

        guard !hasPendingWrite, !hasPendingRename, !isComposingIME() else { return }
        guard let diskText = try? folderManager.readNote(at: currentURL) else { return }
        guard diskText != text else { return }

        text = diskText
        hasPendingWrite = false
        hasPendingRename = false
        liveDerivedTitle = nil
        saveStatus = .saved
        emitState(reloadEditorText: true)
    }

    /// Flushes pending edits and pending renames synchronously to disk, deleting the file if the Note is empty.
    public func flush() {
        autosaveScheduler.cancel()
        renameScheduler.cancel()

        if text.isEmpty {
            deleteActiveNoteFileIfNeeded()
            hasPendingWrite = false
            hasPendingRename = false
            liveDerivedTitle = nil
            noteCreationDate = nil
            saveStatus = .idle
            emitState(reloadEditorText: false)
            return
        }

        if hasPendingWrite || activeNoteURL == nil {
            performAutosaveWrite(ignoreIMEGuard: true)
        }
        if hasPendingRename {
            performPendingRename(ignoreIMEGuard: true)
        }
    }

    private func performAutosaveWrite(ignoreIMEGuard: Bool = false) {
        isPerformingSelfWrite = true
        defer { isPerformingSelfWrite = false }

        guard !text.isEmpty else {
            if let existingURL = activeNoteURL {
                do {
                    try folderManager.writeAtomically("", to: existingURL)
                    startWatchingActiveNote(at: existingURL)
                    hasPendingWrite = false
                    saveStatus = .saved
                    emitState(reloadEditorText: false)
                } catch {
                    saveStatus = .failed(error.localizedDescription)
                    emitState(reloadEditorText: false)
                }
            } else {
                hasPendingWrite = false
                saveStatus = .idle
                emitState(reloadEditorText: false)
            }
            return
        }

        do {
            let targetURL: URL
            if let existingURL = activeNoteURL {
                targetURL = existingURL
            } else {
                let creationDate = ensureCreationDate()
                if !ignoreIMEGuard && isComposingIME() {
                    targetURL = try folderManager.allocateNewNoteURL(at: creationDate)
                    hasPendingRename = true
                } else {
                    let derivedBase = NoteFilenameDeriver.deriveBaseName(from: text, fallbackDate: creationDate)
                    targetURL = try folderManager.resolveUniqueNoteURL(baseName: derivedBase, excluding: nil)
                    hasPendingRename = false
                    liveDerivedTitle = nil
                }
                activeNoteURL = targetURL
            }

            try folderManager.writeAtomically(text, to: targetURL)
            startWatchingActiveNote(at: targetURL)
            preferences.activeNotePath = targetURL.path
            hasPendingWrite = false
            saveStatus = .saved
            emitState(reloadEditorText: false)
        } catch {
            saveStatus = .failed(error.localizedDescription)
            emitState(reloadEditorText: false)
        }
    }

    private func performPendingRename(ignoreIMEGuard: Bool = false) {
        guard (ignoreIMEGuard || !isComposingIME()), hasPendingRename, !text.isEmpty, let currentURL = activeNoteURL else {
            return
        }

        let creationDate = ensureCreationDate()
        let derivedBase = NoteFilenameDeriver.deriveBaseName(from: text, fallbackDate: creationDate)

        isPerformingSelfWrite = true
        defer { isPerformingSelfWrite = false }

        do {
            let targetURL = try folderManager.resolveUniqueNoteURL(baseName: derivedBase, excluding: currentURL)
            if targetURL.path != currentURL.path {
                fileWatcher.stopWatching()
                try folderManager.renameNote(from: currentURL, to: targetURL)
                activeNoteURL = targetURL
                preferences.activeNotePath = targetURL.path
                startWatchingActiveNote(at: targetURL)
            }
            hasPendingRename = false
            liveDerivedTitle = nil
            emitState(reloadEditorText: false)
        } catch {
            saveStatus = .failed(error.localizedDescription)
            emitState(reloadEditorText: false)
        }
    }

    private func startWatchingActiveNote(at url: URL) {
        fileWatcher.startWatching(url: url) { [weak self] in
            self?.checkExternalFileChanges()
        }
    }

    private func ensureCreationDate() -> Date {
        if let noteCreationDate {
            return noteCreationDate
        }
        let date = now()
        noteCreationDate = date
        return date
    }

    private func creationDate(for url: URL) -> Date {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.creationDate] as? Date) ?? now()
    }

    private func deleteActiveNoteFileIfNeeded() {
        fileWatcher.stopWatching()
        guard let existingURL = activeNoteURL else {
            preferences.activeNotePath = nil
            return
        }
        try? folderManager.deleteNoteIfExists(at: existingURL)
        activeNoteURL = nil
        preferences.activeNotePath = nil
    }

    private func emitState(reloadEditorText: Bool) {
        if reloadEditorText {
            onTextReloaded?(text)
        }
        onStateDidChange?(currentState)
    }
}
