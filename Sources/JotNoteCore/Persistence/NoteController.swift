import Foundation

/// Why a file could not be opened as a Note.
public enum NoteOpenError: Error, Equatable, LocalizedError {
    case outsideNoteFolder

    public var errorDescription: String? {
        switch self {
        case .outsideNoteFolder:
            return "Only Markdown files inside the Note Folder can be opened."
        }
    }
}

/// Observable save state of a Note.
public enum NoteSaveStatus: Equatable {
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

/// Snapshot emitted whenever a Note's metadata, content, or save status changes.
public struct NoteState: Equatable {
    public let noteURL: URL?
    public let text: String
    public let saveStatus: NoteSaveStatus
    public let displayTitle: String
    /// Whether the Note Title is explicit (fixed) rather than derived from the first meaningful line.
    public let isTitleExplicit: Bool

    public init(
        noteURL: URL?,
        text: String,
        saveStatus: NoteSaveStatus,
        displayTitle: String? = nil,
        isTitleExplicit: Bool = false
    ) {
        self.noteURL = noteURL
        self.text = text
        self.saveStatus = saveStatus
        self.displayTitle = displayTitle ?? noteURL?.lastPathComponent ?? "Untitled"
        self.isTitleExplicit = isTitleExplicit
    }

    /// The Note Title without the `.md` extension, as shown and edited in the header.
    public var titleBaseName: String {
        displayTitle.lowercased().hasSuffix(".md") ? String(displayTitle.dropLast(3)) : displayTitle
    }
}

/// Owns one Note's lifecycle (the Capture Panel's Active Note, or a Note Window's Note): restoration,
/// lazy file creation, debounced atomic autosave, IME-safe debounced renaming for derived Note Titles,
/// explicit Note Titles, flush, and cleanup.
@MainActor
public final class NoteController {
    public nonisolated static let defaultAutosaveDelay: TimeInterval = 0.25
    public nonisolated static let defaultRenameDelay: TimeInterval = 0.40

    public var onStateDidChange: ((NoteState) -> Void)?
    public var onTextReloaded: ((String) -> Void)?
    public var isComposingIME: () -> Bool

    public private(set) var noteURL: URL?
    public private(set) var text: String = ""
    public private(set) var saveStatus: NoteSaveStatus = .idle
    public private(set) var isTitleExplicit = false

    private let preferences: PreferencesStore
    private let locationStore: NoteLocationStore
    /// Base filename of an explicit Note Title (kept even while the file does not exist yet or was deleted).
    private var explicitBaseName: String?
    public let folderManager: NoteFolderManager
    private let autosaveScheduler: DebounceScheduler
    private let renameScheduler: DebounceScheduler
    private let fileWatcher: NoteFileWatching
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
        fileWatcher: NoteFileWatching? = nil,
        autosaveDelay: TimeInterval = NoteController.defaultAutosaveDelay,
        renameDelay: TimeInterval = NoteController.defaultRenameDelay,
        isComposingIME: @escaping () -> Bool = { false },
        now: @escaping () -> Date = Date.init,
        locationStore: NoteLocationStore? = nil
    ) {
        self.preferences = preferences
        self.locationStore = locationStore ?? ActiveNoteLocationStore(preferences: preferences)
        self.folderManager = folderManager ?? NoteFolderManager(preferences: preferences)
        self.autosaveScheduler = autosaveScheduler ?? DispatchDebounceScheduler()
        self.renameScheduler = renameScheduler ?? DispatchDebounceScheduler()
        self.fileWatcher = fileWatcher ?? NoteFileWatcher()
        self.autosaveDelay = autosaveDelay
        self.renameDelay = renameDelay
        self.isComposingIME = isComposingIME
        self.now = now
    }

    public var currentState: NoteState {
        let resolvedTitle = liveDerivedTitle ?? noteURL?.lastPathComponent ?? "Untitled"
        return NoteState(
            noteURL: noteURL,
            text: text,
            saveStatus: saveStatus,
            displayTitle: resolvedTitle,
            isTitleExplicit: isTitleExplicit
        )
    }

    /// Ensures the Note Folder exists and restores the last Active Note if its `.md` file still exists in the folder.
    public func restore() throws {
        try folderManager.ensureNoteFolderExists()
        autosaveScheduler.cancel()
        renameScheduler.cancel()
        hasPendingWrite = false
        hasPendingRename = false
        liveDerivedTitle = nil
        noteCreationDate = nil

        if let savedPath = locationStore.notePath {
            let candidateURL = URL(fileURLWithPath: savedPath).standardizedFileURL
            if folderManager.contains(candidateURL),
               FileManager.default.fileExists(atPath: candidateURL.path),
               let loadedText = try? folderManager.readNote(at: candidateURL) {
                noteURL = candidateURL
                text = loadedText
                noteCreationDate = creationDate(for: candidateURL)
                saveStatus = .saved
                isTitleExplicit = locationStore.isTitleExplicit
                explicitBaseName = isTitleExplicit ? candidateURL.deletingPathExtension().lastPathComponent : nil
                startWatchingActiveNote(at: candidateURL)
                emitState(reloadEditorText: true)
                return
            }
        }

        fileWatcher.stopWatching()
        locationStore.notePath = nil
        setTitleMode(explicitBase: nil)
        noteURL = nil
        text = ""
        saveStatus = .idle
        emitState(reloadEditorText: true)
    }

    /// Loads an existing Note file (which must be inside the Note Folder) into this controller,
    /// replacing the current Note after flushing it. Opened files keep their name unless told otherwise.
    public func open(url: URL, isTitleExplicit explicit: Bool = true) throws {
        let candidateURL = url.standardizedFileURL
        guard folderManager.contains(candidateURL) else {
            throw NoteOpenError.outsideNoteFolder
        }
        let loadedText = try folderManager.readNote(at: candidateURL)
        flush()
        autosaveScheduler.cancel()
        renameScheduler.cancel()
        hasPendingWrite = false
        hasPendingRename = false
        liveDerivedTitle = nil
        noteURL = candidateURL
        text = loadedText
        noteCreationDate = creationDate(for: candidateURL)
        saveStatus = .saved
        setTitleMode(explicitBase: explicit ? candidateURL.deletingPathExtension().lastPathComponent : nil)
        locationStore.notePath = candidateURL.path
        startWatchingActiveNote(at: candidateURL)
        emitState(reloadEditorText: true)
    }

    /// Sets the Note Title from the header field. A non-empty title becomes explicit and renames the file now;
    /// an empty title returns the Note to a derived title that follows its first meaningful line.
    public func setTitle(_ rawTitle: String) {
        let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            setTitleMode(explicitBase: nil)
            liveDerivedTitle = nil
            if noteURL != nil, !text.isEmpty {
                hasPendingRename = true
                performPendingRename(ignoreIMEGuard: true)
            } else {
                emitState(reloadEditorText: false)
            }
            return
        }
        guard let base = NoteFilenameDeriver.sanitizeTitle(trimmed) else {
            emitState(reloadEditorText: false)
            return
        }

        renameScheduler.cancel()
        hasPendingRename = false
        setTitleMode(explicitBase: base)

        if let currentURL = noteURL {
            renameExplicitly(from: currentURL, toBase: base)
        } else if !text.isEmpty {
            liveDerivedTitle = "\(base).md"
            performAutosaveWrite(ignoreIMEGuard: true)
        } else {
            liveDerivedTitle = "\(base).md"
            emitState(reloadEditorText: false)
        }
    }

    private func setTitleMode(explicitBase: String?) {
        explicitBaseName = explicitBase
        isTitleExplicit = explicitBase != nil
        locationStore.isTitleExplicit = isTitleExplicit
    }

    private func renameExplicitly(from currentURL: URL, toBase base: String) {
        isPerformingSelfWrite = true
        defer { isPerformingSelfWrite = false }
        do {
            let targetURL = try folderManager.resolveUniqueNoteURL(baseName: base, excluding: currentURL)
            if targetURL.path != currentURL.path {
                fileWatcher.stopWatching()
                try folderManager.renameNote(from: currentURL, to: targetURL)
                noteURL = targetURL
                locationStore.notePath = targetURL.path
                startWatchingActiveNote(at: targetURL)
            }
            explicitBaseName = targetURL.deletingPathExtension().lastPathComponent
            liveDerivedTitle = nil
            emitState(reloadEditorText: false)
        } catch {
            saveStatus = .failed(error.localizedDescription)
            emitState(reloadEditorText: false)
        }
    }

    /// Called whenever the user edits Markdown text in the editor.
    public func editorTextDidChange(_ newText: String) {
        text = newText

        if noteURL == nil && newText.isEmpty {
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

        if isTitleExplicit {
            renameScheduler.cancel()
            hasPendingRename = false
            liveDerivedTitle = noteURL == nil ? explicitBaseName.map { "\($0).md" } : nil
        } else if newText.isEmpty {
            renameScheduler.cancel()
            hasPendingRename = false
            liveDerivedTitle = "Untitled"
        } else {
            let creationDate = ensureCreationDate()
            let derivedBase = NoteFilenameDeriver.deriveBaseName(from: newText, fallbackDate: creationDate)
            let derivedFilename = "\(derivedBase).md"

            if let currentURL = noteURL {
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
        guard !isTitleExplicit, hasPendingRename, !isComposingIME(), !text.isEmpty else { return }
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
        noteURL = nil
        text = ""
        hasPendingWrite = false
        hasPendingRename = false
        liveDerivedTitle = nil
        noteCreationDate = nil
        locationStore.notePath = nil
        setTitleMode(explicitBase: nil)
        saveStatus = .idle
        emitState(reloadEditorText: true)
    }

    /// Reconciles disk changes for the Active Note (reloading external edits when idle,
    /// suppressing self-writes, and preserving in-memory text if deleted externally).
    public func checkExternalFileChanges() {
        guard !isPerformingSelfWrite, let currentURL = noteURL else { return }

        if !FileManager.default.fileExists(atPath: currentURL.path) {
            fileWatcher.stopWatching()
            renameScheduler.cancel()
            hasPendingRename = false
            noteURL = nil
            locationStore.notePath = nil
            hasPendingWrite = !text.isEmpty
            if text.isEmpty {
                liveDerivedTitle = nil
            } else if let explicitBaseName {
                liveDerivedTitle = "\(explicitBaseName).md"
            } else {
                liveDerivedTitle = NoteFilenameDeriver.deriveFilename(from: text, fallbackDate: ensureCreationDate())
            }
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

        if hasPendingWrite || noteURL == nil {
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
            if let existingURL = noteURL {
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
            if let existingURL = noteURL {
                targetURL = existingURL
            } else {
                let creationDate = ensureCreationDate()
                if let explicitBaseName {
                    targetURL = try folderManager.resolveUniqueNoteURL(baseName: explicitBaseName, excluding: nil)
                    self.explicitBaseName = targetURL.deletingPathExtension().lastPathComponent
                    hasPendingRename = false
                    liveDerivedTitle = nil
                } else if !ignoreIMEGuard && isComposingIME() {
                    targetURL = try folderManager.allocateNewNoteURL(at: creationDate)
                    hasPendingRename = true
                } else {
                    let derivedBase = NoteFilenameDeriver.deriveBaseName(from: text, fallbackDate: creationDate)
                    targetURL = try folderManager.resolveUniqueNoteURL(baseName: derivedBase, excluding: nil)
                    hasPendingRename = false
                    liveDerivedTitle = nil
                }
                noteURL = targetURL
            }

            try folderManager.writeAtomically(text, to: targetURL)
            startWatchingActiveNote(at: targetURL)
            locationStore.notePath = targetURL.path
            hasPendingWrite = false
            saveStatus = .saved
            emitState(reloadEditorText: false)
        } catch {
            saveStatus = .failed(error.localizedDescription)
            emitState(reloadEditorText: false)
        }
    }

    private func performPendingRename(ignoreIMEGuard: Bool = false) {
        guard !isTitleExplicit else {
            hasPendingRename = false
            return
        }
        guard (ignoreIMEGuard || !isComposingIME()), hasPendingRename, !text.isEmpty, let currentURL = noteURL else {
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
                noteURL = targetURL
                locationStore.notePath = targetURL.path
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
        guard let existingURL = noteURL else {
            locationStore.notePath = nil
            return
        }
        try? folderManager.deleteNoteIfExists(at: existingURL)
        noteURL = nil
        locationStore.notePath = nil
    }

    private func emitState(reloadEditorText: Bool) {
        if reloadEditorText {
            onTextReloaded?(text)
        }
        onStateDidChange?(currentState)
    }
}
