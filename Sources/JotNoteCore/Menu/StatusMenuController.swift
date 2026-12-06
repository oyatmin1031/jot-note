import AppKit
import Combine

/// Builds and synchronizes the menu bar `NSMenu` for Jot Note's `NSStatusItem`.
@MainActor
public final class StatusMenuController: NSObject, NSMenuDelegate {
    public let menu: NSMenu
    public private(set) var openCapturePanelMenuItem: NSMenuItem?
    public private(set) var launchAtLoginMenuItem: NSMenuItem?

    private weak var statusItem: NSStatusItem?
    private let settingsModel: SettingsModel
    private let onOpenCapturePanel: () -> Void
    private let onNewNote: () -> Void
    private let onOpenNoteFolder: () -> Void
    private let onOpenSettings: () -> Void
    private let onQuit: () -> Void
    private var cancellables: Set<AnyCancellable> = []

    public init(
        settingsModel: SettingsModel,
        onOpenCapturePanel: @escaping () -> Void,
        onNewNote: @escaping () -> Void,
        onOpenNoteFolder: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.settingsModel = settingsModel
        self.onOpenCapturePanel = onOpenCapturePanel
        self.onNewNote = onNewNote
        self.onOpenNoteFolder = onOpenNoteFolder
        self.onOpenSettings = onOpenSettings
        self.onQuit = onQuit
        self.menu = NSMenu()
        super.init()

        menu.delegate = self
        buildMenu()
        observeSettingsModel()
        refreshMenuState()
    }

    /// Attaches this menu to an `NSStatusItem` and keeps its tooltip synchronized with the active global shortcut.
    public func attach(to statusItem: NSStatusItem) {
        self.statusItem = statusItem
        statusItem.menu = menu
        refreshMenuState()
    }

    /// Synchronizes dynamic shortcut and Launch at Login checkmark state.
    public func refreshMenuState() {
        applyShortcut(settingsModel.globalShortcut)
        applyLaunchAtLogin(settingsModel.isLaunchAtLoginEnabled)
    }

    public func menuWillOpen(_ menu: NSMenu) {
        settingsModel.refresh()
        refreshMenuState()
    }

    private func applyShortcut(_ shortcut: ShortcutSpec) {
        openCapturePanelMenuItem?.keyEquivalent = shortcut.menuKeyEquivalent
        openCapturePanelMenuItem?.keyEquivalentModifierMask = shortcut.cocoaModifierFlags
        statusItem?.button?.toolTip = "Jot Note (\(shortcut.displayString))"
    }

    private func applyLaunchAtLogin(_ isEnabled: Bool) {
        launchAtLoginMenuItem?.state = isEnabled ? .on : .off
    }

    private func observeSettingsModel() {
        settingsModel.$globalShortcut
            .sink { [weak self] shortcut in
                self?.applyShortcut(shortcut)
            }
            .store(in: &cancellables)

        settingsModel.$isLaunchAtLoginEnabled
            .sink { [weak self] isEnabled in
                self?.applyLaunchAtLogin(isEnabled)
            }
            .store(in: &cancellables)
    }

    private func buildMenu() {
        let shortcut = settingsModel.globalShortcut
        let openItem = makeMenuItem(
            title: "Open Capture Panel",
            action: #selector(handleOpenCapturePanel),
            keyEquivalent: shortcut.menuKeyEquivalent,
            modifiers: shortcut.cocoaModifierFlags
        )
        menu.addItem(openItem)
        openCapturePanelMenuItem = openItem

        menu.addItem(makeMenuItem(
            title: "New Note",
            action: #selector(handleNewNote),
            keyEquivalent: "n",
            modifiers: [.command]
        ))

        menu.addItem(makeMenuItem(
            title: "Open Note Folder",
            action: #selector(handleOpenNoteFolder),
            keyEquivalent: "o",
            modifiers: [.command, .shift]
        ))

        menu.addItem(.separator())

        menu.addItem(makeMenuItem(
            title: "Settings...",
            action: #selector(handleOpenSettings),
            keyEquivalent: ",",
            modifiers: [.command]
        ))

        let launchItem = makeMenuItem(
            title: "Launch at Login",
            action: #selector(handleToggleLaunchAtLogin),
            keyEquivalent: "",
            modifiers: []
        )
        menu.addItem(launchItem)
        launchAtLoginMenuItem = launchItem

        menu.addItem(.separator())

        menu.addItem(makeMenuItem(
            title: "Quit",
            action: #selector(handleQuit),
            keyEquivalent: "q",
            modifiers: [.command]
        ))
    }

    private func makeMenuItem(
        title: String,
        action: Selector,
        keyEquivalent: String,
        modifiers: NSEvent.ModifierFlags
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        item.keyEquivalentModifierMask = modifiers
        item.target = self
        return item
    }

    @objc private func handleOpenCapturePanel() {
        onOpenCapturePanel()
    }

    @objc private func handleNewNote() {
        onNewNote()
    }

    @objc private func handleOpenNoteFolder() {
        onOpenNoteFolder()
    }

    @objc private func handleOpenSettings() {
        onOpenSettings()
    }

    @objc private func handleToggleLaunchAtLogin() {
        settingsModel.toggleLaunchAtLogin()
        refreshMenuState()
    }

    @objc private func handleQuit() {
        onQuit()
    }
}
