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

    public var displayTitle: String {
        noteURL?.lastPathComponent ?? "Untitled"
    }
}

/// Owns the Active Note lifecycle: restoration, lazy file creation, debounced atomic autosave, flush, and cleanup.
@MainActor
public final class ActiveNoteController {
    public nonisolated static let defaultAutosaveDelay: TimeInterval = 0.25

    public var onStateDidChange: ((ActiveNoteState) -> Void)?
    public var onTextReloaded: ((String) -> Void)?

    public private(set) var activeNoteURL: URL?
    public private(set) var text: String = ""
    public private(set) var saveStatus: ActiveNoteSaveStatus = .idle

    private let preferences: PreferencesStore
    private let folderManager: NoteFolderManager
    private let autosaveScheduler: DebounceScheduler
    private let autosaveDelay: TimeInterval
    private let now: () -> Date
    private var hasPendingWrite = false

    public init(
        preferences: PreferencesStore,
        folderManager: NoteFolderManager? = nil,
        autosaveScheduler: DebounceScheduler? = nil,
        autosaveDelay: TimeInterval = ActiveNoteController.defaultAutosaveDelay,
        now: @escaping () -> Date = Date.init
    ) {
        self.preferences = preferences
        self.folderManager = folderManager ?? NoteFolderManager(preferences: preferences)
        self.autosaveScheduler = autosaveScheduler ?? DispatchDebounceScheduler()
        self.autosaveDelay = autosaveDelay
        self.now = now
    }

    public var currentState: ActiveNoteState {
        ActiveNoteState(noteURL: activeNoteURL, text: text, saveStatus: saveStatus)
    }

    /// Ensures the Note Folder exists and restores the last Active Note if its `.md` file still exists in the folder.
    public func restoreActiveNote() throws {
        try folderManager.ensureNoteFolderExists()
        autosaveScheduler.cancel()
        hasPendingWrite = false

        if let savedPath = preferences.activeNotePath {
            let candidateURL = URL(fileURLWithPath: savedPath).standardizedFileURL
            if folderManager.contains(candidateURL),
               FileManager.default.fileExists(atPath: candidateURL.path),
               let loadedText = try? folderManager.readNote(at: candidateURL) {
                activeNoteURL = candidateURL
                text = loadedText
                saveStatus = .saved
                emitState(reloadEditorText: true)
                return
            }
        }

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
            hasPendingWrite = false
            saveStatus = .idle
            emitState(reloadEditorText: false)
            return
        }

        hasPendingWrite = true
        saveStatus = .saving
        emitState(reloadEditorText: false)

        autosaveScheduler.schedule(after: autosaveDelay) { [weak self] in
            self?.performAutosaveWrite()
        }
    }

    /// Flushes any pending edits immediately (or deletes the empty file if cleared).
    public func handlePanelWillHide() {
        flush()
    }

    /// Flushes any pending edits immediately on app termination (or deletes the empty file if cleared).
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
        if targetURL == folderManager.noteFolderURL {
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
        activeNoteURL = nil
        text = ""
        hasPendingWrite = false
        preferences.activeNotePath = nil
        saveStatus = .idle
        emitState(reloadEditorText: true)
    }

    /// Flushes pending edits synchronously to disk, deleting the file if the Note is completely empty.
    public func flush() {
        autosaveScheduler.cancel()

        if text.isEmpty {
            deleteActiveNoteFileIfNeeded()
            hasPendingWrite = false
            saveStatus = .idle
            emitState(reloadEditorText: false)
            return
        }

        if hasPendingWrite || activeNoteURL == nil {
            performAutosaveWrite()
        }
    }

    private func performAutosaveWrite() {
        guard !text.isEmpty else {
            if let existingURL = activeNoteURL {
                do {
                    try folderManager.writeAtomically("", to: existingURL)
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
                targetURL = try folderManager.allocateNewNoteURL(at: now())
                activeNoteURL = targetURL
            }

            try folderManager.writeAtomically(text, to: targetURL)
            preferences.activeNotePath = targetURL.path
            hasPendingWrite = false
            saveStatus = .saved
            emitState(reloadEditorText: false)
        } catch {
            saveStatus = .failed(error.localizedDescription)
            emitState(reloadEditorText: false)
        }
    }

    private func deleteActiveNoteFileIfNeeded() {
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
