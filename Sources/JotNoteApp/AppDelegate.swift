import AppKit
import JotNoteCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let preferences: PreferencesStore
    private let activeNoteController: ActiveNoteController
    private let panelController: CapturePanelController
    private var hotkeyManager: GlobalHotkeyManager?
    private var statusItem: NSStatusItem?
    private var toggleMenuItem: NSMenuItem?

    override init() {
        let preferences = UserDefaultsPreferencesStore()
        let folderManager = NoteFolderManager(preferences: preferences)
        let activeNoteController = ActiveNoteController(
            preferences: preferences,
            folderManager: folderManager
        )
        self.preferences = preferences
        self.activeNoteController = activeNoteController
        self.panelController = CapturePanelController(
            preferences: preferences,
            activeNoteController: activeNoteController
        )
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        try? activeNoteController.restoreActiveNote()
        installMainMenuForTextEditing()
        setupStatusItem()
        registerGlobalShortcut()
    }

    func applicationWillTerminate(_ notification: Notification) {
        activeNoteController.handleApplicationWillTerminate()
        panelController.onPanelWillHide?()
        hotkeyManager?.unregister()
    }

    @objc private func toggleCapturePanel() {
        panelController.toggle()
    }

    @objc private func startNewNote() {
        activeNoteController.startNewNote()
        panelController.show()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "note.text", accessibilityDescription: "Jot Note")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "Jot Note (\(preferences.globalShortcut.displayString))"
        }

        let menu = NSMenu()
        let shortcut = preferences.globalShortcut
        let openItem = NSMenuItem(
            title: "Open Capture Panel",
            action: #selector(toggleCapturePanel),
            keyEquivalent: shortcut.menuKeyEquivalent
        )
        openItem.keyEquivalentModifierMask = shortcut.cocoaModifierFlags
        openItem.target = self
        menu.addItem(openItem)
        self.toggleMenuItem = openItem

        let newNoteItem = NSMenuItem(
            title: "New Note",
            action: #selector(startNewNote),
            keyEquivalent: "n"
        )
        newNoteItem.keyEquivalentModifierMask = [.command]
        newNoteItem.target = self
        menu.addItem(newNoteItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: "Quit",
            action: #selector(quitApp),
            keyEquivalent: "q"
        )
        quitItem.keyEquivalentModifierMask = [.command]
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        self.statusItem = item
    }

    private func registerGlobalShortcut() {
        let manager = GlobalHotkeyManager { [weak self] in
            Task { @MainActor [weak self] in
                self?.panelController.toggle()
            }
        }
        manager.register(preferences.globalShortcut)
        self.hotkeyManager = manager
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
