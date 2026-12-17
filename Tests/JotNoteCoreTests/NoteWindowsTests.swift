import AppKit
import Foundation
import Testing
@testable import JotNoteCore

@Suite("Note Titles and Note Windows")
@MainActor
struct NoteWindowsTests {
    @MainActor
    private final class NullWatcher: NoteFileWatching {
        func startWatching(url: URL, onEvent: @escaping @MainActor () -> Void) {}
        func stopWatching() {}
    }

    /// Fires every pending debounced action across all controllers made by a `Fixture`.
    @MainActor
    private final class SchedulerGroup {
        private var schedulers: [ManualDebounceScheduler] = []
        func make() -> ManualDebounceScheduler {
            let scheduler = ManualDebounceScheduler()
            schedulers.append(scheduler)
            return scheduler
        }
        func firePending() { schedulers.forEach { $0.firePending() } }
    }

    @MainActor
    private struct Fixture {
        let root: URL
        let folder: URL
        let preferences: InMemoryPreferencesStore
        let folderManager: NoteFolderManager
        let autosave = SchedulerGroup()
        let rename = SchedulerGroup()

        func makeController(locationStore: NoteLocationStore? = nil) -> NoteController {
            NoteController(
                preferences: preferences,
                folderManager: folderManager,
                autosaveScheduler: autosave.make(),
                renameScheduler: rename.make(),
                fileWatcher: NullWatcher(),
                locationStore: locationStore
            )
        }

        func files() throws -> [String] {
            try FileManager.default.contentsOfDirectory(atPath: folder.path)
                .filter { $0.hasSuffix(".md") }
                .sorted()
        }

        func write(_ name: String, _ text: String) throws -> URL {
            let url = folder.appendingPathComponent(name)
            try text.write(to: url, atomically: true, encoding: .utf8)
            return url
        }
    }

    private func makeFixture() throws -> Fixture {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("jotnote-windows-\(UUID().uuidString)", isDirectory: true)
            .resolvingSymlinksInPath().standardizedFileURL
        let folder = root.appendingPathComponent("Notes", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let preferences = InMemoryPreferencesStore(noteFolderPath: folder.path)
        return Fixture(root: root, folder: folder, preferences: preferences, folderManager: NoteFolderManager(preferences: preferences))
    }

    private func makeManager(_ fixture: Fixture, picked: URL? = nil, messages: Box<[String]>? = nil) -> NoteWindowManager {
        NoteWindowManager(
            preferences: fixture.preferences,
            folderManager: fixture.folderManager,
            makeNoteController: { store in fixture.makeController(locationStore: store) },
            filePicker: { _ in picked },
            presentMessage: { messages?.value.append($0) },
            screenFrameProvider: { CGRect(x: 0, y: 0, width: 1440, height: 900) }
        )
    }

    private final class Box<T> {
        var value: T
        init(_ value: T) { self.value = value }
    }

    // MARK: H1 titles

    @Test("H1 titles skip frontmatter, code fences, blank and image-only lines")
    func headingTitleSkipsNonTitleLines() {
        func title(_ text: String) -> String? { NoteFilenameDeriver.headingTitle(in: text)?.baseName }
        #expect(title("---\ntags: [a]\n---\n# Real Title\nbody") == "Real Title")
        #expect(title("```swift\n# not this\n```\n# After code") == "After code")
        #expect(title("![](assets/a.png)\n\n# Caption line") == "Caption line")
        #expect(title("---\ntitle: unfinished\n# No") == nil)
        #expect(title("```\n# only code") == nil)
    }

    @Test("Typed titles are sanitized like derived ones")
    func sanitizeTitle() {
        #expect(NoteFilenameDeriver.sanitizeTitle("  Plan: Q1/Q2  ") == "Plan- Q1-Q2")
        #expect(NoteFilenameDeriver.sanitizeTitle("Report.md") == "Report")
        #expect(NoteFilenameDeriver.sanitizeTitle("...hidden") == "hidden")
        #expect(NoteFilenameDeriver.sanitizeTitle("!!!") == nil)
    }

    // MARK: Explicit titles

    @Test("Explicit title renames now and ignores H1 edits; clearing takes the H1, or keeps the name without one")
    func explicitTitleLifecycle() throws {
        let fx = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fx.root) }
        let controller = fx.makeController()

        controller.editorTextDidChange("# First line\nbody")
        fx.autosave.firePending()
        #expect(try fx.files() == ["First line.md"])

        controller.setTitle("Project Plan")
        #expect(try fx.files() == ["Project Plan.md"])
        #expect(controller.isTitleExplicit)
        #expect(fx.preferences.isActiveNoteTitleExplicit)
        #expect(controller.currentState.titleBaseName == "Project Plan")

        controller.editorTextDidChange("# Changed heading\nbody")
        fx.autosave.firePending()
        fx.rename.firePending()
        controller.flush()
        #expect(try fx.files() == ["Project Plan.md"])

        controller.setTitle("")
        #expect(controller.isTitleExplicit)
        #expect(try fx.files() == ["Changed heading.md"])

        controller.editorTextDidChange("no heading")
        controller.flush()
        controller.setTitle("")
        #expect(try fx.files() == ["Changed heading.md"])
        #expect(controller.currentState.titleBaseName == "Changed heading")
    }

    @Test("Explicit title set before typing names the file created on first input; collisions get numbered")
    func explicitTitleBeforeContent() throws {
        let fx = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fx.root) }
        _ = try fx.write("Ideas.md", "existing")
        let controller = fx.makeController()

        controller.setTitle("Ideas")
        #expect(try fx.files() == ["Ideas.md"])
        controller.editorTextDidChange("# Something else")
        fx.autosave.firePending()
        #expect(try fx.files() == ["Ideas 2.md", "Ideas.md"])
        #expect(controller.currentState.titleBaseName == "Ideas 2")
    }

    @Test("Notes with maximum-length titles save to disk, including a numbered duplicate")
    func maximumLengthTitles() throws {
        let fx = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fx.root) }
        let long = String(repeating: "가", count: 80)
        for _ in 0..<2 {
            let controller = fx.makeController()
            controller.editorTextDidChange("# \(long)")
            controller.flush()
        }
        let base = String(repeating: "가", count: 66)
        #expect(try Set(fx.files()) == ["\(base).md", "\(base) 2.md"])
    }

    @Test("Decomposed Hangul titles are composed before the length limit, so they can be extended and saved")
    func decomposedHangulTitles() throws {
        let fx = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fx.root) }
        let full = String(repeating: "한", count: 60)
        let decomposed = full.decomposedStringWithCanonicalMapping
        #expect(NoteFilenameDeriver.sanitizeTitle(decomposed).map { Array($0.utf8) } == Array(full.utf8))

        let controller = fx.makeController()
        try controller.open(url: try fx.write("\(decomposed).md", "body"))
        controller.setTitle(controller.currentState.titleBaseName + "기")
        #expect(controller.saveStatus == .saved)
        #expect(controller.currentState.titleBaseName == full + "기")
        #expect(try fx.files() == ["\(full)기.md"])
    }

    @Test("Explicit mode survives restore and New Note resets to untitled")
    func explicitModePersists() throws {
        let fx = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fx.root) }
        let first = fx.makeController()
        first.editorTextDidChange("hello")
        fx.autosave.firePending()
        first.setTitle("Keep Me")

        let restored = fx.makeController()
        try restored.restore()
        #expect(restored.isTitleExplicit)
        restored.editorTextDidChange("# Different")
        restored.flush()
        #expect(try fx.files() == ["Keep Me.md"])

        restored.startNewNote()
        #expect(!restored.isTitleExplicit)
        #expect(fx.preferences.isActiveNoteTitleExplicit == false)
    }

    @Test("Opening an existing file keeps its name; files outside the Note Folder open too")
    func openExistingFile() throws {
        let fx = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fx.root) }
        let url = try fx.write("회의록.md", "# 다른 첫 줄\n내용")
        let store = ObservableNoteLocationStore()
        let controller = fx.makeController(locationStore: store)

        try controller.open(url: url)
        #expect(controller.text == "# 다른 첫 줄\n내용")
        #expect(controller.isTitleExplicit)
        #expect(store.notePath == url.path)
        controller.editorTextDidChange("# 바뀐 첫 줄\n내용")
        controller.flush()
        #expect(try fx.files() == ["회의록.md"])

        let outside = fx.root.appendingPathComponent("outside.md")
        try "x".write(to: outside, atomically: true, encoding: .utf8)
        try controller.open(url: outside)
        #expect(controller.text == "x")
        #expect(controller.noteURL == outside)
    }

    @Test("Renaming keeps a Note in its own folder, inside a subfolder or outside the Note Folder")
    func renameStaysInOwnFolder() throws {
        let fx = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fx.root) }
        let subfolder = fx.folder.appendingPathComponent("Projects", isDirectory: true)
        let outsideFolder = fx.root.appendingPathComponent("Elsewhere", isDirectory: true)
        for (folder, name) in [(subfolder, "Draft.md"), (outsideFolder, "Other.md")] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent(name)
            try "body".write(to: url, atomically: true, encoding: .utf8)
            try "taken".write(to: folder.appendingPathComponent("Renamed.md"), atomically: true, encoding: .utf8)
            let controller = fx.makeController()
            try controller.open(url: url)

            controller.setTitle("Renamed")

            #expect(controller.noteURL == folder.appendingPathComponent("Renamed 2.md"))
            #expect(try String(contentsOf: folder.appendingPathComponent("Renamed 2.md"), encoding: .utf8) == "body")
        }
        #expect(try fx.files().isEmpty)
    }

    // MARK: Note Windows

    @Test("Note Windows autosave independently; untouched or emptied windows leave no file on close")
    func independentWindows() throws {
        let fx = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fx.root) }
        let manager = makeManager(fx)

        let a = manager.newNoteWindow()
        let b = manager.newNoteWindow()
        let untouched = manager.newNoteWindow()
        #expect(manager.windows.count == 3)

        a.noteController.editorTextDidChange("# Alpha")
        b.noteController.editorTextDidChange("# Beta")
        a.flush()
        b.flush()
        #expect(try fx.files() == ["Alpha.md", "Beta.md"])

        b.noteController.editorTextDidChange("")
        b.close()
        untouched.close()
        #expect(try fx.files() == ["Alpha.md"])
        #expect(manager.windows.count == 1)
        #expect(fx.preferences.noteWindowRecords.map(\.notePath) == [fx.folder.appendingPathComponent("Alpha.md").path])
    }

    @Test("Opening reuses an untouched requester, focuses duplicates, defers to the Capture Panel, and opens outside files")
    func openRules() throws {
        let fx = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fx.root) }
        let noteURL = try fx.write("Ref.md", "reference")
        let activeURL = try fx.write("Active.md", "active")
        let messages = Box<[String]>([])
        let manager = makeManager(fx, picked: noteURL, messages: messages)
        var focusedCapture = 0
        manager.activeNoteURLProvider = { activeURL }
        manager.onFocusCapturePanel = { focusedCapture += 1 }

        let requester = manager.newNoteWindow()
        manager.presentOpenPanel(requester: requester)
        #expect(manager.windows.count == 1)
        #expect(requester.noteController.noteURL == noteURL)
        #expect(requester.displayTitle == "Ref")

        let again = manager.openNote(at: noteURL)
        #expect(again === requester)
        #expect(manager.windows.count == 1)

        #expect(manager.openNote(at: activeURL) == nil)
        #expect(focusedCapture == 1)

        let outside = fx.root.appendingPathComponent("outside.md")
        try "x".write(to: outside, atomically: true, encoding: .utf8)
        let outsideWindow = try #require(manager.openNote(at: outside))
        #expect(outsideWindow.noteController.noteURL == outside)
        #expect(messages.value.isEmpty)
        #expect(manager.windows.count == 2)

        let relaunched = makeManager(fx)
        relaunched.restoreWindows()
        #expect(relaunched.windows.compactMap(\.noteController.noteURL) == [noteURL, outside])
    }

    @Test("Restore reopens saved windows with frame, pin and title mode, skipping missing and empty records")
    func restore() throws {
        let fx = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fx.root) }
        let kept = try fx.write("Untitled 2026-12-07 10-00-00.md", "kept")
        // Saved by a version whose titles followed the first line: it has a name, so it keeps it.
        let legacy = try fx.write("Legacy.md", "# Other")
        let frame = CGRect(x: 100, y: 120, width: 480, height: 400)
        fx.preferences.noteWindowRecords = [
            NoteWindowRecord(notePath: kept.path, isTitleExplicit: false, frame: frame, isPinned: true),
            NoteWindowRecord(notePath: legacy.path, isTitleExplicit: false, frame: frame, isPinned: false),
            NoteWindowRecord(notePath: fx.folder.appendingPathComponent("Gone.md").path, isTitleExplicit: true, frame: frame, isPinned: false),
            NoteWindowRecord(notePath: nil, isTitleExplicit: false, frame: frame, isPinned: false)
        ]

        let manager = makeManager(fx)
        manager.restoreWindows()

        #expect(manager.windows.count == 2)
        let window = try #require(manager.windows.first)
        #expect(window.noteController.noteURL == kept)
        #expect(window.isPinned)
        #expect(window.noteController.isTitleExplicit == false)
        #expect(window.window.frame.size == frame.size)
        #expect(fx.preferences.noteWindowRecords.count == 2)
        manager.windows.forEach { $0.flush() }
        #expect(manager.windows.last?.noteController.isTitleExplicit == true)
        #expect(FileManager.default.fileExists(atPath: legacy.path))
    }

    @Test("Folder switch closes all Note Windows after flushing; termination keeps records")
    func closeAllAndTermination() throws {
        let fx = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fx.root) }
        let manager = makeManager(fx)
        let window = manager.newNoteWindow()
        window.noteController.editorTextDidChange("# Pending")

        manager.flushForTermination()
        #expect(try fx.files() == ["Pending.md"])
        #expect(fx.preferences.noteWindowRecords.count == 1)

        let manager2 = makeManager(fx)
        manager2.restoreWindows()
        #expect(manager2.windows.count == 1)
        manager2.windows.first?.noteController.editorTextDidChange("# Pending\nedited")
        manager2.closeAll()
        #expect(manager2.windows.isEmpty)
        #expect(fx.preferences.noteWindowRecords.isEmpty)
        #expect(try String(contentsOf: fx.folder.appendingPathComponent("Pending.md"), encoding: .utf8) == "# Pending\nedited")
    }

    @Test("Menu bar menu lists open Note Windows by Note Title")
    func statusMenuListsWindows() throws {
        let fx = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fx.root) }
        let model = SettingsModel(
            preferences: fx.preferences,
            folderManager: fx.folderManager,
            activeNoteController: fx.makeController(),
            hotkeyManager: GlobalHotkeyManager(onTrigger: {}),
            launchAtLoginService: InMemoryLaunchAtLoginService()
        )
        var shown: [Int] = []
        let menu = StatusMenuController(
            settingsModel: model,
            onOpenCapturePanel: {},
            onNewNote: {},
            noteWindowTitles: { ["Alpha", "Beta"] },
            onShowNoteWindow: { shown.append($0) },
            onOpenNoteFolder: {},
            onOpenSettings: {},
            onQuit: {}
        )
        menu.rebuildNoteWindowItems()
        #expect(menu.listedNoteWindowTitles == ["Alpha", "Beta"])
        let beta = try #require(menu.menu.items.first { $0.title == "Beta" })
        _ = beta.target?.perform(beta.action, with: beta)
        #expect(shown == [1])
    }

    // MARK: Close button

    @Test("Close button saves and closes a Note Window, committing a title still being edited")
    func closeButtonClosesNoteWindow() throws {
        let fx = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fx.root) }
        let manager = makeManager(fx)
        let controller = manager.newNoteWindow()
        controller.noteController.editorTextDidChange("# Draft")
        let header = controller.window.headerView
        controller.window.makeFirstResponder(header.titleField)
        let fieldEditor = try #require(header.titleField.currentEditor() as? NSTextView)
        fieldEditor.insertText("Final", replacementRange: NSRange(location: 0, length: 0))

        controller.window.standardWindowButton(.closeButton)?.performClick(nil)

        #expect(manager.windows.isEmpty)
        #expect(!controller.window.isVisible)
        #expect(fx.preferences.noteWindowRecords.isEmpty)
        #expect(try fx.files() == ["Final.md"])
    }

    @Test("Focusing the most recent Note Window picks the visible one used most recently")
    func focusMostRecentNoteWindow() throws {
        let fx = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fx.root) }
        let manager = makeManager(fx)
        #expect(manager.focusMostRecentWindow() == nil)

        let first = manager.newNoteWindow()
        let second = manager.newNoteWindow()
        #expect(manager.focusMostRecentWindow() === second)

        first.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification, object: first.window))
        #expect(manager.focusMostRecentWindow() === first)

        first.window.orderOut(nil)
        #expect(manager.focusMostRecentWindow() === second)

        second.close()
        #expect(manager.focusMostRecentWindow() == nil)
    }

    @Test("The Capture Panel opens an empty Note Window and keeps its own Note", arguments: [false, true])
    func newNoteWindowFromCapturePanel(usesShortcut: Bool) throws {
        let fx = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fx.root) }
        let manager = makeManager(fx)
        let active = fx.makeController()
        let panelController = CapturePanelController(preferences: fx.preferences, activeNoteController: active)
        panelController.onNewNoteWindowRequested = { manager.newNoteWindow() }
        active.editorTextDidChange("# Keep")

        if usesShortcut {
            panelController.panel.onNewNoteWindowShortcut?()
        } else {
            panelController.headerView.newNoteWindowButton.performClick(nil)
        }

        #expect(manager.windows.count == 1)
        let window = try #require(manager.windows.first)
        defer { window.close() }
        #expect(window.noteController.text.isEmpty)
        #expect(active.text == "# Keep")
    }

    @Test("Closing the Capture Panel's Note saves it and starts a fresh one", arguments: [false, true])
    func closingCapturePanelNote(usesShortcut: Bool) throws {
        let fx = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fx.root) }
        let active = fx.makeController()
        let panelController = CapturePanelController(preferences: fx.preferences, activeNoteController: active)
        panelController.isPinned = true
        panelController.show()
        active.editorTextDidChange("# Keep")

        if usesShortcut {
            panelController.panel.onCloseShortcut?()
        } else {
            panelController.panel.standardWindowButton(.closeButton)?.performClick(nil)
        }

        #expect(!panelController.isVisible)
        #expect(panelController.isPinned)
        #expect(active.text.isEmpty)
        #expect(active.noteURL == nil)
        #expect(panelController.editorView.string.isEmpty)
        #expect(try fx.files() == ["Keep.md"])
    }

    @Test("Closing keeps the Note in the Capture Panel when it cannot be saved")
    func closingUnsavableNoteKeepsIt() throws {
        let fx = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fx.root) }
        let active = fx.makeController()
        let panelController = CapturePanelController(preferences: fx.preferences, activeNoteController: active)
        panelController.show()
        try FileManager.default.removeItem(at: fx.folder)
        try "not a folder".write(to: fx.folder, atomically: true, encoding: .utf8)
        active.editorTextDidChange("precious")

        panelController.closeNote()

        #expect(!panelController.isVisible)
        #expect(active.text == "precious")
    }

    @Test("Clearing the header title of a Note without an H1 shows its name again")
    func clearingTitleWithoutHeading() throws {
        let fx = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fx.root) }
        let manager = makeManager(fx)
        let controller = try #require(manager.openNote(at: try fx.write("Ref.md", "reference")))
        defer { controller.close() }
        let header = controller.window.headerView
        controller.window.makeFirstResponder(header.titleField)
        let fieldEditor = try #require(header.titleField.currentEditor() as? NSTextView)
        fieldEditor.selectAll(nil)
        fieldEditor.deleteBackward(nil)
        fieldEditor.doCommand(by: #selector(NSResponder.insertNewline(_:)))

        #expect(header.displayedTitle == "Ref")
        #expect(header.titleField.stringValue == "Ref")
        #expect(try fx.files() == ["Ref.md"])
    }

    // MARK: Header dragging

    private final class DragSpyWindow: NSWindow {
        var dragCount = 0
        override func performDrag(with event: NSEvent) { dragCount += 1 }
    }

    @Test("Pressing the header title drags the window; only a double-click edits the title")
    func headerTitleDragsWindow() throws {
        let window = DragSpyWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 100),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        let header = CapturePanelHeaderView(frame: .zero)
        let content = try #require(window.contentView)
        content.addSubview(header)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: content.topAnchor),
            header.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: content.trailingAnchor)
        ])
        content.layoutSubtreeIfNeeded()
        // A window delivers mouse events only while it is on screen.
        window.alphaValue = 0
        window.orderFrontRegardless()
        defer { window.close() }
        let field = header.titleField
        // Focus starts in the Note editor, as it does in the app.
        let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 560, height: 40))
        content.addSubview(editor)
        window.makeFirstResponder(editor)
        #expect(field.currentEditor() == nil)
        func press(clickCount: Int) throws {
            let event = try #require(NSEvent.mouseEvent(
                with: .leftMouseDown,
                location: field.convert(NSPoint(x: field.bounds.midX, y: field.bounds.midY), to: nil),
                modifierFlags: [],
                timestamp: 0,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 0,
                clickCount: clickCount,
                pressure: 1
            ))
            // Through the window, which gives the clicked view focus before its mouseDown.
            window.sendEvent(event)
        }

        try press(clickCount: 1)
        #expect(window.dragCount == 1)
        #expect(field.currentEditor() == nil)

        try press(clickCount: 2)
        #expect(window.dragCount == 1)
        #expect(field.currentEditor() != nil)
    }

    // MARK: Translucency

    @Test("Windows set to fade use the inactive opacity only while not key")
    func translucencyAlpha() {
        let window = NoteWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200))
        #expect(window.alphaValue == 1)
        window.inactiveOpacity = 0.4
        window.isTranslucentWhenInactive = true
        #expect(!window.isKeyWindow)
        #expect(abs(window.alphaValue - 0.4) < 0.001)
        window.isTranslucentWhenInactive = false
        #expect(window.alphaValue == 1)
    }

    @Test("Fade toggle persists for the Capture Panel and Note Window records; opacity fans out and clamps")
    func translucencyPersistence() throws {
        let fx = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fx.root) }

        let panelController = CapturePanelController(preferences: fx.preferences)
        panelController.toggleTranslucentWhenInactive()
        #expect(fx.preferences.isCapturePanelTranslucentWhenInactive)
        #expect(panelController.panel.isTranslucentWhenInactive)

        let manager = makeManager(fx)
        let window = manager.newNoteWindow()
        window.setTranslucentWhenInactive(true)
        #expect(fx.preferences.noteWindowRecords.first?.isTranslucentWhenInactive == true)
        manager.applyInactiveOpacity(0.3)
        #expect(window.window.inactiveOpacity == 0.3)

        let model = SettingsModel(
            preferences: fx.preferences,
            folderManager: fx.folderManager,
            activeNoteController: fx.makeController(),
            hotkeyManager: GlobalHotkeyManager(onTrigger: {}),
            launchAtLoginService: InMemoryLaunchAtLoginService()
        )
        var reported: [CGFloat] = []
        model.onInactiveWindowOpacityChanged = { reported.append($0) }
        model.setInactiveWindowOpacity(0.05)
        model.setInactiveWindowOpacity(0.7)
        #expect(reported == [PreferencesDefaults.minInactiveWindowOpacity, 0.7])
        #expect(fx.preferences.inactiveWindowOpacity == 0.7)
    }

    @Test("Window records saved before the fade option decode with fading off")
    func legacyRecordDecode() throws {
        let legacy = #"[{"notePath":"/tmp/a.md","isTitleExplicit":true,"frame":[[1,2],[300,200]],"isPinned":false}]"#
        let records = try JSONDecoder().decode([NoteWindowRecord].self, from: Data(legacy.utf8))
        #expect(records.first?.isTranslucentWhenInactive == false)
        #expect(records.first?.notePath == "/tmp/a.md")
    }
}
