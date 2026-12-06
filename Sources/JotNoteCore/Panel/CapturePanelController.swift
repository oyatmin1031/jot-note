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

    public func activateOwnApplication() {
        NSApp.activate(ignoringOtherApps: true)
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
            headerView.setPinned(isPinned)
        }
    }

    public var onNewNoteRequested: (() -> Void)?
    public var onPanelWillHide: (() -> Void)?

    private let preferences: PreferencesStore
    private let workspaceFocus: WorkspaceFocusAdapter
    private let screenProvider: ScreenProvider
    private var previousApplicationPID: pid_t?

    public init(
        preferences: PreferencesStore,
        workspaceFocus: WorkspaceFocusAdapter? = nil,
        screenProvider: ScreenProvider? = nil
    ) {
        self.preferences = preferences
        self.workspaceFocus = workspaceFocus ?? SystemWorkspaceFocusAdapter()
        let resolvedScreenProvider = screenProvider ?? Self.defaultScreenProvider
        self.screenProvider = resolvedScreenProvider
        self.isPinned = preferences.isPinned

        let screens = resolvedScreenProvider()
        let initialFrame = CapturePanelLayout.resolveFrame(
            savedFrame: preferences.capturePanelFrame,
            activeScreenFrame: screens.active,
            visibleScreenFrames: screens.visible
        )

        self.panel = CapturePanel(
            contentRect: initialFrame,
            fontSize: preferences.editorFontSize
        )

        super.init()

        panel.delegate = self
        headerView.setPinned(isPinned)
        wireCallbacks()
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

        workspaceFocus.activateOwnApplication()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(editorView)
        isVisible = true
    }

    public func hide(restorePreviousApp: Bool = true) {
        guard isVisible else { return }
        onPanelWillHide?()
        preferences.capturePanelFrame = panel.frame
        panel.orderOut(nil)
        isVisible = false

        let pidToRestore = previousApplicationPID
        previousApplicationPID = nil
        if restorePreviousApp, let pidToRestore {
            workspaceFocus.activateApplication(pid: pidToRestore)
        }
    }

    public func togglePinned() {
        isPinned.toggle()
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
        headerView.onTogglePin = { [weak self] in
            self?.togglePinned()
        }
        headerView.onNewNote = { [weak self] in
            self?.onNewNoteRequested?()
        }
        panel.onTogglePinShortcut = { [weak self] in
            self?.togglePinned()
        }
        panel.onNewNoteShortcut = { [weak self] in
            self?.onNewNoteRequested?()
        }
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
