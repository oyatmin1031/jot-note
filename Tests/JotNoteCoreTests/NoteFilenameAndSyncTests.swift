import Foundation
import Testing
@testable import JotNoteCore

@Suite("Note Filename Derivation & External Sync")
@MainActor
struct NoteFilenameAndSyncTests {
    private let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)

    private var expectedFallbackBaseName: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH-mm-ss"
        return "Untitled \(formatter.string(from: fixedDate))"
    }

    @Test("Slice 1: Strips Markdown prefixes and inline syntax and falls back when blank or punctuation-only")
    func stripsMarkdownAndFallsBack() {
        #expect(
            NoteFilenameDeriver.deriveBaseName(from: "# Hello World\nBody text", fallbackDate: fixedDate)
                == "Hello World"
        )
        #expect(
            NoteFilenameDeriver.deriveBaseName(
                from: "- [x] **Buy** [milk](https://example.com) and ![pic](assets/a.png)",
                fallbackDate: fixedDate
            ) == "Buy milk and pic"
        )
        #expect(
            NoteFilenameDeriver.deriveBaseName(
                from: "> ### _Quoted_ ~~old~~ `code`",
                fallbackDate: fixedDate
            ) == "Quoted old code"
        )
        #expect(
            NoteFilenameDeriver.deriveBaseName(from: "1. First item", fallbackDate: fixedDate)
                == "First item"
        )
        #expect(
            NoteFilenameDeriver.deriveBaseName(from: "* __Bold__ bullet", fallbackDate: fixedDate)
                == "Bold bullet"
        )
        #expect(
            NoteFilenameDeriver.deriveBaseName(from: "snake_case_note", fallbackDate: fixedDate)
                == "snake_case_note"
        )

        // Blank or punctuation-only first lines fall back to Untitled YYYY-MM-DD HH-mm-ss.
        for blankOrPunctuation in ["", "   \t  ", "\nSecond line", "---", "### ", "- [ ] ", "!@#$%^&*()"] {
            #expect(
                NoteFilenameDeriver.deriveBaseName(from: blankOrPunctuation, fallbackDate: fixedDate)
                    == expectedFallbackBaseName
            )
        }
    }

    @Test("Slice 2: Replaces unsafe characters, strips leading dots, and truncates safely at 80 UTF-8 bytes")
    func sanitizesUnsafeCharactersLeadingDotsAndUTF8Bytes() {
        let forbiddenResult = NoteFilenameDeriver.deriveBaseName(
            from: "  2026/12/06: Plan\\Draft*1? \"A<B>C|D\"\u{0000}  ",
            fallbackDate: fixedDate
        )
        let forbiddenScalars = CharacterSet(charactersIn: "/:\\*?\"<>|\u{0000}")
        #expect(forbiddenResult.unicodeScalars.contains { forbiddenScalars.contains($0) } == false)
        #expect(forbiddenResult.hasPrefix(" ") == false)
        #expect(forbiddenResult.hasSuffix(" ") == false)
        #expect(forbiddenResult == "2026-12-06- Plan Draft1 A B C D")

        #expect(
            NoteFilenameDeriver.deriveBaseName(from: "...hidden.note", fallbackDate: fixedDate)
                == "hidden.note"
        )
        #expect(
            NoteFilenameDeriver.deriveBaseName(from: ". . . secret", fallbackDate: fixedDate)
                == "secret"
        )
        #expect(
            NoteFilenameDeriver.deriveBaseName(from: "///:::*?\"<>|", fallbackDate: fixedDate)
                == expectedFallbackBaseName
        )

        // 40 Hangul syllables (120 UTF-8 bytes) -> truncated at 26 syllables (78 UTF-8 bytes) without splitting.
        let longKorean = String(repeating: "가", count: 40)
        let truncatedKorean = NoteFilenameDeriver.deriveBaseName(from: longKorean, fallbackDate: fixedDate)
        #expect(truncatedKorean.utf8.count <= 80)
        #expect(truncatedKorean == String(repeating: "가", count: 26))

        // 79 ASCII bytes + 3-byte Hangul character -> stops at 79 bytes without splitting Hangul.
        let boundaryMixed = String(repeating: "a", count: 79) + "한글"
        let truncatedMixed = NoteFilenameDeriver.deriveBaseName(from: boundaryMixed, fallbackDate: fixedDate)
        #expect(truncatedMixed.utf8.count == 79)
        #expect(truncatedMixed == String(repeating: "a", count: 79))

        #expect(NoteFilenameDeriver.deriveFilename(from: "# 회의 메모", fallbackDate: fixedDate) == "회의 메모.md")
    }

    private func makeTempDirectory() throws -> URL {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("jotnote-sync-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.resolvingSymlinksInPath().standardizedFileURL
    }

    @Test("Slice 3: NoteFolderManager resolves collisions sequentially while excluding Active Note URL and supports case-only rename")
    func folderManagerCollisionResolutionAndRename() throws {
        let tempRoot = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let folderURL = tempRoot.appendingPathComponent("JotNote", isDirectory: true)
        let preferences = InMemoryPreferencesStore(noteFolderPath: folderURL.path)
        let folderManager = NoteFolderManager(preferences: preferences, defaultFolderURL: folderURL)
        try folderManager.ensureNoteFolderExists()

        let first = folderURL.appendingPathComponent("Meeting.md")
        try "First".write(to: first, atomically: true, encoding: .utf8)

        // Excluding nil -> collides with Meeting.md -> returns Meeting 2.md.
        let second = try folderManager.resolveUniqueNoteURL(baseName: "Meeting", excluding: nil)
        #expect(second.lastPathComponent == "Meeting 2.md")
        try "Second".write(to: second, atomically: true, encoding: .utf8)

        // Excluding nil -> collides with Meeting.md and Meeting 2.md -> returns Meeting 3.md.
        let third = try folderManager.resolveUniqueNoteURL(baseName: "Meeting", excluding: nil)
        #expect(third.lastPathComponent == "Meeting 3.md")

        // Excluding first -> never treats Active Note's own URL as collision.
        let selfResolvedFirst = try folderManager.resolveUniqueNoteURL(baseName: "Meeting", excluding: first)
        #expect(selfResolvedFirst.lastPathComponent == "Meeting.md")

        // Excluding second -> skips Meeting.md and keeps Meeting 2.md (does not jump to Meeting 3.md).
        let selfResolvedSecond = try folderManager.resolveUniqueNoteURL(baseName: "Meeting", excluding: second)
        #expect(selfResolvedSecond.lastPathComponent == "Meeting 2.md")

        // Case-only rename on disk succeeds without false collision.
        let lowerURL = folderURL.appendingPathComponent("project.md")
        try "Project body".write(to: lowerURL, atomically: true, encoding: .utf8)
        let upperTarget = try folderManager.resolveUniqueNoteURL(baseName: "Project", excluding: lowerURL)
        #expect(upperTarget.lastPathComponent == "Project.md")

        try folderManager.renameNote(from: lowerURL, to: upperTarget)
        let items = try FileManager.default.contentsOfDirectory(atPath: folderURL.path)
        #expect(items.contains("Project.md"))
        #expect(items.contains("project.md") == false)
        #expect(try String(contentsOf: upperTarget, encoding: .utf8) == "Project body")
    }

    private final class StubWorkspaceFocusAdapter: WorkspaceFocusAdapter {
        func frontmostApplicationPID() -> pid_t? { 1234 }
        func ownProcessIdentifier() -> pid_t { 5678 }
        func activateOwnApplication() {}
        func activateApplication(pid: pid_t) {}
    }

    @Test("Slice 4: Debounced IME-safe renaming, live header title, stable fallback timestamp, and flush on hide/newNote/quit")
    func debouncedIMESafeRenamingAndFlushes() throws {
        let tempRoot = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let folderURL = tempRoot.appendingPathComponent("JotNote", isDirectory: true)
        let preferences = InMemoryPreferencesStore(noteFolderPath: folderURL.path)
        let folderManager = NoteFolderManager(preferences: preferences, defaultFolderURL: folderURL)
        let autosaveScheduler = ManualDebounceScheduler()
        let renameScheduler = ManualDebounceScheduler()
        var currentTime = fixedDate
        var composingIME = false

        let controller = ActiveNoteController(
            preferences: preferences,
            folderManager: folderManager,
            autosaveScheduler: autosaveScheduler,
            renameScheduler: renameScheduler,
            isComposingIME: { composingIME },
            now: { currentTime }
        )
        try controller.restoreActiveNote()

        let panelController = CapturePanelController(
            preferences: preferences,
            workspaceFocus: StubWorkspaceFocusAdapter(),
            screenProvider: {
                (CGRect(x: 0, y: 0, width: 1440, height: 900), [CGRect(x: 0, y: 0, width: 1440, height: 900)])
            },
            activeNoteController: controller
        )

        // 1. First edit creates derived file on autosave and updates live header title.
        controller.editorTextDidChange("# 회의 메모\n첫 번째 안건")
        #expect(panelController.headerView.titleLabel.stringValue == "회의 메모.md")
        autosaveScheduler.firePending()
        let initialURL = try #require(controller.activeNoteURL)
        #expect(initialURL.lastPathComponent == "회의 메모.md")
        #expect(FileManager.default.fileExists(atPath: initialURL.path))

        // 2. Editing first line while IME composition is active updates live title but NEVER renames while composing.
        composingIME = true
        controller.editorTextDidChange("# 회의 록\n첫 번째 안건")
        #expect(panelController.headerView.titleLabel.stringValue == "회의 록.md")
        #expect(renameScheduler.lastScheduledDelay == ActiveNoteController.defaultRenameDelay)
        autosaveScheduler.firePending()
        renameScheduler.firePending()
        #expect(controller.activeNoteURL?.lastPathComponent == "회의 메모.md")
        #expect(FileManager.default.fileExists(atPath: initialURL.path))

        // 3. Ending IME composition schedules/allows rename after 400ms debounce.
        composingIME = false
        controller.imeCompositionDidEnd()
        #expect(renameScheduler.hasPendingAction)
        renameScheduler.firePending()
        let renamedURL = try #require(controller.activeNoteURL)
        #expect(renamedURL.lastPathComponent == "회의 록.md")
        #expect(FileManager.default.fileExists(atPath: renamedURL.path))
        #expect(FileManager.default.fileExists(atPath: initialURL.path) == false)
        #expect(preferences.activeNotePath == renamedURL.path)

        // 4. Panel hide flushes pending rename immediately without waiting for renameScheduler.
        controller.editorTextDidChange("# Hide Flushed Title")
        #expect(renameScheduler.hasPendingAction)
        controller.handlePanelWillHide()
        #expect(renameScheduler.hasPendingAction == false)
        #expect(controller.activeNoteURL?.lastPathComponent == "Hide Flushed Title.md")
        #expect(FileManager.default.fileExists(atPath: folderURL.appendingPathComponent("Hide Flushed Title.md").path))

        // 5. New Note flushes pending rename immediately and resets for next Note.
        controller.editorTextDidChange("# NewNote Flushed")
        controller.startNewNote()
        #expect(FileManager.default.fileExists(atPath: folderURL.appendingPathComponent("NewNote Flushed.md").path))
        #expect(controller.activeNoteURL == nil)
        #expect(panelController.headerView.titleLabel.stringValue == "Untitled")

        // 6. Blank first line keeps stable creation timestamp across subsequent line-2 edits and flushes on quit.
        controller.editorTextDidChange("\nLine two at t0")
        autosaveScheduler.firePending()
        let fallbackURL = try #require(controller.activeNoteURL)
        #expect(fallbackURL.lastPathComponent == "\(expectedFallbackBaseName).md")

        currentTime = fixedDate.addingTimeInterval(45)
        controller.editorTextDidChange("\nLine two at t+45s")
        autosaveScheduler.firePending()
        renameScheduler.firePending()
        #expect(controller.activeNoteURL?.lastPathComponent == "\(expectedFallbackBaseName).md")

        // Changing first line before quit and terminating flushes rename immediately.
        controller.editorTextDidChange("# Quit Flushed Title\nLine two at t+45s")
        controller.handleApplicationWillTerminate()
        #expect(FileManager.default.fileExists(atPath: folderURL.appendingPathComponent("Quit Flushed Title.md").path))
        #expect(FileManager.default.fileExists(atPath: fallbackURL.path) == false)

        // 7. CapturePanelController wires editorView.hasMarkedText() as IME composition guard.
        controller.startNewNote()
        panelController.show()
        panelController.editorView.string = "Initial Title"
        panelController.editorView.didChangeText()
        autosaveScheduler.firePending()
        #expect(controller.activeNoteURL?.lastPathComponent == "Initial Title.md")

        panelController.editorView.setMarkedText(
            "한",
            selectedRange: NSRange(location: 1, length: 0),
            replacementRange: NSRange(location: 0, length: 13)
        )
        panelController.editorView.didChangeText()
        renameScheduler.firePending()
        #expect(controller.activeNoteURL?.lastPathComponent == "Initial Title.md")

        panelController.editorView.unmarkText()
        panelController.editorView.string = "Final Korean Title"
        panelController.editorView.didChangeText()
        renameScheduler.firePending()
        #expect(controller.activeNoteURL?.lastPathComponent == "Final Korean Title.md")
        #expect(panelController.headerView.titleLabel.stringValue == "Final Korean Title.md")

        panelController.hide(restorePreviousApp: false)
        panelController.panel.delegate = nil
        panelController.panel.close()
    }

    @Test("Ending IME composition via editorView.unmarkText schedules and completes deferred rename")
    func imeCompositionEndTriggersDeferredRename() throws {
        let tempRoot = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let folderURL = tempRoot.appendingPathComponent("JotNote", isDirectory: true)
        let preferences = InMemoryPreferencesStore(noteFolderPath: folderURL.path)
        let folderManager = NoteFolderManager(preferences: preferences, defaultFolderURL: folderURL)
        let autosaveScheduler = ManualDebounceScheduler()
        let renameScheduler = ManualDebounceScheduler()

        let controller = ActiveNoteController(
            preferences: preferences,
            folderManager: folderManager,
            autosaveScheduler: autosaveScheduler,
            renameScheduler: renameScheduler,
            now: { fixedDate }
        )
        try controller.restoreActiveNote()

        let panelController = CapturePanelController(
            preferences: preferences,
            workspaceFocus: StubWorkspaceFocusAdapter(),
            screenProvider: {
                (CGRect(x: 0, y: 0, width: 1440, height: 900), [CGRect(x: 0, y: 0, width: 1440, height: 900)])
            },
            activeNoteController: controller
        )
        panelController.show()

        panelController.editorView.string = "Initial Title"
        panelController.editorView.didChangeText()
        autosaveScheduler.firePending()
        #expect(controller.activeNoteURL?.lastPathComponent == "Initial Title.md")

        // Edit first line while IME composition is active -> rename is deferred.
        panelController.editorView.setMarkedText(
            "한글 제목",
            selectedRange: NSRange(location: 5, length: 0),
            replacementRange: NSRange(location: 0, length: 13)
        )
        panelController.editorView.didChangeText()
        autosaveScheduler.firePending()
        renameScheduler.firePending()
        #expect(controller.activeNoteURL?.lastPathComponent == "Initial Title.md")

        // Commit IME composition via unmarkText() without further text edits -> schedules and completes rename.
        panelController.editorView.unmarkText()
        #expect(panelController.editorView.hasMarkedText() == false)
        #expect(renameScheduler.hasPendingAction)
        renameScheduler.firePending()

        #expect(controller.activeNoteURL?.lastPathComponent == "한글 제목.md")
        #expect(FileManager.default.fileExists(atPath: folderURL.appendingPathComponent("한글 제목.md").path))
        #expect(FileManager.default.fileExists(atPath: folderURL.appendingPathComponent("Initial Title.md").path) == false)

        panelController.hide(restorePreviousApp: false)
        panelController.hide(restorePreviousApp: false)
        panelController.panel.delegate = nil
        panelController.panel.close()
    }

    @Test("Flush, panel hide, New Note, and termination flush commit IME marked text and rename to match first line")
    func flushHideNewNoteAndTerminationRenameEvenWhileIMEMarked() throws {
        let tempRoot = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let folderURL = tempRoot.appendingPathComponent("JotNote", isDirectory: true)
        let preferences = InMemoryPreferencesStore(noteFolderPath: folderURL.path)
        let folderManager = NoteFolderManager(preferences: preferences, defaultFolderURL: folderURL)
        let autosaveScheduler = ManualDebounceScheduler()
        let renameScheduler = ManualDebounceScheduler()
        var composingIME = true

        // 1. Direct ActiveNoteController.flush() while isComposingIME() is true (new note and existing note).
        let directController = ActiveNoteController(
            preferences: preferences,
            folderManager: folderManager,
            autosaveScheduler: autosaveScheduler,
            renameScheduler: renameScheduler,
            isComposingIME: { composingIME },
            now: { fixedDate }
        )
        try directController.restoreActiveNote()

        directController.editorTextDidChange("# Direct Flush IME")
        directController.flush()
        #expect(directController.activeNoteURL?.lastPathComponent == "Direct Flush IME.md")
        #expect(FileManager.default.fileExists(atPath: folderURL.appendingPathComponent("Direct Flush IME.md").path))

        directController.editorTextDidChange("# Direct Renamed IME")
        directController.flush()
        #expect(directController.activeNoteURL?.lastPathComponent == "Direct Renamed IME.md")
        #expect(FileManager.default.fileExists(atPath: folderURL.appendingPathComponent("Direct Renamed IME.md").path))

        // 2. CapturePanelController.hide(), New Note, and flushBeforeTermination() while editorView.hasMarkedText() is true.
        composingIME = false
        let controller = ActiveNoteController(
            preferences: preferences,
            folderManager: folderManager,
            autosaveScheduler: autosaveScheduler,
            renameScheduler: renameScheduler,
            now: { fixedDate }
        )
        try controller.restoreActiveNote()
        controller.startNewNote()

        let panelController = CapturePanelController(
            preferences: preferences,
            workspaceFocus: StubWorkspaceFocusAdapter(),
            screenProvider: {
                (CGRect(x: 0, y: 0, width: 1440, height: 900), [CGRect(x: 0, y: 0, width: 1440, height: 900)])
            },
            activeNoteController: controller
        )

        // 2a. Hide while marked text is active
        panelController.show()
        panelController.editorView.string = "Before Hide"
        panelController.editorView.didChangeText()
        autosaveScheduler.firePending()
        #expect(controller.activeNoteURL?.lastPathComponent == "Before Hide.md")

        panelController.editorView.setMarkedText(
            "하",
            selectedRange: NSRange(location: 1, length: 0),
            replacementRange: NSRange(location: 11, length: 0)
        )
        panelController.editorView.didChangeText()
        #expect(panelController.editorView.hasMarkedText())

        panelController.hide(restorePreviousApp: false)
        #expect(panelController.editorView.hasMarkedText() == false)
        #expect(controller.activeNoteURL?.lastPathComponent == "Before Hide하.md")
        #expect(FileManager.default.fileExists(atPath: folderURL.appendingPathComponent("Before Hide하.md").path))

        // 2b. New Note while marked text is active (keeps editorView focused)
        panelController.show()
        panelController.editorView.setMarkedText(
            "글",
            selectedRange: NSRange(location: 1, length: 0),
            replacementRange: NSRange(location: 0, length: (panelController.editorView.string as NSString).length)
        )
        panelController.editorView.didChangeText()
        #expect(panelController.editorView.hasMarkedText())

        let newNoteButton = panelController.headerView.newNoteButton
        #expect(newNoteButton.sendAction(newNoteButton.action, to: newNoteButton.target))
        #expect(panelController.editorView.hasMarkedText() == false)
        #expect(FileManager.default.fileExists(atPath: folderURL.appendingPathComponent("글.md").path))
        #expect(controller.activeNoteURL == nil)
        #expect(panelController.panel.firstResponder === panelController.editorView)

        // 2c. Termination flush while marked text is active
        panelController.editorView.setMarkedText(
            "종료",
            selectedRange: NSRange(location: 2, length: 0),
            replacementRange: NSRange(location: 0, length: 0)
        )
        panelController.editorView.didChangeText()
        #expect(panelController.editorView.hasMarkedText())

        panelController.flushBeforeTermination()
        #expect(panelController.editorView.hasMarkedText() == false)
        #expect(controller.activeNoteURL?.lastPathComponent == "종료.md")
        #expect(FileManager.default.fileExists(atPath: folderURL.appendingPathComponent("종료.md").path))

        panelController.hide(restorePreviousApp: false)
        panelController.panel.delegate = nil
        panelController.panel.close()
    }

    @Test("Slice 5: External edits reload when idle, self-writes are suppressed, IME/pending writes are protected, and external deletion preserves text")
    func externalSyncEditDeleteAndSelfWriteSuppression() async throws {
        let tempRoot = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let folderURL = tempRoot.appendingPathComponent("JotNote", isDirectory: true)
        let preferences = InMemoryPreferencesStore(noteFolderPath: folderURL.path)
        let folderManager = NoteFolderManager(preferences: preferences, defaultFolderURL: folderURL)
        let autosaveScheduler = ManualDebounceScheduler()
        let renameScheduler = ManualDebounceScheduler()
        var composingIME = false

        let controller = ActiveNoteController(
            preferences: preferences,
            folderManager: folderManager,
            autosaveScheduler: autosaveScheduler,
            renameScheduler: renameScheduler,
            isComposingIME: { composingIME },
            now: { fixedDate }
        )
        try controller.restoreActiveNote()

        let panelController = CapturePanelController(
            preferences: preferences,
            workspaceFocus: StubWorkspaceFocusAdapter(),
            screenProvider: {
                (CGRect(x: 0, y: 0, width: 1440, height: 900), [CGRect(x: 0, y: 0, width: 1440, height: 900)])
            },
            activeNoteController: controller
        )

        var reloadCount = 0
        let previousReloadHandler = controller.onTextReloaded
        controller.onTextReloaded = { reloaded in
            reloadCount += 1
            previousReloadHandler?(reloaded)
        }

        // Save initial note -> real ActiveNoteFileWatcher should NOT self-reload on Jot Note's own write.
        controller.editorTextDidChange("# Sync Note\nInitial line")
        autosaveScheduler.firePending()
        let noteURL = try #require(controller.activeNoteURL)
        #expect(noteURL.lastPathComponent == "Sync Note.md")
        #expect(reloadCount == 0)

        // Allow DispatchSource events from our own write to drain and verify zero self-reloads.
        try await Task.sleep(nanoseconds: 120_000_000)
        #expect(reloadCount == 0)

        // External atomic edit while idle -> reloads automatically via real ActiveNoteFileWatcher into editorView!
        try "# Sync Note\nEdited in Obsidian".write(to: noteURL, atomically: true, encoding: .utf8)
        for _ in 0..<25 where controller.text != "# Sync Note\nEdited in Obsidian" {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        #expect(controller.text == "# Sync Note\nEdited in Obsidian")
        #expect(panelController.editorView.string == "# Sync Note\nEdited in Obsidian")
        #expect(reloadCount == 1)

        // External edit is ignored while user has pending unsaved edits.
        controller.editorTextDidChange("# Sync Note\nLocal unsaved edit")
        try "# Sync Note\nCompeting external edit".write(to: noteURL, atomically: true, encoding: .utf8)
        controller.checkExternalFileChanges()
        #expect(controller.text == "# Sync Note\nLocal unsaved edit")
        #expect(reloadCount == 1)
        autosaveScheduler.firePending()

        // External edit is ignored while IME composition is active.
        composingIME = true
        try "# Sync Note\nDuring IME".write(to: noteURL, atomically: true, encoding: .utf8)
        controller.checkExternalFileChanges()
        #expect(controller.text == "# Sync Note\nLocal unsaved edit")
        #expect(reloadCount == 1)

        composingIME = false
        controller.checkExternalFileChanges()
        #expect(controller.text == "# Sync Note\nDuring IME")
        #expect(reloadCount == 2)

        // External deletion while open preserves in-memory text, clears stale URL, and recreates on next edit/save.
        try FileManager.default.removeItem(at: noteURL)
        controller.checkExternalFileChanges()
        #expect(controller.text == "# Sync Note\nDuring IME")
        #expect(panelController.editorView.string == "# Sync Note\nDuring IME")
        #expect(controller.activeNoteURL == nil)
        #expect(preferences.activeNotePath == nil)

        controller.editorTextDidChange("# Sync Note\nDuring IME\nRecovered edit")
        autosaveScheduler.firePending()
        let recreatedURL = try #require(controller.activeNoteURL)
        #expect(recreatedURL.lastPathComponent == "Sync Note.md")
        #expect(try String(contentsOf: recreatedURL, encoding: .utf8) == "# Sync Note\nDuring IME\nRecovered edit")

        panelController.panel.delegate = nil
        panelController.panel.close()
    }
}
