import AppKit
import Carbon.HIToolbox
import Foundation
import Testing
@testable import JotNoteCore

@Suite("SettingsModel, LaunchAtLoginService & ShortcutSpec")
@MainActor
struct SettingsTests {
    private final class SpyHotkeyRegistrar: HotkeyRegistrar {
        var registerCalls: [ShortcutSpec] = []
        var unregisterCount = 0
        var failingShortcuts: Set<UInt32> = []

        func register(shortcut: ShortcutSpec, handler: @escaping () -> Void) -> Bool {
            registerCalls.append(shortcut)
            return !failingShortcuts.contains(shortcut.keyCode)
        }

        func unregister() {
            unregisterCount += 1
        }
    }

    private func makeTempDirectory() throws -> URL {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("jotnote-settings-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.resolvingSymlinksInPath().standardizedFileURL
    }

    @Test("InMemoryLaunchAtLoginService toggles state and propagates error when configured")
    func launchAtLoginServiceBehavior() throws {
        let service = InMemoryLaunchAtLoginService(isEnabled: false)
        #expect(service.isEnabled == false)

        try service.setEnabled(true)
        #expect(service.isEnabled == true)

        try service.setEnabled(false)
        #expect(service.isEnabled == false)

        struct StubError: Error {}
        service.nextError = StubError()
        #expect(throws: StubError.self) {
            try service.setEnabled(true)
        }
        #expect(service.isEnabled == false)
    }

    @Test("SettingsModel chooseNoteFolder switches the Note Folder, announces it first, and leaves old Notes untouched")
    func settingsChooseNoteFolder() throws {
        let tempRoot = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let oldFolder = tempRoot.appendingPathComponent("OldVault", isDirectory: true)
        let newFolder = tempRoot.appendingPathComponent("NewVault", isDirectory: true)

        let preferences = InMemoryPreferencesStore(noteFolderPath: oldFolder.path)
        let folderManager = NoteFolderManager(preferences: preferences, defaultFolderURL: oldFolder)
        let scheduler = ManualDebounceScheduler()
        let activeNote = NoteController(
            preferences: preferences,
            folderManager: folderManager,
            autosaveScheduler: scheduler
        )
        try activeNote.restore()
        activeNote.editorTextDidChange("Existing note in old folder")
        scheduler.firePending()
        let oldNoteURL = try #require(activeNote.noteURL)

        let hotkeyManager = GlobalHotkeyManager(registrar: SpyHotkeyRegistrar()) {}
        let launchService = InMemoryLaunchAtLoginService()
        let model = SettingsModel(
            preferences: preferences,
            folderManager: folderManager,
            hotkeyManager: hotkeyManager,
            launchAtLoginService: launchService,
            folderPicker: { newFolder }
        )
        var folderPathsBeforeChange: [String?] = []
        model.onNoteFolderWillChange = { folderPathsBeforeChange.append(preferences.noteFolderPath) }

        #expect(model.noteFolderPath == oldFolder.standardizedFileURL.path)

        model.chooseNoteFolder()

        #expect(folderPathsBeforeChange == [oldFolder.path])
        #expect(model.noteFolderPath == newFolder.standardizedFileURL.path)
        #expect(preferences.noteFolderPath == newFolder.standardizedFileURL.path)
        #expect(FileManager.default.fileExists(atPath: newFolder.path))
        #expect(try String(contentsOf: oldNoteURL, encoding: .utf8) == "Existing note in old folder")

        // Choosing the current folder again changes nothing and does not announce a change.
        model.chooseNoteFolder()
        #expect(folderPathsBeforeChange.count == 1)
        #expect(model.errorMessage == nil)
    }

    @Test("SettingsModel updates global shortcut immediately, persists it, and rolls back if registration fails")
    func settingsUpdatesGlobalShortcut() {
        let suiteName = "com.jotnote.settingstests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let preferences = UserDefaultsPreferencesStore(defaults: defaults)
        let folderManager = NoteFolderManager(preferences: preferences)
        let registrar = SpyHotkeyRegistrar()
        let hotkeyManager = GlobalHotkeyManager(registrar: registrar) {}
        _ = hotkeyManager.register(preferences.globalShortcut)

        let model = SettingsModel(
            preferences: preferences,
            folderManager: folderManager,
            hotkeyManager: hotkeyManager,
            launchAtLoginService: InMemoryLaunchAtLoginService(),
            folderPicker: { nil }
        )

        var notifiedShortcuts: [ShortcutSpec] = []
        model.onGlobalShortcutChanged = { notifiedShortcuts.append($0) }

        let newShortcut = ShortcutSpec(keyCode: UInt32(kVK_ANSI_K), modifiers: UInt32(cmdKey | shiftKey))
        model.updateGlobalShortcut(newShortcut)

        #expect(model.globalShortcut == newShortcut)
        #expect(preferences.globalShortcut == newShortcut)
        #expect(hotkeyManager.currentShortcut == newShortcut)
        #expect(hotkeyManager.isRegistered)
        #expect(notifiedShortcuts == [newShortcut])
        #expect(model.errorMessage == nil)

        // Simulate OS hotkey conflict for Cmd+M
        let conflictingShortcut = ShortcutSpec(keyCode: UInt32(kVK_ANSI_M), modifiers: UInt32(cmdKey))
        registrar.failingShortcuts.insert(UInt32(kVK_ANSI_M))
        model.updateGlobalShortcut(conflictingShortcut)

        #expect(model.globalShortcut == newShortcut)
        #expect(preferences.globalShortcut == newShortcut)
        #expect(hotkeyManager.currentShortcut == newShortcut)
        #expect(hotkeyManager.isRegistered)
        #expect(model.errorMessage != nil)
    }

    @Test("SettingsModel Launch at Login syncs with LaunchAtLoginService")
    func settingsLaunchAtLoginToggle() {
        let preferences = InMemoryPreferencesStore()
        let folderManager = NoteFolderManager(preferences: preferences)
        let hotkeyManager = GlobalHotkeyManager(registrar: SpyHotkeyRegistrar()) {}
        let launchService = InMemoryLaunchAtLoginService(isEnabled: false)

        let model = SettingsModel(
            preferences: preferences,
            folderManager: folderManager,
            hotkeyManager: hotkeyManager,
            launchAtLoginService: launchService,
            folderPicker: { nil }
        )

        var observedStates: [Bool] = []
        model.onLaunchAtLoginChanged = { observedStates.append($0) }

        model.setLaunchAtLogin(true)
        #expect(model.isLaunchAtLoginEnabled == true)
        #expect(launchService.isEnabled == true)
        #expect(observedStates == [true])

        model.toggleLaunchAtLogin()
        #expect(model.isLaunchAtLoginEnabled == false)
        #expect(launchService.isEnabled == false)
        #expect(observedStates == [true, false])
    }

    @Test("ShortcutSpec menuKeyEquivalent formats special keys and primary modifier guard works")
    func shortcutMenuKeyEquivalentsAndValidation() {
        let cmdSpace = ShortcutSpec(keyCode: UInt32(kVK_Space), modifiers: UInt32(cmdKey))
        #expect(cmdSpace.menuKeyEquivalent == " ")
        #expect(cmdSpace.hasPrimaryModifier)

        let plainA = ShortcutSpec(keyCode: UInt32(kVK_ANSI_A), modifiers: UInt32(shiftKey))
        #expect(plainA.hasPrimaryModifier == false)
    }

    @Test("SettingsWindowController creates non-resizable Settings window and shows/closes cleanly")
    func settingsWindowControllerLifecycle() {
        let preferences = InMemoryPreferencesStore()
        let folderManager = NoteFolderManager(preferences: preferences)
        let hotkeyManager = GlobalHotkeyManager(registrar: SpyHotkeyRegistrar()) {}
        let launchService = InMemoryLaunchAtLoginService(isEnabled: false)
        let model = SettingsModel(
            preferences: preferences,
            folderManager: folderManager,
            hotkeyManager: hotkeyManager,
            launchAtLoginService: launchService,
            folderPicker: { nil }
        )

        var activatedCount = 0
        let windowController = SettingsWindowController(
            model: model,
            activateApp: { activatedCount += 1 }
        )

        let window = windowController.window
        #expect(window != nil)
        #expect(window?.title == "Settings")
        #expect(window?.styleMask.contains(.closable) == true)
        #expect(window?.styleMask.contains(.resizable) == false)

        windowController.showSettings()
        #expect(activatedCount == 1)
        windowController.close()
    }

    @Test("StatusMenuController builds complete menu bar menu and syncs shortcut and Launch at Login state")
    func statusMenuControllerSync() throws {
        let preferences = InMemoryPreferencesStore()
        let folderManager = NoteFolderManager(preferences: preferences)
        let hotkeyManager = GlobalHotkeyManager(registrar: SpyHotkeyRegistrar()) {}
        _ = hotkeyManager.register(.defaultCaptureShortcut)
        let launchService = InMemoryLaunchAtLoginService(isEnabled: false)

        let model = SettingsModel(
            preferences: preferences,
            folderManager: folderManager,
            hotkeyManager: hotkeyManager,
            launchAtLoginService: launchService,
            folderPicker: { nil }
        )

        var actionLog: [String] = []
        let menuController = StatusMenuController(
            settingsModel: model,
            onShowNotes: { actionLog.append("showNotes") },
            onNewNote: { actionLog.append("newNote") },
            onOpenNoteFolder: { actionLog.append("openFolder") },
            onOpenSettings: { actionLog.append("settings") },
            onQuit: { actionLog.append("quit") }
        )

        let titles = menuController.menu.items.filter { !$0.isSeparatorItem }.map(\.title)
        #expect(titles == [
            "Show Notes",
            "New Note",
            "Open Note…",
            "Open Note Folder",
            "Settings...",
            "Launch at Login",
            "Quit"
        ])

        let openItem = try #require(menuController.showNotesMenuItem)
        #expect(openItem.keyEquivalent == "j")
        #expect(openItem.keyEquivalentModifierMask == [.command])

        let newNoteItem = try #require(menuController.menu.item(withTitle: "New Note"))
        #expect(newNoteItem.keyEquivalent == "n")
        #expect(newNoteItem.keyEquivalentModifierMask == [.command])

        let openFolderItem = try #require(menuController.menu.item(withTitle: "Open Note Folder"))
        #expect(openFolderItem.keyEquivalent == "o")
        #expect(openFolderItem.keyEquivalentModifierMask == [.command, .shift])

        let settingsItem = try #require(menuController.menu.item(withTitle: "Settings..."))
        #expect(settingsItem.keyEquivalent == ",")
        #expect(settingsItem.keyEquivalentModifierMask == [.command])

        let launchItem = try #require(menuController.launchAtLoginMenuItem)
        #expect(launchItem.state == .off)

        let quitItem = try #require(menuController.menu.item(withTitle: "Quit"))
        #expect(quitItem.keyEquivalent == "q")
        #expect(quitItem.keyEquivalentModifierMask == [.command])

        // Triggering Launch at Login from menu toggles service and checkmark
        _ = launchItem.target?.perform(launchItem.action, with: launchItem)
        #expect(launchService.isEnabled == true)
        #expect(model.isLaunchAtLoginEnabled == true)
        #expect(launchItem.state == .on)

        // Changing global shortcut updates the Show Notes menu item
        let newShortcut = ShortcutSpec(keyCode: UInt32(kVK_ANSI_K), modifiers: UInt32(cmdKey | optionKey))
        model.updateGlobalShortcut(newShortcut)
        #expect(openItem.keyEquivalent == "k")
        #expect(openItem.keyEquivalentModifierMask == [.command, .option])

        // Triggering menu actions routes to callbacks
        _ = openItem.target?.perform(openItem.action, with: openItem)
        _ = newNoteItem.target?.perform(newNoteItem.action, with: newNoteItem)
        _ = openFolderItem.target?.perform(openFolderItem.action, with: openFolderItem)
        _ = settingsItem.target?.perform(settingsItem.action, with: settingsItem)
        _ = quitItem.target?.perform(quitItem.action, with: quitItem)
        #expect(actionLog == ["showNotes", "newNote", "openFolder", "settings", "quit"])
    }

    @Test("Check for Updates appears only with an update feed, names a waiting update, and resets once handled")
    func statusMenuCheckForUpdates() throws {
        let preferences = InMemoryPreferencesStore()
        let folderManager = NoteFolderManager(preferences: preferences)
        let model = SettingsModel(
            preferences: preferences,
            folderManager: folderManager,
            hotkeyManager: GlobalHotkeyManager(registrar: SpyHotkeyRegistrar()) {},
            launchAtLoginService: InMemoryLaunchAtLoginService(isEnabled: false),
            folderPicker: { nil }
        )
        func makeMenu(onCheckForUpdates: (() -> Void)?) -> StatusMenuController {
            StatusMenuController(
                settingsModel: model,
                onShowNotes: {},
                onNewNote: {},
                onOpenNoteFolder: {},
                onOpenSettings: {},
                onCheckForUpdates: onCheckForUpdates,
                onQuit: {}
            )
        }

        #expect(makeMenu(onCheckForUpdates: nil).checkForUpdatesMenuItem == nil)

        var checks = 0
        let menuController = makeMenu { checks += 1 }
        let item = try #require(menuController.menu.item(withTitle: "Check for Updates..."))

        menuController.setAvailableUpdate(version: "1.2.0")
        #expect(item.title == "Update to 1.2.0...")
        _ = item.target?.perform(item.action, with: item)
        #expect(checks == 1)

        menuController.setAvailableUpdate(version: nil)
        #expect(item.title == "Check for Updates...")
    }

    private final class SpyFileWatcher: NoteFileWatching {
        var watchedURLs: [URL] = []
        var stopWatchingCount = 0
        var isWatching = false

        func startWatching(url: URL, onEvent: @escaping @MainActor () -> Void) {
            watchedURLs.append(url)
            isWatching = true
        }

        func stopWatching() {
            stopWatchingCount += 1
            isWatching = false
        }
    }

    @Test("Switching Note Folder closes the Note Window first, applying its pending rename in the old folder, and routes AssetManager/ImageLivePreviewExtension to the new folder")
    func switchNoteFolderCrossTicketIntegration() throws {
        let tempRoot = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let folderA = tempRoot.appendingPathComponent("FolderA", isDirectory: true)
        let folderB = tempRoot.appendingPathComponent("FolderB", isDirectory: true)
        let preferences = InMemoryPreferencesStore(noteFolderPath: folderA.path)
        let folderManager = NoteFolderManager(preferences: preferences, defaultFolderURL: folderA)
        let autosaveScheduler = ManualDebounceScheduler()
        let renameScheduler = ManualDebounceScheduler()
        let fileWatcher = SpyFileWatcher()

        let activeNote = NoteController(
            preferences: preferences,
            folderManager: folderManager,
            autosaveScheduler: autosaveScheduler,
            renameScheduler: renameScheduler,
            fileWatcher: fileWatcher
        )
        try activeNote.restore()

        let oldWindow = makeNoteWindowController(preferences: preferences, noteController: activeNote)
        defer { oldWindow.tearDownForTest() }

        // Save initial note in folderA, then create a pending rename
        activeNote.editorTextDidChange("# Old Title")
        autosaveScheduler.firePending()
        #expect(fileWatcher.isWatching == true)

        activeNote.editorTextDidChange("# Renamed Title")
        #expect(renameScheduler.hasPendingAction == true)

        let model = SettingsModel(
            preferences: preferences,
            folderManager: folderManager,
            hotkeyManager: GlobalHotkeyManager(registrar: SpyHotkeyRegistrar(), onTrigger: {}),
            launchAtLoginService: InMemoryLaunchAtLoginService(),
            folderPicker: { folderB }
        )
        // As the app does through NoteWindowManager.closeAll().
        model.onNoteFolderWillChange = { oldWindow.close() }

        model.chooseNoteFolder()

        #expect(model.errorMessage == nil)
        #expect(renameScheduler.hasPendingAction == false)
        #expect(FileManager.default.fileExists(atPath: folderA.appendingPathComponent("Renamed Title.md").path))
        #expect(oldWindow.window.isVisible == false)

        // A Note Window opened afterwards resolves AssetManager and ImageLivePreviewExtension from folderB
        let windowController = makeNoteWindowController(
            preferences: preferences,
            noteController: NoteController(preferences: preferences, folderManager: folderManager)
        )
        defer { windowController.tearDownForTest() }
        let assetManager = try #require(windowController.editorView.assetManager)
        #expect(assetManager.noteFolderURL.standardizedFileURL == folderB.standardizedFileURL)

        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 20,
            pixelsHigh: 12,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        let image = NSImage(size: NSSize(width: 20, height: 12))
        image.addRepresentation(rep)

        let markdownRef = try assetManager.saveImage(image, preferredBaseName: "switched")
        let expectedAsset = folderB.appendingPathComponent("assets/switched.png")
        #expect(FileManager.default.fileExists(atPath: expectedAsset.path))
        #expect(FileManager.default.fileExists(atPath: folderA.appendingPathComponent("assets/switched.png").path) == false)

        windowController.editorView.string = "\(markdownRef)\n\ncaret line"
        let endLocation = (windowController.editorView.string as NSString).length
        windowController.editorView.setSelectedRange(NSRange(location: endLocation, length: 0))

        let storage = try #require(windowController.editorView.textStorage)
        let imageMeta = storage.attribute(.jotImage, at: 0, effectiveRange: nil) as? JotImageMetadata
        #expect(imageMeta?.image != nil)
    }
}
