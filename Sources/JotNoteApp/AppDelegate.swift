import AppKit
import JotNoteCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let preferences: PreferencesStore
    private let folderManager: NoteFolderManager
    private let noteWindowManager: NoteWindowManager
    private let hotkeyManager: GlobalHotkeyManager
    private let launchAtLoginService: LaunchAtLoginService
    private let settingsModel: SettingsModel
    private lazy var settingsWindowController = SettingsWindowController(model: settingsModel)
    private var statusMenuController: StatusMenuController?
    private var statusItem: NSStatusItem?
    private let updater = AppUpdater()

    override init() {
        let preferences = UserDefaultsPreferencesStore()
        let folderManager = NoteFolderManager(preferences: preferences)
        let noteWindowManager = NoteWindowManager(preferences: preferences, folderManager: folderManager)
        let launchAtLoginService = SystemLaunchAtLoginService()
        let hotkeyManager = GlobalHotkeyManager { [weak noteWindowManager] in
            Task { @MainActor in
                noteWindowManager?.toggleFromGlobalShortcut()
            }
        }
        let settingsModel = SettingsModel(
            preferences: preferences,
            folderManager: folderManager,
            hotkeyManager: hotkeyManager,
            launchAtLoginService: launchAtLoginService
        )

        self.preferences = preferences
        self.folderManager = folderManager
        self.noteWindowManager = noteWindowManager
        self.launchAtLoginService = launchAtLoginService
        self.hotkeyManager = hotkeyManager
        self.settingsModel = settingsModel
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        _ = try? folderManager.ensureNoteFolderExists()
        NSApp.mainMenu = EditorMainMenu.make()
        wireCallbacks()
        setupStatusItem()
        noteWindowManager.restoreWindows()
        hotkeyManager.register(preferences.globalShortcut)
        updater?.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        noteWindowManager.flushForTermination()
        hotkeyManager.unregister()
    }

    private func wireCallbacks() {
        settingsModel.onThemeChanged = { [weak self] theme in
            self?.noteWindowManager.applyTheme(theme)
        }
        settingsModel.onEditorFontsChanged = { [weak self] fonts in
            self?.noteWindowManager.applyEditorFonts(fonts)
        }
        settingsModel.onInactiveWindowOpacityChanged = { [weak self] opacity in
            self?.noteWindowManager.applyInactiveOpacity(opacity)
        }
        settingsModel.onNoteFolderWillChange = { [weak self] in
            self?.noteWindowManager.closeAll()
        }
        noteWindowManager.onOpenNoteFolderRequested = { [weak self] in self?.openNoteFolder() }
        noteWindowManager.onOpenSettingsRequested = { [weak self] in self?.openSettings() }
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "note.text", accessibilityDescription: "Jot Note")
            image?.isTemplate = true
            button.image = image
        }

        let menuController = StatusMenuController(
            settingsModel: settingsModel,
            onShowNotes: { [weak self] in
                self?.noteWindowManager.toggleFromGlobalShortcut()
            },
            onNewNote: { [weak self] in
                self?.noteWindowManager.newNoteWindow()
            },
            onOpenNote: { [weak self] in
                self?.noteWindowManager.presentOpenPanel()
            },
            noteWindowTitles: { [weak self] in
                self?.noteWindowManager.windows.map(\.displayTitle) ?? []
            },
            onShowNoteWindow: { [weak self] index in
                guard let windows = self?.noteWindowManager.windows, windows.indices.contains(index) else { return }
                windows[index].show()
            },
            onOpenNoteFolder: { [weak self] in
                self?.openNoteFolder()
            },
            onOpenSettings: { [weak self] in
                self?.openSettings()
            },
            onCheckForUpdates: updater.map { updater in
                { updater.checkForUpdates() }
            },
            onQuit: {
                NSApp.terminate(nil)
            }
        )
        updater?.onAvailableVersionChanged = { [weak menuController] version in
            menuController?.setAvailableUpdate(version: version)
        }
        menuController.attach(to: item)
        self.statusMenuController = menuController
        self.statusItem = item
    }

    private func openNoteFolder() {
        _ = try? folderManager.openInFinder()
    }

    private func openSettings() {
        settingsWindowController.showSettings()
    }
}
