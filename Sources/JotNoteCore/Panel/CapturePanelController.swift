import AppKit

/// Abstracts active-app tracking and focus restoration so `CapturePanelController` is headless-testable.
@MainActor
public protocol WorkspaceFocusAdapter: AnyObject {
    func frontmostApplicationPID() -> pid_t?
    func ownProcessIdentifier() -> pid_t
    func activateOwnApplication()
    func activateApplication(pid: pid_t)
}

@MainActor
public final class SystemWorkspaceFocusAdapter: WorkspaceFocusAdapter {
    public init() {}

    public func frontmostApplicationPID() -> pid_t? {
        NSWorkspace.shared.frontmostApplication?.processIdentifier
    }

    public func ownProcessIdentifier() -> pid_t {
        ProcessInfo.processInfo.processIdentifier
    }

    /// Brings every open Jot Note window forward with the panel, so Note Windows left behind other apps come back too.
    /// (`NSApp.activate` would raise only the key and main windows.)
    public func activateOwnApplication() {
        NSRunningApplication.current.activate(options: [.activateAllWindows])
    }

    public func activateApplication(pid: pid_t) {
        NSRunningApplication(processIdentifier: pid)?.activate()
    }
}

/// Coordinates showing, hiding, positioning, pinning, and focusing the Capture Panel.
@MainActor
public final class CapturePanelController: NSObject, NSWindowDelegate {
    public typealias ScreenProvider = () -> (active: CGRect, visible: [CGRect])

    public let panel: CapturePanel
    public var editorView: NoteEditorView { panel.editorView }
    public var headerView: CapturePanelHeaderView { panel.headerView }

    public private(set) var isVisible = false
    public var isPinned: Bool {
        didSet {
            preferences.isPinned = isPinned
            applyPinnedState()
        }
    }

    public var onNewNoteRequested: (() -> Void)?
    public var onPanelWillHide: (() -> Void)?
    /// Called after the panel hides. Returns true when it focused another open Jot Note window; the previous app is
    /// then not brought back, because its windows would cover the Note Windows the user was working with.
    public var focusRemainingWindow: (() -> Bool)?
    public var onOpenNoteFolderRequested: (() -> Void)?
    public var onOpenSettingsRequested: (() -> Void)?
    public var onNewNoteWindowRequested: (() -> Void)?
    public var onOpenNoteRequested: (() -> Void)?
    public var onDetachRequested: (() -> Void)?
    public var onEditorFontSizeChanged: ((CGFloat) -> Void)?
    public let binding: NoteEditorBinding

    public private(set) var activeNoteController: NoteController?

    private let preferences: PreferencesStore
    private let workspaceFocus: WorkspaceFocusAdapter
    private let screenProvider: ScreenProvider
    private var previousApplicationPID: pid_t?

    public init(
        preferences: PreferencesStore,
        workspaceFocus: WorkspaceFocusAdapter? = nil,
        screenProvider: ScreenProvider? = nil,
        activeNoteController: NoteController? = nil
    ) {
        self.preferences = preferences
        self.workspaceFocus = workspaceFocus ?? SystemWorkspaceFocusAdapter()
        let resolvedScreenProvider = screenProvider ?? Self.defaultScreenProvider
        self.screenProvider = resolvedScreenProvider
        self.activeNoteController = activeNoteController
        self.isPinned = preferences.isPinned

        let screens = resolvedScreenProvider()
        let initialFrame = CapturePanelLayout.resolveFrame(
            savedFrame: preferences.capturePanelFrame,
            activeScreenFrame: screens.active,
            visibleScreenFrames: screens.visible
        )

        let panel = CapturePanel(
            contentRect: initialFrame,
            fontSize: preferences.editorFontSize
        )
        self.panel = panel
        self.binding = NoteEditorBinding(editorView: panel.editorView, headerView: panel.headerView)

        super.init()

        panel.delegate = self
        panel.inactiveOpacity = preferences.inactiveWindowOpacity
        panel.isTranslucentWhenInactive = preferences.isCapturePanelTranslucentWhenInactive
        applyEditorFonts(preferences.editorFonts)
        applyTheme(preferences.theme)
        applyPinnedState()
        wireCallbacks()
        if let activeNoteController {
            bind(activeNoteController: activeNoteController)
        } else {
            binding.configureEditorImages(using: NoteFolderManager(preferences: preferences))
        }
    }

    /// Binds the Active Note's `NoteController` to sync editor text, header Note Title/status, and autosave.
    public func bind(activeNoteController: NoteController) {
        self.activeNoteController = activeNoteController
        binding.bind(activeNoteController)
    }

    public func toggle() {
        if isVisible {
            hide(restorePreviousApp: true)
        } else {
            show()
        }
    }

    public func show() {
        let ownPID = workspaceFocus.ownProcessIdentifier()
        if let frontmostPID = workspaceFocus.frontmostApplicationPID(), frontmostPID != ownPID {
            previousApplicationPID = frontmostPID
        }

        let screens = screenProvider()
        let resolvedFrame = CapturePanelLayout.resolveFrame(
            savedFrame: preferences.capturePanelFrame,
            activeScreenFrame: screens.active,
            visibleScreenFrames: screens.visible
        )
        panel.setFrame(resolvedFrame, display: true)

        applyPinnedState()
        workspaceFocus.activateOwnApplication()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(editorView)
        isVisible = true
    }

    public func hide(restorePreviousApp: Bool = true) {
        guard isVisible else { return }
        editorView.commitMarkedTextIfNeeded()
        activeNoteController?.handlePanelWillHide()
        onPanelWillHide?()
        preferences.capturePanelFrame = panel.frame
        panel.orderOut(nil)
        isVisible = false

        let pidToRestore = previousApplicationPID
        previousApplicationPID = nil
        if restorePreviousApp, focusRemainingWindow?() != true, let pidToRestore {
            workspaceFocus.activateApplication(pid: pidToRestore)
        }
    }

    /// Saves the Active Note and hides the panel, which opens on a fresh empty Note next time. The file is kept.
    /// If saving failed, the Note stays in the panel so nothing is lost.
    public func closeNote() {
        headerView.commitTitleEditing()
        hide(restorePreviousApp: true)
        if case .failed = activeNoteController?.currentState.saveStatus {
            NSSound.beep()
            return
        }
        startNewNote()
    }

    /// The close button closes the Note; the panel itself is only ever hidden.
    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        closeNote()
        return false
    }

    public func applyTheme(_ theme: AppTheme) {
        panel.applyTheme(theme)
    }

    public func applyEditorFonts(_ fonts: EditorFontSelection) {
        editorView.applyEditorFonts(fonts)
    }

    public func togglePinned() {
        isPinned.toggle()
    }

    /// Toggles whether the Capture Panel fades when it is not the key window (persisted).
    public func toggleTranslucentWhenInactive() {
        let newValue = !panel.isTranslucentWhenInactive
        preferences.isCapturePanelTranslucentWhenInactive = newValue
        panel.isTranslucentWhenInactive = newValue
    }

    public func applyInactiveOpacity(_ opacity: CGFloat) {
        panel.inactiveOpacity = opacity
    }

    public func zoomIn() {
        setEditorFontSize(preferences.editorFontSize + PreferencesDefaults.editorFontZoomStep)
    }

    public func zoomOut() {
        setEditorFontSize(preferences.editorFontSize - PreferencesDefaults.editorFontZoomStep)
    }

    public func resetZoom() {
        setEditorFontSize(PreferencesDefaults.editorFontSize)
    }

    public func setEditorFontSize(_ size: CGFloat) {
        let clamped = max(
            PreferencesDefaults.minEditorFontSize,
            min(PreferencesDefaults.maxEditorFontSize, size)
        )
        preferences.editorFontSize = clamped
        editorView.applyEditorFontSize(clamped)
        onEditorFontSizeChanged?(clamped)
    }

    private func applyPinnedState() {
        headerView.setPinned(isPinned)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
    }

    public func windowDidResignKey(_ notification: Notification) {
        guard isVisible, !isPinned else { return }
        hide(restorePreviousApp: false)
    }

    public func windowDidMove(_ notification: Notification) {
        guard isVisible else { return }
        preferences.capturePanelFrame = panel.frame
    }

    public func windowDidResize(_ notification: Notification) {
        guard isVisible else { return }
        preferences.capturePanelFrame = panel.frame
    }

    private func wireCallbacks() {
        editorView.onEscapeWithoutMarkedText = { [weak self] in
            self?.hide(restorePreviousApp: true)
        }
        panel.onCloseShortcut = { [weak self] in
            self?.closeNote()
        }
        headerView.onToggleTranslucency = { [weak self] in
            self?.toggleTranslucentWhenInactive()
        }
        headerView.onDetach = { [weak self] in
            self?.onDetachRequested?()
        }
        panel.onDetachShortcut = { [weak self] in
            self?.onDetachRequested?()
        }
        panel.onNewNoteWindowShortcut = { [weak self] in
            self?.onNewNoteWindowRequested?()
        }
        panel.onOpenNoteShortcut = { [weak self] in
            self?.onOpenNoteRequested?()
        }
        headerView.onTogglePin = { [weak self] in
            self?.togglePinned()
        }
        headerView.onNewNote = { [weak self] in
            self?.handleNewNoteRequested()
        }
        panel.onTogglePinShortcut = { [weak self] in
            self?.togglePinned()
        }
        panel.onNewNoteShortcut = { [weak self] in
            self?.handleNewNoteRequested()
        }
        panel.onZoomInShortcut = { [weak self] in
            self?.zoomIn()
        }
        panel.onZoomOutShortcut = { [weak self] in
            self?.zoomOut()
        }
        panel.onResetZoomShortcut = { [weak self] in
            self?.resetZoom()
        }
        panel.onOpenNoteFolderShortcut = { [weak self] in
            self?.onOpenNoteFolderRequested?()
        }
        panel.onOpenSettingsShortcut = { [weak self] in
            self?.onOpenSettingsRequested?()
        }
    }

    /// Commits any active IME composition and starts a fresh empty Note via the bound `NoteController`.
    public func startNewNote() {
        editorView.commitMarkedTextIfNeeded()
        activeNoteController?.startNewNote()
    }

    /// Commits any active IME composition and flushes pending edits/renames before application termination.
    public func flushBeforeTermination() {
        editorView.commitMarkedTextIfNeeded()
        activeNoteController?.handleApplicationWillTerminate()
        onPanelWillHide?()
    }

    private func handleNewNoteRequested() {
        startNewNote()
        onNewNoteRequested?()
    }

    private static func defaultScreenProvider() -> (active: CGRect, visible: [CGRect]) {
        let screens = NSScreen.screens
        let visible = screens.map(\.visibleFrame)
        let mouseLocation = NSEvent.mouseLocation
        let mouseScreen = screens.first { $0.frame.contains(mouseLocation) }
        let active = mouseScreen?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? screens.first?.visibleFrame
            ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        return (active, visible)
    }
}
