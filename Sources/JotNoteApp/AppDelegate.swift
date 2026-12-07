import AppKit
import JotNoteCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let preferences: PreferencesStore
    private let folderManager: NoteFolderManager
    private let activeNoteController: NoteController
    private let panelController: CapturePanelController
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
        let activeNoteController = NoteController(
            preferences: preferences,
            folderManager: folderManager
        )
        let panelController = CapturePanelController(
            preferences: preferences,
            activeNoteController: activeNoteController
        )
        let noteWindowManager = NoteWindowManager(preferences: preferences, folderManager: folderManager)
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
        self.noteWindowManager = noteWindowManager
        self.launchAtLoginService = launchAtLoginService
        self.hotkeyManager = hotkeyManager
        self.settingsModel = settingsModel
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        try? activeNoteController.restore()
        installMainMenuForTextEditing()
        wirePanelCallbacks()
        wireNoteWindowCallbacks()
        setupStatusItem()
        noteWindowManager.restoreWindows()
        hotkeyManager.register(preferences.globalShortcut)
        updater?.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        noteWindowManager.flushForTermination()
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
            self?.noteWindowManager.applyTheme(theme)
        }
        settingsModel.onEditorFontsChanged = { [weak self] fonts in
            self?.panelController.applyEditorFonts(fonts)
            self?.noteWindowManager.applyEditorFonts(fonts)
        }
        settingsModel.onInactiveWindowOpacityChanged = { [weak self] opacity in
            self?.panelController.applyInactiveOpacity(opacity)
            self?.noteWindowManager.applyInactiveOpacity(opacity)
        }
        settingsModel.onNoteFolderWillChange = { [weak self] in
            self?.noteWindowManager.closeAll()
        }
        panelController.onEditorFontSizeChanged = { [weak self] size in
            self?.noteWindowManager.applyEditorFontSize(size)
        }
        panelController.onNewNoteWindowRequested = { [weak self] in
            self?.noteWindowManager.newNoteWindow()
        }
        panelController.onOpenNoteRequested = { [weak self] in
            self?.noteWindowManager.presentOpenPanel()
        }
        panelController.onDetachRequested = { [weak self] in
            guard let self else { return }
            self.panelController.editorView.commitMarkedTextIfNeeded()
            self.noteWindowManager.detach(activeNoteController: self.activeNoteController)
        }
    }

    private func wireNoteWindowCallbacks() {
        noteWindowManager.activeNoteURLProvider = { [weak self] in
            self?.activeNoteController.noteURL
        }
        noteWindowManager.onFocusCapturePanel = { [weak self] in
            self?.panelController.show()
        }
        noteWindowManager.onZoomIn = { [weak self] in self?.panelController.zoomIn() }
        noteWindowManager.onZoomOut = { [weak self] in self?.panelController.zoomOut() }
        noteWindowManager.onResetZoom = { [weak self] in self?.panelController.resetZoom() }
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
            onOpenCapturePanel: { [weak self] in
                self?.panelController.toggle()
            },
            onNewNote: { [weak self] in
                self?.panelController.startNewNote()
                self?.panelController.show()
            },
            onNewNoteWindow: { [weak self] in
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
