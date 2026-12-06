import AppKit
import JotNoteCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let preferences: PreferencesStore
    private let folderManager: NoteFolderManager
    private let activeNoteController: ActiveNoteController
    private let panelController: CapturePanelController
    private let hotkeyManager: GlobalHotkeyManager
    private let launchAtLoginService: LaunchAtLoginService
    private let settingsModel: SettingsModel
    private lazy var settingsWindowController = SettingsWindowController(model: settingsModel)
    private var statusMenuController: StatusMenuController?
    private var statusItem: NSStatusItem?

    override init() {
        let preferences = UserDefaultsPreferencesStore()
        let folderManager = NoteFolderManager(preferences: preferences)
        let activeNoteController = ActiveNoteController(
            preferences: preferences,
            folderManager: folderManager
        )
        let panelController = CapturePanelController(
            preferences: preferences,
            activeNoteController: activeNoteController
        )
        let launchAtLoginService = SystemLaunchAtLoginService()
        let hotkeyManager = GlobalHotkeyManager { [weak panelController] in
            Task { @MainActor in
                panelController?.toggle()
            }
        }
        let settingsModel = SettingsModel(
            preferences: preferences,
            folderManager: folderManager,
            activeNoteController: activeNoteController,
            hotkeyManager: hotkeyManager,
            launchAtLoginService: launchAtLoginService
        )

        self.preferences = preferences
        self.folderManager = folderManager
        self.activeNoteController = activeNoteController
        self.panelController = panelController
        self.launchAtLoginService = launchAtLoginService
        self.hotkeyManager = hotkeyManager
        self.settingsModel = settingsModel
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        try? activeNoteController.restoreActiveNote()
        installMainMenuForTextEditing()
        wirePanelCallbacks()
        setupStatusItem()
        hotkeyManager.register(preferences.globalShortcut)
    }

    func applicationWillTerminate(_ notification: Notification) {
        panelController.flushBeforeTermination()
        hotkeyManager.unregister()
    }

    private func wirePanelCallbacks() {
        panelController.onOpenNoteFolderRequested = { [weak self] in
            self?.openNoteFolder()
        }
        panelController.onOpenSettingsRequested = { [weak self] in
            self?.openSettings()
        }
        settingsModel.onThemeChanged = { [weak self] theme in
            self?.panelController.applyTheme(theme)
        }
        settingsModel.onEditorFontsChanged = { [weak self] fonts in
            self?.panelController.applyEditorFonts(fonts)
        }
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
            onOpenCapturePanel: { [weak self] in
                self?.panelController.toggle()
            },
            onNewNote: { [weak self] in
                self?.panelController.startNewNote()
                self?.panelController.show()
            },
            onOpenNoteFolder: { [weak self] in
                self?.openNoteFolder()
            },
            onOpenSettings: { [weak self] in
                self?.openSettings()
            },
            onQuit: {
                NSApp.terminate(nil)
            }
        )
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

    private func installMainMenuForTextEditing() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Jot Note", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }
}
