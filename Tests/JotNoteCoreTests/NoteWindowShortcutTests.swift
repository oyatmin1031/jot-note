import AppKit
import Foundation
import Testing
@testable import JotNoteCore

@Suite("Global shortcut and the former Capture Panel's Note")
@MainActor
struct NoteWindowShortcutTests {
    @MainActor
    private final class NullWatcher: NoteFileWatching {
        func startWatching(url: URL, onEvent: @escaping @MainActor () -> Void) {}
        func stopWatching() {}
    }

    @MainActor
    private final class FakeActivation: AppActivating {
        var isActive = false
        var activations = 0
        var hides = 0
        func activateAllWindows() { activations += 1 }
        func hide() { hides += 1 }
    }

    private struct Fixture {
        let folder: URL
        let preferences: InMemoryPreferencesStore
        let activation: FakeActivation
        let manager: NoteWindowManager

        func write(_ name: String, _ text: String) throws -> URL {
            let url = folder.appendingPathComponent(name)
            try text.write(to: url, atomically: true, encoding: .utf8)
            return url
        }
    }

    private func makeFixture(configure: (InMemoryPreferencesStore, URL) throws -> Void = { _, _ in }) throws -> Fixture {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("jotnote-shortcut-\(UUID().uuidString)/Notes", isDirectory: true)
            .resolvingSymlinksInPath().standardizedFileURL
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let preferences = InMemoryPreferencesStore(noteFolderPath: folder.path)
        try configure(preferences, folder)
        let folderManager = NoteFolderManager(preferences: preferences)
        let activation = FakeActivation()
        let manager = NoteWindowManager(
            preferences: preferences,
            folderManager: folderManager,
            makeNoteController: { store in
                NoteController(
                    preferences: preferences,
                    folderManager: folderManager,
                    autosaveScheduler: ManualDebounceScheduler(),
                    renameScheduler: ManualDebounceScheduler(),
                    fileWatcher: NullWatcher(),
                    locationStore: store
                )
            },
            filePicker: { _ in nil },
            presentMessage: { _ in },
            screenFrameProvider: { CGRect(x: 0, y: 0, width: 1440, height: 900) },
            appActivation: activation
        )
        return Fixture(folder: folder, preferences: preferences, activation: activation, manager: manager)
    }

    @Test("With Note Windows open, the shortcut brings them all forward")
    func bringsOpenWindowsForward() throws {
        let fx = try makeFixture()
        let note = try fx.write("Plan.md", "plan")
        fx.manager.openNote(at: note)
        fx.manager.newNoteWindow()

        fx.manager.toggleFromGlobalShortcut()

        #expect(fx.activation.activations == 1)
        #expect(fx.activation.hides == 0)
        #expect(fx.manager.windows.count == 2)
    }

    @Test("The shortcut focuses the Note Window used most recently")
    func focusesMostRecentWindow() throws {
        let fx = try makeFixture()
        let first = fx.manager.newNoteWindow()
        let second = fx.manager.newNoteWindow()
        defer { fx.manager.closeAll() }
        first.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification, object: first.window))
        first.window.orderOut(nil)
        second.window.orderOut(nil)

        fx.manager.toggleFromGlobalShortcut()

        #expect(first.window.isVisible)
        #expect(!second.window.isVisible)
    }

    @Test("With no Note Window open, the shortcut reopens the Note closed last")
    func reopensLastClosedNote() throws {
        let fx = try makeFixture()
        let note = try fx.write("Plan.md", "plan")
        let window = try #require(fx.manager.openNote(at: note))
        window.close()
        #expect(fx.manager.windows.isEmpty)
        #expect(fx.preferences.lastClosedNotePath == note.path)

        fx.manager.toggleFromGlobalShortcut()

        #expect(fx.manager.windows.count == 1)
        #expect(fx.manager.windows.first?.noteController.noteURL == note)
    }

    @Test("With no Note Window open and no Note to reopen, the shortcut opens an empty Note Window")
    func opensEmptyWindowWithoutLastNote() throws {
        let fx = try makeFixture()
        fx.preferences.lastClosedNotePath = fx.folder.appendingPathComponent("Gone.md").path

        fx.manager.toggleFromGlobalShortcut()

        #expect(fx.manager.windows.count == 1)
        #expect(fx.manager.windows.first?.isUntouched == true)
    }

    @Test("Changing the Note Folder forgets the Note closed last")
    func folderChangeForgetsLastClosedNote() throws {
        let fx = try makeFixture()
        let note = try fx.write("Plan.md", "plan")
        fx.manager.openNote(at: note)

        fx.manager.closeAll()

        #expect(fx.preferences.lastClosedNotePath == nil)
    }

    @Test("The Capture Panel's Note opens once in a Note Window where the panel was")
    func adoptsCapturePanelNote() throws {
        let panelFrame = CGRect(x: 100, y: 120, width: 500, height: 400)
        var notePath = ""
        let fx = try makeFixture { preferences, folder in
            let url = folder.appendingPathComponent("Inbox.md")
            try "inbox".write(to: url, atomically: true, encoding: .utf8)
            notePath = url.path
            preferences.activeNotePath = url.path
            preferences.isActiveNoteTitleExplicit = true
            preferences.capturePanelFrame = panelFrame
            preferences.isPinned = true
            preferences.isCapturePanelTranslucentWhenInactive = true
        }

        fx.manager.restoreWindows()

        let window = try #require(fx.manager.windows.first)
        #expect(fx.manager.windows.count == 1)
        #expect(window.noteController.noteURL?.path == notePath)
        #expect(window.noteController.text == "inbox")
        #expect(window.window.frame == panelFrame)
        #expect(window.isPinned)
        #expect(window.isTranslucentWhenInactive)
        #expect(fx.preferences.activeNotePath == nil)
        #expect(fx.preferences.capturePanelFrame == nil)
        #expect(fx.preferences.noteWindowRecords.map(\.notePath) == [notePath])

        // Restored as an ordinary Note Window from then on, not opened a second time.
        let relaunched = try makeFixture { preferences, _ in
            preferences.noteWindowRecords = fx.preferences.noteWindowRecords
        }
        relaunched.manager.restoreWindows()
        #expect(relaunched.manager.windows.count == 1)
    }

    @Test("The Capture Panel's Note is not opened twice when a Note Window already shows it")
    func doesNotDuplicateCapturePanelNote() throws {
        let fx = try makeFixture { preferences, folder in
            let url = folder.appendingPathComponent("Inbox.md")
            try "inbox".write(to: url, atomically: true, encoding: .utf8)
            preferences.activeNotePath = url.path
            preferences.noteWindowRecords = [
                NoteWindowRecord(notePath: url.path, isTitleExplicit: true, frame: CGRect(x: 0, y: 0, width: 520, height: 560), isPinned: false)
            ]
        }

        fx.manager.restoreWindows()

        #expect(fx.manager.windows.count == 1)
        #expect(fx.preferences.activeNotePath == nil)
    }

    @Test("Zooming changes the font size of every Note Window and is remembered")
    func zoomAppliesToAllWindows() throws {
        let fx = try makeFixture()
        let first = fx.manager.newNoteWindow()
        let second = fx.manager.newNoteWindow()
        let start = fx.preferences.editorFontSize

        fx.manager.zoomIn()

        let expected = start + PreferencesDefaults.editorFontZoomStep
        #expect(fx.preferences.editorFontSize == expected)
        #expect(first.window.editorView.livePreviewController.baseFontSize == expected)
        #expect(second.window.editorView.livePreviewController.baseFontSize == expected)

        fx.manager.resetZoom()
        #expect(fx.preferences.editorFontSize == PreferencesDefaults.editorFontSize)
    }
}
