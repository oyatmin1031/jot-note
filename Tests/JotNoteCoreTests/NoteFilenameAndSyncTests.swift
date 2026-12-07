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

    private func title(_ text: String) -> String? {
        NoteFilenameDeriver.headingTitle(in: text)?.baseName
    }

    @Test("Only an opening H1 gives a title, with inline Markdown stripped")
    func headingTitles() {
        #expect(title("# Hello World\nBody text") == "Hello World")
        #expect(title("# **Buy** [milk](https://example.com) and ![pic](assets/a.png)") == "Buy milk and pic")
        #expect(title("# _Quoted_ ~~old~~ `code`") == "Quoted old code")
        #expect(title("# 3. snake_case_note") == "3. snake_case_note")

        let untitled = [
            "", "\n\n", "---", "plain line", "## H2", "#tag", "# ", "# !@#$%", "- item", "> # Quoted",
            "plain line\n# Later heading"
        ]
        for text in untitled {
            #expect(title(text) == nil, "\(text)")
        }
    }

    @Test("The H1 line range is in UTF-16 units, after frontmatter and blank lines")
    func headingLineRange() throws {
        let text = "---\r\ntag: 😀\r\n---\r\n\n# 제목 😀\nbody"
        let heading = try #require(NoteFilenameDeriver.headingTitle(in: text))
        #expect((text as NSString).substring(with: heading.lineRange) == "# 제목 😀")
    }

    @Test("Fallback names are recognized, numbered or not")
    func fallbackNames() {
        #expect(NoteFilenameDeriver.fallbackBaseName(for: fixedDate) == expectedFallbackBaseName)
        #expect(NoteFilenameDeriver.isFallbackBaseName(expectedFallbackBaseName))
        #expect(NoteFilenameDeriver.isFallbackBaseName("\(expectedFallbackBaseName) 2"))
        #expect(!NoteFilenameDeriver.isFallbackBaseName("Untitled"))
        #expect(!NoteFilenameDeriver.isFallbackBaseName("Untitled plan"))
    }

    @Test("Slice 2: Replaces unsafe characters, strips leading dots, and truncates safely at 200 UTF-8 bytes")
    func sanitizesUnsafeCharactersLeadingDotsAndUTF8Bytes() {
        #expect(title("#   2026/12/06: Plan\\Draft*1? \"A<B>C|D\"\u{0000}  ") == "2026-12-06- Plan Draft1 A B C D")
        #expect(title("# ...hidden.note") == "hidden.note")
        #expect(title("# . . . secret") == "secret")
        #expect(title("# ///:::*?\"<>|") == nil)

        // 80 Hangul syllables (240 UTF-8 bytes) -> truncated at 66 syllables (198 UTF-8 bytes) without splitting.
        #expect(title("# " + String(repeating: "가", count: 80)) == String(repeating: "가", count: 66))
        // 199 ASCII bytes + 3-byte Hangul character -> stops at 199 bytes without splitting Hangul.
        #expect(title("# " + String(repeating: "a", count: 199) + "한글") == String(repeating: "a", count: 199))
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

    @MainActor
    private struct PanelFixture {
        let folderURL: URL
        let preferences: InMemoryPreferencesStore
        let autosave = ManualDebounceScheduler()
        let rename = ManualDebounceScheduler()
        let controller: NoteController
        let panel: CapturePanelController

        var editor: NoteEditorView { panel.editorView }
        var fileName: String? { controller.noteURL?.lastPathComponent }

        init(root: URL, now: Date) throws {
            folderURL = root.appendingPathComponent("JotNote", isDirectory: true)
            preferences = InMemoryPreferencesStore(noteFolderPath: folderURL.path)
            controller = NoteController(
                preferences: preferences,
                folderManager: NoteFolderManager(preferences: preferences, defaultFolderURL: folderURL),
                autosaveScheduler: autosave,
                renameScheduler: rename,
                now: { now }
            )
            try controller.restore()
            panel = CapturePanelController(
                preferences: preferences,
                workspaceFocus: StubWorkspaceFocusAdapter(),
                screenProvider: {
                    (CGRect(x: 0, y: 0, width: 1440, height: 900), [CGRect(x: 0, y: 0, width: 1440, height: 900)])
                },
                activeNoteController: controller
            )
            panel.isPinned = true
            panel.show()
        }

        func type(_ text: String) {
            editor.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        }

        func compose(_ text: String) {
            editor.setMarkedText(
                text,
                selectedRange: NSRange(location: (text as NSString).length, length: 0),
                replacementRange: NSRange(location: NSNotFound, length: 0)
            )
            editor.didChangeText()
        }

        func fireTimers() {
            autosave.firePending()
            rename.firePending()
        }

        func files() throws -> [String] {
            try FileManager.default.contentsOfDirectory(atPath: folderURL.path).sorted()
        }

        func close() {
            panel.hide(restorePreviousApp: false)
            panel.panel.delegate = nil
            panel.panel.close()
        }
    }

    @Test("The H1 becomes the title once, when the caret leaves its line; later H1 edits do not rename")
    func headingTitleTakenOnce() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let fx = try PanelFixture(root: root, now: fixedDate)
        defer { fx.close() }

        fx.type("# 회의")
        fx.fireTimers()
        #expect(fx.fileName == "\(expectedFallbackBaseName).md")
        #expect(fx.panel.headerView.displayedTitle == "회의")

        fx.type(" 메모")
        fx.fireTimers()
        #expect(fx.fileName == "\(expectedFallbackBaseName).md")

        fx.type("\n")
        fx.fireTimers()
        #expect(try fx.files() == ["회의 메모.md"])
        #expect(fx.controller.isTitleExplicit)
        #expect(fx.preferences.activeNotePath == fx.controller.noteURL?.path)

        fx.editor.setSelectedRange(NSRange(location: 2, length: 0))
        fx.type("새 ")
        fx.editor.setSelectedRange(NSRange(location: (fx.editor.string as NSString).length, length: 0))
        fx.fireTimers()
        fx.controller.flush()
        #expect(fx.controller.text == "# 새 회의 메모\n")
        #expect(try fx.files() == ["회의 메모.md"])
    }

    @Test("A Note without an H1 stays untitled until one is added at the top and the caret moves off it")
    func headingAddedLater() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let fx = try PanelFixture(root: root, now: fixedDate)
        defer { fx.close() }

        fx.type("우유 사기\n내일")
        fx.fireTimers()
        fx.controller.flush()
        #expect(try fx.files() == ["\(expectedFallbackBaseName).md"])
        #expect(!fx.controller.isTitleExplicit)

        fx.editor.setSelectedRange(NSRange(location: 0, length: 0))
        fx.type("# ")
        fx.fireTimers()
        #expect(try fx.files() == ["\(expectedFallbackBaseName).md"])

        // Moving the caret is enough; no further edit is needed.
        fx.editor.setSelectedRange(NSRange(location: (fx.editor.string as NSString).length, length: 0))
        fx.rename.firePending()
        #expect(try fx.files() == ["우유 사기.md"])
    }

    @Test("The title waits for IME composition to end")
    func headingTitleWaitsForIME() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let fx = try PanelFixture(root: root, now: fixedDate)
        defer { fx.close() }

        fx.type("# 제목\n")
        fx.compose("한")
        #expect(fx.editor.hasMarkedText())
        fx.fireTimers()
        #expect(fx.fileName == "\(expectedFallbackBaseName).md")

        fx.editor.unmarkText()
        #expect(fx.rename.hasPendingAction)
        fx.rename.firePending()
        #expect(try fx.files() == ["제목.md"])
    }

    @Test("Hide, New Note and quit commit marked text and take the H1 even with the caret on it")
    func flushTakesHeadingTitle() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let fx = try PanelFixture(root: root, now: fixedDate)
        defer { fx.close() }

        fx.type("# 숨")
        fx.compose("김")
        fx.panel.hide(restorePreviousApp: false)
        #expect(fx.fileName == "숨김.md")

        fx.panel.show()
        fx.panel.startNewNote()
        fx.type("# 새 노")
        fx.compose("트")
        fx.panel.startNewNote()
        #expect(fx.controller.noteURL == nil)
        #expect(fx.panel.headerView.displayedTitle == "Untitled")

        fx.type("# 종")
        fx.compose("료")
        fx.panel.flushBeforeTermination()
        #expect(try Set(fx.files()) == ["숨김.md", "새 노트.md", "종료.md"])
    }

    @Test("Emptying a titled Note and hiding deletes it; what is typed next is a new untitled Note")
    func emptiedNoteForgetsTitle() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let fx = try PanelFixture(root: root, now: fixedDate)
        defer { fx.close() }

        fx.type("# Old\n")
        fx.fireTimers()
        fx.editor.selectAll(nil)
        fx.type("")
        fx.panel.hide(restorePreviousApp: false)
        #expect(try fx.files().isEmpty)

        fx.panel.show()
        fx.type("# New\n")
        fx.fireTimers()
        #expect(try fx.files() == ["New.md"])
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

        let controller = NoteController(
            preferences: preferences,
            folderManager: folderManager,
            autosaveScheduler: autosaveScheduler,
            renameScheduler: renameScheduler,
            isComposingIME: { composingIME },
            now: { fixedDate }
        )
        try controller.restore()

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

        // Save initial note -> real NoteFileWatcher should NOT self-reload on Jot Note's own write.
        controller.editorTextDidChange("# Sync Note\nInitial line")
        controller.flush()
        let noteURL = try #require(controller.noteURL)
        #expect(noteURL.lastPathComponent == "Sync Note.md")
        #expect(reloadCount == 0)

        // Allow DispatchSource events from our own write to drain and verify zero self-reloads.
        try await Task.sleep(nanoseconds: 120_000_000)
        #expect(reloadCount == 0)

        // External atomic edit while idle -> reloads automatically via real NoteFileWatcher into editorView!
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
        #expect(controller.noteURL == nil)
        #expect(preferences.activeNotePath == nil)

        controller.editorTextDidChange("# Sync Note\nDuring IME\nRecovered edit")
        autosaveScheduler.firePending()
        let recreatedURL = try #require(controller.noteURL)
        #expect(recreatedURL.lastPathComponent == "Sync Note.md")
        #expect(try String(contentsOf: recreatedURL, encoding: .utf8) == "# Sync Note\nDuring IME\nRecovered edit")

        panelController.panel.delegate = nil
        panelController.panel.close()
    }
}
