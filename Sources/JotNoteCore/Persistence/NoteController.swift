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
    /// Whether the Note Title is fixed; otherwise the Note is untitled and takes its opening H1 once.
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
/// lazy file creation, debounced atomic autosave, taking an untitled Note's title once from its opening H1,
/// explicit Note Titles, flush, and cleanup.
@MainActor
public final class NoteController {
    public nonisolated static let defaultAutosaveDelay: TimeInterval = 0.25
    public nonisolated static let defaultRenameDelay: TimeInterval = 0.40

    public var onStateDidChange: ((NoteState) -> Void)?
    public var onTextReloaded: ((String) -> Void)?
    public var isComposingIME: () -> Bool
    /// Whether the caret touches a range of the text: the H1 is not taken as the title while it is being written.
    public var isCaretInRange: (NSRange) -> Bool = { _ in false }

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
    private var isPerformingSelfWrite = false
    private var noteCreationDate: Date?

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
        let fileTitle = noteURL?.lastPathComponent
        let pendingTitle = isTitleExplicit
            ? explicitBaseName.map { "\($0).md" }
            : NoteFilenameDeriver.headingTitle(in: text).map { "\($0.baseName).md" }
        let resolvedTitle = (isTitleExplicit ? fileTitle ?? pendingTitle : pendingTitle ?? fileTitle) ?? "Untitled"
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
                setTitleMode(for: candidateURL, isExplicit: locationStore.isTitleExplicit)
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
    /// replacing the current Note after flushing it. Only an untitled Note can still take its H1 as its title.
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
        noteURL = candidateURL
        text = loadedText
        noteCreationDate = creationDate(for: candidateURL)
        saveStatus = .saved
        setTitleMode(for: candidateURL, isExplicit: explicit)
        locationStore.notePath = candidateURL.path
        startWatchingActiveNote(at: candidateURL)
        emitState(reloadEditorText: true)
    }

    /// Sets the Note Title from the header field and renames the file now. An empty title takes the opening H1;
    /// without one, a saved Note keeps its name and an unsaved Note becomes untitled.
    public func setTitle(_ rawTitle: String) {
        let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let requested = trimmed.isEmpty
            ? NoteFilenameDeriver.headingTitle(in: text)?.baseName
            : NoteFilenameDeriver.sanitizeTitle(trimmed)
        guard let base = requested else {
            if trimmed.isEmpty, noteURL == nil {
                setTitleMode(explicitBase: nil)
            }
            emitState(reloadEditorText: false)
            return
        }

        renameScheduler.cancel()
        if let currentURL = noteURL {
            renameExplicitly(from: currentURL, toBase: base)
            return
        }
        setTitleMode(explicitBase: base)
        if text.isEmpty {
            emitState(reloadEditorText: false)
        } else {
            performAutosaveWrite(ignoreEditingGuards: true)
        }
    }

    /// A file whose name is not a fallback name already has its title.
    private func setTitleMode(for url: URL, isExplicit: Bool) {
        let base = url.deletingPathExtension().lastPathComponent
        setTitleMode(explicitBase: isExplicit || !NoteFilenameDeriver.isFallbackBaseName(base) ? base : nil)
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
            setTitleMode(explicitBase: targetURL.deletingPathExtension().lastPathComponent)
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
            noteCreationDate = nil
            saveStatus = .idle
            emitState(reloadEditorText: false)
            return
        }

        scheduleTitleFromHeading()
        hasPendingWrite = true
        saveStatus = .saving
        emitState(reloadEditorText: false)

        autosaveScheduler.schedule(after: autosaveDelay) { [weak self] in
            self?.performAutosaveWrite()
        }
    }

    /// Notifies the controller that IME composition ended, so a deferred title can be taken.
    public func imeCompositionDidEnd() {
        scheduleTitleFromHeading()
    }

    /// Notifies the controller that the caret moved, possibly off the H1 line.
    public func caretDidMove() {
        scheduleTitleFromHeading()
    }

    private func scheduleTitleFromHeading() {
        guard !isTitleExplicit, !text.isEmpty else {
            renameScheduler.cancel()
            return
        }
        renameScheduler.schedule(after: renameDelay) { [weak self] in
            self?.takeTitleFromHeading()
        }
    }

    /// The H1 an untitled Note can take as its title now: not while its line is still being written.
    private func availableHeadingTitle(ignoreEditingGuards: Bool) -> String? {
        guard !isTitleExplicit, let heading = NoteFilenameDeriver.headingTitle(in: text) else { return nil }
        guard ignoreEditingGuards || (!isComposingIME() && !isCaretInRange(heading.lineRange)) else { return nil }
        return heading.baseName
    }

    /// Renames a saved untitled Note after its H1, once; the title is explicit from then on.
    private func takeTitleFromHeading(ignoreEditingGuards: Bool = false) {
        guard let currentURL = noteURL,
              let base = availableHeadingTitle(ignoreEditingGuards: ignoreEditingGuards) else { return }
        renameExplicitly(from: currentURL, toBase: base)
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
            noteURL = nil
            locationStore.notePath = nil
            hasPendingWrite = !text.isEmpty
            saveStatus = .idle
            emitState(reloadEditorText: false)
            return
        }

        guard !hasPendingWrite, !isComposingIME() else { return }
        guard let diskText = try? folderManager.readNote(at: currentURL) else { return }
        guard diskText != text else { return }

        text = diskText
        hasPendingWrite = false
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
            noteCreationDate = nil
            saveStatus = .idle
            emitState(reloadEditorText: false)
            return
        }

        if hasPendingWrite || noteURL == nil {
            performAutosaveWrite(ignoreEditingGuards: true)
        }
        takeTitleFromHeading(ignoreEditingGuards: true)
    }

    private func performAutosaveWrite(ignoreEditingGuards: Bool = false) {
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
                if let base = explicitBaseName ?? availableHeadingTitle(ignoreEditingGuards: ignoreEditingGuards) {
                    targetURL = try folderManager.resolveUniqueNoteURL(baseName: base, excluding: nil)
                    setTitleMode(explicitBase: targetURL.deletingPathExtension().lastPathComponent)
                } else {
                    targetURL = try folderManager.allocateNewNoteURL(at: creationDate)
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
        // The emptied Note is gone; what is typed next is a new, untitled one.
        setTitleMode(explicitBase: nil)
    }

    private func emitState(reloadEditorText: Bool) {
        if reloadEditorText {
            onTextReloaded?(text)
        }
        onStateDidChange?(currentState)
    }
}
