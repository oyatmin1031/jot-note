import AppKit
import Combine
import Foundation

/// Coordinates Jot Note's 3-item Settings state across Preferences, Note Folder, Global Hotkey, and Launch at Login.
@MainActor
public final class SettingsModel: ObservableObject {
    @Published public private(set) var noteFolderPath: String
    @Published public private(set) var globalShortcut: ShortcutSpec
    @Published public private(set) var isLaunchAtLoginEnabled: Bool
    @Published public private(set) var theme: AppTheme
    @Published public private(set) var editorFonts: EditorFontSelection
    @Published public private(set) var inactiveWindowOpacity: CGFloat
    @Published public private(set) var errorMessage: String?

    public var onGlobalShortcutChanged: ((ShortcutSpec) -> Void)?
    public var onLaunchAtLoginChanged: ((Bool) -> Void)?
    public var onThemeChanged: ((AppTheme) -> Void)?
    public var onEditorFontsChanged: ((EditorFontSelection) -> Void)?
    public var onInactiveWindowOpacityChanged: ((CGFloat) -> Void)?
    /// Called before switching to a different Note Folder (Note Windows flush and close here).
    public var onNoteFolderWillChange: (() -> Void)?

    private let preferences: PreferencesStore
    private let folderManager: NoteFolderManager
    private let hotkeyManager: GlobalHotkeyManager
    private let launchAtLoginService: LaunchAtLoginService
    private let folderPicker: (URL) -> URL?

    public init(
        preferences: PreferencesStore,
        folderManager: NoteFolderManager,
        hotkeyManager: GlobalHotkeyManager,
        launchAtLoginService: LaunchAtLoginService,
        folderPicker: (() -> URL?)? = nil
    ) {
        self.preferences = preferences
        self.folderManager = folderManager
        self.hotkeyManager = hotkeyManager
        self.launchAtLoginService = launchAtLoginService
        if let folderPicker {
            self.folderPicker = { _ in folderPicker() }
        } else {
            self.folderPicker = Self.defaultFolderPicker
        }
        self.noteFolderPath = folderManager.noteFolderURL.path
        self.globalShortcut = preferences.globalShortcut
        self.isLaunchAtLoginEnabled = launchAtLoginService.isEnabled
        self.theme = preferences.theme
        self.editorFonts = preferences.editorFonts
        self.inactiveWindowOpacity = preferences.inactiveWindowOpacity
    }

    /// Synchronizes published values with the underlying stores.
    public func refresh() {
        noteFolderPath = folderManager.noteFolderURL.path
        globalShortcut = preferences.globalShortcut
        isLaunchAtLoginEnabled = launchAtLoginService.isEnabled
        theme = preferences.theme
        editorFonts = preferences.editorFonts
        inactiveWindowOpacity = preferences.inactiveWindowOpacity
        errorMessage = nil
    }

    /// Prompts for a new Note Folder directory and switches to it.
    public func chooseNoteFolder() {
        guard let selectedURL = folderPicker(folderManager.noteFolderURL) else {
            return
        }
        switchNoteFolder(to: selectedURL)
    }

    /// Switches to `folderURL` (creating it if needed), leaving existing Notes untouched in the old folder.
    /// Note Windows are closed first; if the folder cannot be created, the old one stays.
    public func switchNoteFolder(to folderURL: URL) {
        let target = folderURL.standardizedFileURL
        let current = folderManager.noteFolderURL.standardizedFileURL.resolvingSymlinksInPath()
        let isChange = target.resolvingSymlinksInPath() != current
        if isChange {
            onNoteFolderWillChange?()
        }
        let previousPath = preferences.noteFolderPath
        do {
            if isChange {
                preferences.noteFolderPath = target.path
            }
            try folderManager.ensureNoteFolderExists()
            noteFolderPath = folderManager.noteFolderURL.path
            errorMessage = nil
        } catch {
            preferences.noteFolderPath = previousPath
            errorMessage = "Could not switch Note Folder: \(error.localizedDescription)"
        }
    }

    /// Temporarily unregisters the active global shortcut while the recorder is listening for a new shortcut.
    public func pauseGlobalHotkeyForRecording() {
        hotkeyManager.unregister()
    }

    /// Re-registers the persisted global shortcut if shortcut recording was cancelled.
    public func resumeGlobalHotkeyAfterRecording() {
        guard !hotkeyManager.isRegistered else { return }
        _ = hotkeyManager.register(globalShortcut)
    }

    /// Updates and immediately re-registers the global shortcut.
    public func updateGlobalShortcut(_ newShortcut: ShortcutSpec) {
        guard newShortcut.hasPrimaryModifier else {
            resumeGlobalHotkeyAfterRecording()
            errorMessage = "Shortcut must include ⌘, ⌃, or ⌥."
            return
        }

        if hotkeyManager.register(newShortcut) {
            preferences.globalShortcut = newShortcut
            globalShortcut = newShortcut
            errorMessage = nil
            onGlobalShortcutChanged?(newShortcut)
        } else {
            _ = hotkeyManager.register(globalShortcut)
            errorMessage = "Could not register \(newShortcut.displayString). It may already be in use."
        }
    }

    /// Enables or disables Launch at Login via `LaunchAtLoginService`.
    public func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try launchAtLoginService.setEnabled(enabled)
            isLaunchAtLoginEnabled = launchAtLoginService.isEnabled
            errorMessage = nil
            onLaunchAtLoginChanged?(isLaunchAtLoginEnabled)
        } catch {
            isLaunchAtLoginEnabled = launchAtLoginService.isEnabled
            errorMessage = "Could not update Launch at Login: \(error.localizedDescription)"
        }
    }

    /// Toggles Launch at Login state.
    public func toggleLaunchAtLogin() {
        setLaunchAtLogin(!isLaunchAtLoginEnabled)
    }

    /// Updates and persists the selected visual theme.
    public func setTheme(_ newTheme: AppTheme) {
        preferences.theme = newTheme
        theme = newTheme
        errorMessage = nil
        onThemeChanged?(newTheme)
    }

    /// Updates and persists the editor body font family (`nil` = system font).
    public func setBodyFontFamily(_ family: String?) {
        var fonts = editorFonts
        fonts.bodyFamily = family
        applyEditorFonts(fonts)
    }

    /// Updates and persists the editor code font family (`nil` = system monospaced font).
    public func setCodeFontFamily(_ family: String?) {
        var fonts = editorFonts
        fonts.codeFamily = family
        applyEditorFonts(fonts)
    }

    /// Updates and persists how opaque windows set to fade become while not focused (clamped to 20–95%).
    public func setInactiveWindowOpacity(_ opacity: CGFloat) {
        let clamped = PreferencesDefaults.clampInactiveOpacity(opacity)
        preferences.inactiveWindowOpacity = clamped
        inactiveWindowOpacity = clamped
        onInactiveWindowOpacityChanged?(clamped)
    }

    private func applyEditorFonts(_ fonts: EditorFontSelection) {
        preferences.editorFonts = fonts
        editorFonts = fonts
        errorMessage = nil
        onEditorFontsChanged?(fonts)
    }

    private static func defaultFolderPicker(initialDirectory: URL) -> URL? {
        let openPanel = NSOpenPanel()
        openPanel.title = "Choose Note Folder"
        openPanel.prompt = "Choose"
        openPanel.canChooseFiles = false
        openPanel.canChooseDirectories = true
        openPanel.canCreateDirectories = true
        openPanel.allowsMultipleSelection = false
        openPanel.directoryURL = initialDirectory
        return openPanel.runModal() == .OK ? openPanel.url : nil
    }
}
