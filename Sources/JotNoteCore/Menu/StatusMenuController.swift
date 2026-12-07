import AppKit
import Combine

/// Builds and synchronizes the menu bar `NSMenu` for Jot Note's `NSStatusItem`.
@MainActor
public final class StatusMenuController: NSObject, NSMenuDelegate {
    public let menu: NSMenu
    public private(set) var openCapturePanelMenuItem: NSMenuItem?
    public private(set) var launchAtLoginMenuItem: NSMenuItem?
    /// `nil` when the app was packaged without an update feed.
    public private(set) var checkForUpdatesMenuItem: NSMenuItem?

    private weak var statusItem: NSStatusItem?
    private let settingsModel: SettingsModel
    private let onOpenCapturePanel: () -> Void
    private let onNewNote: () -> Void
    private let onNewNoteWindow: () -> Void
    private let onOpenNote: () -> Void
    private let noteWindowTitles: () -> [String]
    private let onShowNoteWindow: (Int) -> Void
    private var noteWindowItems: [NSMenuItem] = []
    private var noteWindowsAnchor: NSMenuItem?
    private let onOpenNoteFolder: () -> Void
    private let onOpenSettings: () -> Void
    private let onCheckForUpdates: (() -> Void)?
    private let onQuit: () -> Void
    private var cancellables: Set<AnyCancellable> = []

    public init(
        settingsModel: SettingsModel,
        onOpenCapturePanel: @escaping () -> Void,
        onNewNote: @escaping () -> Void,
        onNewNoteWindow: @escaping () -> Void = {},
        onOpenNote: @escaping () -> Void = {},
        noteWindowTitles: @escaping () -> [String] = { [] },
        onShowNoteWindow: @escaping (Int) -> Void = { _ in },
        onOpenNoteFolder: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void,
        onCheckForUpdates: (() -> Void)? = nil,
        onQuit: @escaping () -> Void
    ) {
        self.settingsModel = settingsModel
        self.onOpenCapturePanel = onOpenCapturePanel
        self.onNewNote = onNewNote
        self.onNewNoteWindow = onNewNoteWindow
        self.onOpenNote = onOpenNote
        self.noteWindowTitles = noteWindowTitles
        self.onShowNoteWindow = onShowNoteWindow
        self.onOpenNoteFolder = onOpenNoteFolder
        self.onOpenSettings = onOpenSettings
        self.onCheckForUpdates = onCheckForUpdates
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

    /// Shows a dot beside the menu bar icon and names the version in the menu while an update is waiting.
    public func setAvailableUpdate(version: String?) {
        guard let checkForUpdatesMenuItem else { return }
        checkForUpdatesMenuItem.title = version.map { "Update to \($0)..." } ?? Self.checkForUpdatesTitle
        statusItem?.length = version == nil ? NSStatusItem.squareLength : NSStatusItem.variableLength
        statusItem?.button?.imagePosition = version == nil ? .imageOnly : .imageLeading
        statusItem?.button?.title = version == nil ? "" : "•"
    }

    private static let checkForUpdatesTitle = "Check for Updates..."

    public func menuWillOpen(_ menu: NSMenu) {
        settingsModel.refresh()
        refreshMenuState()
        rebuildNoteWindowItems()
    }

    /// Lists open Note Windows by Note Title (Jot Note has no Dock icon or Window menu to find them otherwise).
    public func rebuildNoteWindowItems() {
        noteWindowItems.forEach { menu.removeItem($0) }
        noteWindowItems.removeAll()
        guard let anchor = noteWindowsAnchor else { return }
        let titles = noteWindowTitles()
        guard !titles.isEmpty else { return }

        var insertIndex = menu.index(of: anchor) + 1
        let header = NSMenuItem(title: "Note Windows", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.insertItem(header, at: insertIndex)
        noteWindowItems.append(header)
        insertIndex += 1
        for (index, title) in titles.enumerated() {
            let item = NSMenuItem(title: title.isEmpty ? "Untitled" : title, action: #selector(handleShowNoteWindow(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            item.indentationLevel = 1
            menu.insertItem(item, at: insertIndex)
            noteWindowItems.append(item)
            insertIndex += 1
        }
        let separator = NSMenuItem.separator()
        menu.insertItem(separator, at: insertIndex)
        noteWindowItems.append(separator)
    }

    /// Titles currently listed for open Note Windows (for tests).
    public var listedNoteWindowTitles: [String] {
        noteWindowItems.filter { $0.action == #selector(handleShowNoteWindow(_:)) }.map(\.title)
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
            title: "New Note Window",
            action: #selector(handleNewNoteWindow),
            keyEquivalent: "n",
            modifiers: [.command, .shift]
        ))

        menu.addItem(makeMenuItem(
            title: "Open Note…",
            action: #selector(handleOpenNote),
            keyEquivalent: "o",
            modifiers: [.command]
        ))

        menu.addItem(makeMenuItem(
            title: "Open Note Folder",
            action: #selector(handleOpenNoteFolder),
            keyEquivalent: "o",
            modifiers: [.command, .shift]
        ))

        let anchor = NSMenuItem.separator()
        menu.addItem(anchor)
        noteWindowsAnchor = anchor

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

        if onCheckForUpdates != nil {
            let updatesItem = makeMenuItem(
                title: Self.checkForUpdatesTitle,
                action: #selector(handleCheckForUpdates),
                keyEquivalent: "",
                modifiers: []
            )
            menu.addItem(updatesItem)
            checkForUpdatesMenuItem = updatesItem
        }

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

    @objc private func handleNewNoteWindow() {
        onNewNoteWindow()
    }

    @objc private func handleOpenNote() {
        onOpenNote()
    }

    @objc private func handleShowNoteWindow(_ sender: NSMenuItem) {
        onShowNoteWindow(sender.tag)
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

    @objc private func handleCheckForUpdates() {
        onCheckForUpdates?()
    }

    @objc private func handleQuit() {
        onQuit()
    }
}
