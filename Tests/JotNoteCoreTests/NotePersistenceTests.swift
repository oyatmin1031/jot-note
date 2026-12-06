import Foundation
import Testing
@testable import JotNoteCore

@Suite("Note Persistence & Active Note Lifecycle")
@MainActor
struct NotePersistenceTests {
    private final class StubWorkspaceFocusAdapter: WorkspaceFocusAdapter {
        func frontmostApplicationPID() -> pid_t? { 1234 }
        func ownProcessIdentifier() -> pid_t { 5678 }
        func activateOwnApplication() {}
        func activateApplication(pid: pid_t) {}
    }

    private func makeTempDirectory() throws -> URL {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("jotnote-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.resolvingSymlinksInPath().standardizedFileURL
    }

    private func markdownFiles(in folder: URL) throws -> [URL] {
        let items = try FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        return items.filter { $0.pathExtension.lowercased() == "md" }
    }

    @Test("NoteFolderManager creates default Note Folder if missing and resolves configured path")
    func ensureNoteFolderExists() throws {
        let tempRoot = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let defaultFolder = tempRoot.appendingPathComponent("Documents/JotNote", isDirectory: true)
        let preferences = InMemoryPreferencesStore()
        let manager = NoteFolderManager(preferences: preferences, defaultFolderURL: defaultFolder)

        #expect(FileManager.default.fileExists(atPath: defaultFolder.path) == false)

        let resolvedDefault = try manager.ensureNoteFolderExists()
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: resolvedDefault.path, isDirectory: &isDirectory)
        #expect(exists)
        #expect(isDirectory.boolValue)
        #expect(resolvedDefault.standardizedFileURL == defaultFolder.standardizedFileURL)

        let customFolder = tempRoot.appendingPathComponent("CustomVault", isDirectory: true)
        preferences.noteFolderPath = customFolder.path

        let resolvedCustom = try manager.ensureNoteFolderExists()
        isDirectory = false
        let customExists = FileManager.default.fileExists(atPath: resolvedCustom.path, isDirectory: &isDirectory)
        #expect(customExists)
        #expect(isDirectory.boolValue)
        #expect(resolvedCustom.standardizedFileURL == customFolder.standardizedFileURL)
    }

    @Test("Empty Active Note creates no .md file on launch or panel hide; first non-empty edit lazily creates and autosaves after debounce")
    func lazyCreationAndDebouncedAutosave() throws {
        let tempRoot = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let folderURL = tempRoot.appendingPathComponent("JotNote", isDirectory: true)
        let preferences = InMemoryPreferencesStore(noteFolderPath: folderURL.path)
        let folderManager = NoteFolderManager(preferences: preferences, defaultFolderURL: folderURL)
        let scheduler = ManualDebounceScheduler()
        let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)

        let controller = ActiveNoteController(
            preferences: preferences,
            folderManager: folderManager,
            autosaveScheduler: scheduler,
            now: { fixedDate }
        )

        try controller.restoreActiveNote()
        #expect(FileManager.default.fileExists(atPath: folderURL.path))
        #expect(controller.activeNoteURL == nil)
        #expect(controller.text == "")
        #expect(controller.saveStatus == .idle)
        #expect(try markdownFiles(in: folderURL).isEmpty)

        // Closing panel without typing leaves zero .md files on disk.
        controller.handlePanelWillHide()
        #expect(try markdownFiles(in: folderURL).isEmpty)
        #expect(preferences.activeNotePath == nil)

        // Typing first character marks Saving… and schedules debounce without writing yet.
        controller.editorTextDidChange("# Quick thought")
        #expect(controller.saveStatus == .saving)
        #expect(controller.activeNoteURL == nil)
        #expect(scheduler.hasPendingAction)
        #expect(try markdownFiles(in: folderURL).isEmpty)

        // Firing debounce creates the .md file atomically and marks Saved.
        scheduler.firePending()
        let files = try markdownFiles(in: folderURL)
        #expect(files.count == 1)
        let savedURL = files[0]
        #expect(controller.activeNoteURL?.standardizedFileURL == savedURL.standardizedFileURL)
        #expect(preferences.activeNotePath == savedURL.standardizedFileURL.path)
        #expect(controller.saveStatus == .saved)
        #expect(try String(contentsOf: savedURL, encoding: .utf8) == "# Quick thought")
    }

    @Test("Subsequent edits flush on panel hide, keep same Active Note, and restore across relaunches")
    func hideFlushAndRelaunchRestore() throws {
        let tempRoot = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let folderURL = tempRoot.appendingPathComponent("JotNote", isDirectory: true)
        let preferences = InMemoryPreferencesStore(noteFolderPath: folderURL.path)
        let folderManager = NoteFolderManager(preferences: preferences, defaultFolderURL: folderURL)
        let scheduler = ManualDebounceScheduler()
        let fixedDate = Date(timeIntervalSince1970: 1_700_000_100)

        let controller = ActiveNoteController(
            preferences: preferences,
            folderManager: folderManager,
            autosaveScheduler: scheduler,
            now: { fixedDate }
        )
        try controller.restoreActiveNote()

        controller.editorTextDidChange("First line")
        scheduler.firePending()
        let originalURL = try #require(controller.activeNoteURL)

        // Rapid subsequent edits before debounce fires.
        controller.editorTextDidChange("First line\nSecond")
        controller.editorTextDidChange("First line\nSecond line")
        #expect(controller.saveStatus == .saving)
        #expect(scheduler.hasPendingAction)

        // Hiding panel flushes immediately, cancels pending debounce, and keeps same Active Note loaded.
        controller.handlePanelWillHide()
        #expect(scheduler.hasPendingAction == false)
        #expect(controller.saveStatus == .saved)
        #expect(controller.activeNoteURL == originalURL)
        #expect(controller.text == "First line\nSecond line")
        #expect(try markdownFiles(in: folderURL).count == 1)
        #expect(try String(contentsOf: originalURL, encoding: .utf8) == "First line\nSecond line")

        // Relaunching with a new controller restores the same Active Note.
        let relaunched = ActiveNoteController(
            preferences: preferences,
            folderManager: NoteFolderManager(preferences: preferences, defaultFolderURL: folderURL),
            autosaveScheduler: ManualDebounceScheduler(),
            now: { fixedDate.addingTimeInterval(60) }
        )
        try relaunched.restoreActiveNote()
        #expect(relaunched.activeNoteURL?.standardizedFileURL == originalURL.standardizedFileURL)
        #expect(relaunched.text == "First line\nSecond line")
        #expect(relaunched.saveStatus == .saved)

        // If the file is deleted externally before relaunch, a fresh empty Note starts.
        try FileManager.default.removeItem(at: originalURL)
        let afterDeletion = ActiveNoteController(
            preferences: preferences,
            folderManager: NoteFolderManager(preferences: preferences, defaultFolderURL: folderURL),
            autosaveScheduler: ManualDebounceScheduler()
        )
        try afterDeletion.restoreActiveNote()
        #expect(afterDeletion.activeNoteURL == nil)
        #expect(afterDeletion.text == "")
        #expect(afterDeletion.saveStatus == .idle)
        #expect(preferences.activeNotePath == nil)
    }

    @Test("startNewNote flushes current Note and switches to fresh empty Note without overwriting prior Note")
    func startNewNoteFlushesAndResets() throws {
        let tempRoot = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let folderURL = tempRoot.appendingPathComponent("JotNote", isDirectory: true)
        let preferences = InMemoryPreferencesStore(noteFolderPath: folderURL.path)
        let folderManager = NoteFolderManager(preferences: preferences, defaultFolderURL: folderURL)
        let scheduler = ManualDebounceScheduler()
        let fixedDate = Date(timeIntervalSince1970: 1_700_000_200)

        let controller = ActiveNoteController(
            preferences: preferences,
            folderManager: folderManager,
            autosaveScheduler: scheduler,
            now: { fixedDate }
        )
        try controller.restoreActiveNote()

        // Edit first Note without firing debounce yet, then immediately start a New Note.
        controller.editorTextDidChange("\nFirst note body")
        #expect(scheduler.hasPendingAction)

        controller.startNewNote()
        #expect(scheduler.hasPendingAction == false)
        #expect(controller.activeNoteURL == nil)
        #expect(controller.text == "")
        #expect(controller.saveStatus == .idle)
        #expect(preferences.activeNotePath == nil)

        var files = try markdownFiles(in: folderURL)
        #expect(files.count == 1)
        let firstURL = files[0]
        #expect(try String(contentsOf: firstURL, encoding: .utf8) == "\nFirst note body")

        // Type second Note in the same timestamp second -> resolves filename collision without overwriting first Note.
        controller.editorTextDidChange("\nSecond note body")
        scheduler.firePending()

        files = try markdownFiles(in: folderURL)
        #expect(files.count == 2)
        let secondURL = try #require(controller.activeNoteURL)
        #expect(secondURL.lastPathComponent.hasSuffix(" 2.md"))
        #expect(try String(contentsOf: firstURL, encoding: .utf8) == "\nFirst note body")
        #expect(try String(contentsOf: secondURL, encoding: .utf8) == "\nSecond note body")
    }

    @Test("Clearing all text from an Active Note and starting a new Note or quitting deletes the empty .md file")
    func clearingTextDeletesEmptyFileOnNewNoteAndTermination() throws {
        let tempRoot = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let folderURL = tempRoot.appendingPathComponent("JotNote", isDirectory: true)
        let preferences = InMemoryPreferencesStore(noteFolderPath: folderURL.path)
        let folderManager = NoteFolderManager(preferences: preferences, defaultFolderURL: folderURL)
        let scheduler = ManualDebounceScheduler()

        let controller = ActiveNoteController(
            preferences: preferences,
            folderManager: folderManager,
            autosaveScheduler: scheduler
        )
        try controller.restoreActiveNote()

        // Case 1: Clear all text then startNewNote()
        controller.editorTextDidChange("Temporary content")
        scheduler.firePending()
        let firstFile = try #require(controller.activeNoteURL)
        #expect(FileManager.default.fileExists(atPath: firstFile.path))

        controller.editorTextDidChange("")
        controller.startNewNote()
        #expect(FileManager.default.fileExists(atPath: firstFile.path) == false)
        #expect(try markdownFiles(in: folderURL).isEmpty)
        #expect(preferences.activeNotePath == nil)

        // Case 2: Clear all text, let debounce fire, then quit (handleApplicationWillTerminate)
        controller.editorTextDidChange("Another note")
        scheduler.firePending()
        let secondFile = try #require(controller.activeNoteURL)
        #expect(FileManager.default.fileExists(atPath: secondFile.path))

        controller.editorTextDidChange("")
        scheduler.firePending()
        controller.handleApplicationWillTerminate()

        #expect(FileManager.default.fileExists(atPath: secondFile.path) == false)
        #expect(try markdownFiles(in: folderURL).isEmpty)
        #expect(preferences.activeNotePath == nil)
    }

    @Test("Relaunch ignores saved activeNotePath outside the current Note Folder")
    func restoreIgnoresOutsideNoteFolder() throws {
        let tempRoot = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let folderA = tempRoot.appendingPathComponent("FolderA", isDirectory: true)
        let folderB = tempRoot.appendingPathComponent("FolderB", isDirectory: true)
        try FileManager.default.createDirectory(at: folderA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folderB, withIntermediateDirectories: true)

        let outsideNote = folderA.appendingPathComponent("Old.md")
        try "Old folder note".write(to: outsideNote, atomically: true, encoding: .utf8)

        let preferences = InMemoryPreferencesStore(
            noteFolderPath: folderB.path,
            activeNotePath: outsideNote.path
        )
        let controller = ActiveNoteController(
            preferences: preferences,
            folderManager: NoteFolderManager(preferences: preferences, defaultFolderURL: folderB),
            autosaveScheduler: ManualDebounceScheduler()
        )
        try controller.restoreActiveNote()

        #expect(controller.activeNoteURL == nil)
        #expect(controller.text == "")
        #expect(preferences.activeNotePath == nil)
    }

    @Test("CapturePanelController wires ActiveNoteController into editor typing, header status, hide flush, and New Note")
    func capturePanelIntegrationWithActiveNoteController() throws {
        let tempRoot = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let folderURL = tempRoot.appendingPathComponent("JotNote", isDirectory: true)
        let preferences = InMemoryPreferencesStore(noteFolderPath: folderURL.path)
        let folderManager = NoteFolderManager(preferences: preferences, defaultFolderURL: folderURL)
        let scheduler = ManualDebounceScheduler()
        let activeNote = ActiveNoteController(
            preferences: preferences,
            folderManager: folderManager,
            autosaveScheduler: scheduler
        )
        try activeNote.restoreActiveNote()

        let panelController = CapturePanelController(
            preferences: preferences,
            workspaceFocus: StubWorkspaceFocusAdapter(),
            screenProvider: {
                (CGRect(x: 0, y: 0, width: 1440, height: 900), [CGRect(x: 0, y: 0, width: 1440, height: 900)])
            },
            activeNoteController: activeNote
        )

        #expect(panelController.headerView.titleLabel.stringValue == "Untitled")
        #expect(panelController.headerView.statusLabel.stringValue == "")

        panelController.show()
        panelController.editorView.string = "# Meeting Notes"
        panelController.editorView.didChangeText()

        #expect(panelController.headerView.statusLabel.stringValue == "Saving…")
        #expect(scheduler.hasPendingAction)

        scheduler.firePending()
        let savedURL = try #require(activeNote.activeNoteURL)
        #expect(panelController.headerView.statusLabel.stringValue == "Saved")
        #expect(panelController.headerView.titleLabel.stringValue == savedURL.lastPathComponent)

        // Edit again and hide panel -> flushes immediately and keeps text loaded on reopen.
        panelController.editorView.string = "# Meeting Notes\n- action item"
        panelController.editorView.didChangeText()
        #expect(panelController.headerView.statusLabel.stringValue == "Saving…")

        panelController.hide(restorePreviousApp: false)
        #expect(panelController.headerView.statusLabel.stringValue == "Saved")
        #expect(try String(contentsOf: savedURL, encoding: .utf8) == "# Meeting Notes\n- action item")

        panelController.show()
        #expect(panelController.editorView.string == "# Meeting Notes\n- action item")

        // Header New Note button switches to a fresh empty Note and resets header.
        let newNoteButton = panelController.headerView.newNoteButton
        _ = newNoteButton.sendAction(newNoteButton.action, to: newNoteButton.target)
        #expect(panelController.editorView.string == "")
        #expect(panelController.headerView.titleLabel.stringValue == "Untitled")
        #expect(panelController.headerView.statusLabel.stringValue == "")
        #expect(activeNote.activeNoteURL == nil)
        #expect(try String(contentsOf: savedURL, encoding: .utf8) == "# Meeting Notes\n- action item")
        panelController.hide(restorePreviousApp: false)
        panelController.panel.delegate = nil
        panelController.panel.close()
    }

    @Test("CapturePanelController populates editorView and headerView when restoring an Active Note")
    func capturePanelRestoresExistingActiveNote() throws {
        let tempRoot = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let folderURL = tempRoot.appendingPathComponent("JotNote", isDirectory: true)
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        let savedURL = folderURL.appendingPathComponent("Restored.md")
        try "# Meeting Notes\n- action item".write(to: savedURL, atomically: true, encoding: .utf8)

        let preferences = InMemoryPreferencesStore(
            noteFolderPath: folderURL.path,
            activeNotePath: savedURL.path
        )
        let folderManager = NoteFolderManager(preferences: preferences, defaultFolderURL: folderURL)
        let restoredActiveNote = ActiveNoteController(
            preferences: preferences,
            folderManager: folderManager,
            autosaveScheduler: ManualDebounceScheduler()
        )
        try restoredActiveNote.restoreActiveNote()
        let restoredPanelController = CapturePanelController(
            preferences: preferences,
            workspaceFocus: StubWorkspaceFocusAdapter(),
            screenProvider: {
                (CGRect(x: 0, y: 0, width: 1440, height: 900), [CGRect(x: 0, y: 0, width: 1440, height: 900)])
            },
            activeNoteController: restoredActiveNote
        )
        #expect(restoredPanelController.editorView.string == "# Meeting Notes\n- action item")
        #expect(restoredPanelController.headerView.titleLabel.stringValue == "Restored.md")
        #expect(restoredPanelController.headerView.statusLabel.stringValue == "Saved")
        restoredPanelController.panel.delegate = nil
        restoredPanelController.panel.close()
    }

    @Test("DispatchDebounceScheduler coalesces rapid schedules and supports cancellation")
    func dispatchDebounceSchedulerBehavior() async throws {
        let scheduler = DispatchDebounceScheduler()
        var firedValues: [Int] = []

        scheduler.schedule(after: 0.03) { firedValues.append(1) }
        scheduler.schedule(after: 0.03) { firedValues.append(2) }
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(firedValues == [2])

        scheduler.schedule(after: 0.03) { firedValues.append(3) }
        scheduler.cancel()
        try await Task.sleep(nanoseconds: 100_000_000)
        #expect(firedValues == [2])
    }

    @Test("NoteFolderManager.openInFinder ensures folder exists and opens current Note Folder URL")
    func openInFinderEnsuresAndOpensFolder() throws {
        let tempRoot = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let folderURL = tempRoot.appendingPathComponent("JotNote", isDirectory: true)
        let preferences = InMemoryPreferencesStore(noteFolderPath: folderURL.path)
        let folderManager = NoteFolderManager(preferences: preferences, defaultFolderURL: folderURL)

        var openedURLs: [URL] = []
        let opened = try folderManager.openInFinder { url in
            openedURLs.append(url)
            return true
        }

        #expect(opened)
        #expect(FileManager.default.fileExists(atPath: folderURL.path))
        #expect(openedURLs == [folderURL.standardizedFileURL])
    }

    @Test("switchNoteFolder flushes old Note, leaves old Notes untouched, creates new folder, and starts fresh Active Note")
    func switchNoteFolderBehavior() throws {
        let tempRoot = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let folderA = tempRoot.appendingPathComponent("FolderA", isDirectory: true)
        let folderB = tempRoot.appendingPathComponent("FolderB", isDirectory: true)

        let preferences = InMemoryPreferencesStore(noteFolderPath: folderA.path)
        let folderManager = NoteFolderManager(preferences: preferences, defaultFolderURL: folderA)
        let scheduler = ManualDebounceScheduler()
        let controller = ActiveNoteController(
            preferences: preferences,
            folderManager: folderManager,
            autosaveScheduler: scheduler
        )
        try controller.restoreActiveNote()

        // Create and edit an Active Note in folderA with a pending unsaved edit
        controller.editorTextDidChange("Old note line 1")
        scheduler.firePending()
        let oldNoteURL = try #require(controller.activeNoteURL)
        controller.editorTextDidChange("Old note line 1\nPending line 2")
        #expect(scheduler.hasPendingAction)

        var reloadedTexts: [String] = []
        controller.onTextReloaded = { reloadedTexts.append($0) }

        try controller.switchNoteFolder(to: folderB)

        // Old Note in folderA was flushed and remains untouched in folderA
        #expect(try String(contentsOf: oldNoteURL, encoding: .utf8) == "Old note line 1\nPending line 2")
        #expect(try markdownFiles(in: folderA).count == 1)

        // New folder exists, preferences updated, fresh empty Active Note started
        #expect(FileManager.default.fileExists(atPath: folderB.path))
        #expect(preferences.noteFolderPath == folderB.standardizedFileURL.path)
        #expect(preferences.activeNotePath == nil)
        #expect(controller.activeNoteURL == nil)
        #expect(controller.text == "")
        #expect(controller.saveStatus == .idle)
        #expect(reloadedTexts == [""])
        #expect(try markdownFiles(in: folderB).isEmpty)

        // Typing after switch creates new Note in folderB, leaving folderA untouched
        controller.editorTextDidChange("New folder note")
        scheduler.firePending()
        let newNoteURL = try #require(controller.activeNoteURL)
        #expect(newNoteURL.deletingLastPathComponent().standardizedFileURL == folderB.standardizedFileURL)
        #expect(try markdownFiles(in: folderA).count == 1)
        #expect(try markdownFiles(in: folderB).count == 1)
        #expect(try String(contentsOf: newNoteURL, encoding: .utf8) == "New folder note")
    }
}
