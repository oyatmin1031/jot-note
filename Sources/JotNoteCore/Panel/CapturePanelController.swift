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
            applyPinnedState()
        }
    }

    public var onNewNoteRequested: (() -> Void)?
    public var onPanelWillHide: (() -> Void)?
    public var onOpenNoteFolderRequested: (() -> Void)?
    public var onOpenSettingsRequested: (() -> Void)?

    public private(set) var activeNoteController: ActiveNoteController?

    private let preferences: PreferencesStore
    private let workspaceFocus: WorkspaceFocusAdapter
    private let screenProvider: ScreenProvider
    private var previousApplicationPID: pid_t?
    private var isApplyingProgrammaticTextUpdate = false
    private var boundActiveNoteControllerID: ObjectIdentifier?

    public init(
        preferences: PreferencesStore,
        workspaceFocus: WorkspaceFocusAdapter? = nil,
        screenProvider: ScreenProvider? = nil,
        activeNoteController: ActiveNoteController? = nil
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

        self.panel = CapturePanel(
            contentRect: initialFrame,
            fontSize: preferences.editorFontSize
        )

        super.init()

        panel.delegate = self
        applyEditorFonts(preferences.editorFonts)
        applyTheme(preferences.theme)
        applyPinnedState()
        wireCallbacks()
        if let activeNoteController {
            bind(activeNoteController: activeNoteController)
        } else {
            configureEditorImages(using: NoteFolderManager(preferences: preferences))
        }
    }

    /// Binds an `ActiveNoteController` to sync editor text, header title/status, autosave, and New Note actions.
    public func bind(activeNoteController: ActiveNoteController) {
        self.activeNoteController = activeNoteController
        configureEditorImages(using: activeNoteController.folderManager)
        let controllerID = ObjectIdentifier(activeNoteController)
        if boundActiveNoteControllerID != controllerID {
            boundActiveNoteControllerID = controllerID
            let previousIMECheck = activeNoteController.isComposingIME
            activeNoteController.isComposingIME = { [weak self] in
                previousIMECheck() || (self?.editorView.hasMarkedText() ?? false)
            }
        }
        activeNoteController.onStateDidChange = { [weak self] state in
            self?.applyActiveNoteState(state)
        }
        activeNoteController.onTextReloaded = { [weak self] reloadedText in
            self?.applyProgrammaticEditorText(reloadedText)
        }
        editorView.onIMECompositionDidEnd = { [weak self] in
            self?.activeNoteController?.imeCompositionDidEnd()
        }
        applyProgrammaticEditorText(activeNoteController.text)
        applyActiveNoteState(activeNoteController.currentState)
    }

    private func configureEditorImages(using folderManager: NoteFolderManager) {
        editorView.assetManager = AssetManager(folderManager: folderManager)
        editorView.configureImageLivePreview(noteFolderURLProvider: {
            folderManager.noteFolderURL
        })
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
        if restorePreviousApp, let pidToRestore {
            workspaceFocus.activateApplication(pid: pidToRestore)
        }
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
        editorView.onTextChanged = { [weak self] text in
            guard let self, !self.isApplyingProgrammaticTextUpdate else { return }
            self.activeNoteController?.editorTextDidChange(text)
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

    /// Commits any active IME composition and starts a fresh empty Note via the bound `ActiveNoteController`.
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

    private func applyActiveNoteState(_ state: ActiveNoteState) {
        headerView.setNoteTitle(state.displayTitle)
        headerView.setSaveStatus(state.saveStatus.displayText)
    }

    private func applyProgrammaticEditorText(_ text: String) {
        guard editorView.string != text else { return }
        isApplyingProgrammaticTextUpdate = true
        editorView.string = text
        isApplyingProgrammaticTextUpdate = false
        let endLocation = (text as NSString).length
        editorView.setSelectedRange(NSRange(location: endLocation, length: 0))
        editorView.requestLivePreviewPassIfAllowed()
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
