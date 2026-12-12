import AppKit
import Carbon.HIToolbox

/// Shared chrome for windows that edit one Note: header (editable Note Title, buttons) above the live-preview
/// editor, theme handling, and the editor keyboard shortcuts. `CapturePanel` and `NoteWindow` configure it.
@MainActor
public class NoteEditorPanel: NSPanel {
    public var onNewNoteShortcut: (() -> Void)?
    public var onNewNoteWindowShortcut: (() -> Void)?
    public var onOpenNoteShortcut: (() -> Void)?
    public var onDetachShortcut: (() -> Void)?
    public var onCloseShortcut: (() -> Void)?
    public var onTogglePinShortcut: (() -> Void)?
    public var onZoomInShortcut: (() -> Void)?
    public var onZoomOutShortcut: (() -> Void)?
    public var onResetZoomShortcut: (() -> Void)?
    public var onOpenNoteFolderShortcut: (() -> Void)?
    public var onOpenSettingsShortcut: (() -> Void)?

    public let headerView: CapturePanelHeaderView
    public let editorScrollView: NSScrollView
    public let editorView: NoteEditorView
    private let effectView = NSVisualEffectView()
    private let solidBackgroundView = NSView()

    public let role: NoteHeaderRole
    /// The heading list while it is open.
    private(set) var headingList: HeadingListView?

    /// When on, the window fades to `inactiveOpacity` whenever it is not the key window.
    public var isTranslucentWhenInactive = false {
        didSet { updateTranslucency() }
    }

    public var inactiveOpacity: CGFloat = PreferencesDefaults.inactiveWindowOpacity {
        didSet { updateTranslucency() }
    }

    public override func becomeKey() {
        super.becomeKey()
        updateTranslucency()
    }

    public override func resignKey() {
        super.resignKey()
        headerView.clearButtonHover()
        updateTranslucency()
    }

    public func updateTranslucency() {
        alphaValue = (isTranslucentWhenInactive && !isKeyWindow) ? inactiveOpacity : 1
        headerView.setTranslucentWhenInactive(isTranslucentWhenInactive)
    }

    public init(
        contentRect: NSRect,
        fontSize: CGFloat = PreferencesDefaults.editorFontSize,
        role: NoteHeaderRole
    ) {
        self.role = role
        self.headerView = CapturePanelHeaderView(frame: .zero)
        let (scrollView, editor) = NoteEditorView.makeScrollView(fontSize: fontSize)
        self.editorScrollView = scrollView
        self.editorView = editor

        super.init(
            contentRect: contentRect,
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        configureSharedWindow()
        configureContentLayout()
        headerView.configure(role: role)
        headerView.onToggleHeadingList = { [weak self] in self?.toggleHeadingList(nil) }
        // The list's positions are only valid for the text it was made from.
        editorView.onContentReplacedOrEdited = { [weak self] in self?.closeHeadingList() }
    }

    public override var canBecomeKey: Bool {
        true
    }

    public override func sendEvent(_ event: NSEvent) {
        super.sendEvent(event)
        if event.type == .mouseMoved {
            updateCursor()
        }
    }

    /// Shows the cursor for whatever is under the pointer now, also when that changed without the pointer moving.
    private func updateCursor() {
        guard isKeyWindow,
              NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0) == windowNumber else { return }
        cursor(at: mouseLocationOutsideOfEventStream)?.set()
    }

    /// The cursor for the topmost view at `windowPoint`, or `nil` along the edges, where AppKit shows resize cursors.
    func cursor(at windowPoint: NSPoint) -> NSCursor? {
        guard let contentView,
              contentView.bounds.insetBy(dx: 5, dy: 5).contains(contentView.convert(windowPoint, from: nil)) else { return nil }
        switch contentView.hitTest(contentView.superview?.convert(windowPoint, from: nil) ?? windowPoint) {
        case let editor as NoteEditorView:
            return editor.cursor(at: windowPoint)
        case is TableOverlayView:
            // Clicking a cell places the caret in it.
            return .iBeam
        case let field as NSTextField:
            return field.isEditable ? .iBeam : .arrow
        case let fieldEditor as NSTextView:
            return fieldEditor.isEditable ? .iBeam : .arrow
        default:
            return .arrow
        }
    }

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let chars = event.charactersIgnoringModifiers?.lowercased()
        let keyCode = Int(event.keyCode)

        if flags == [.command], chars == "n" || keyCode == kVK_ANSI_N {
            onNewNoteShortcut?()
            return true
        }
        if flags == [.command, .shift], chars == "n" || keyCode == kVK_ANSI_N, let handler = onNewNoteWindowShortcut {
            handler()
            return true
        }
        if flags == [.command], chars == "o" || keyCode == kVK_ANSI_O, let handler = onOpenNoteShortcut {
            handler()
            return true
        }
        if flags == [.command, .shift], chars == "d" || keyCode == kVK_ANSI_D, let handler = onDetachShortcut {
            handler()
            return true
        }
        if flags == [.command], chars == "w" || keyCode == kVK_ANSI_W, let handler = onCloseShortcut {
            handler()
            return true
        }
        if flags == [.command, .shift], chars == "p" || keyCode == kVK_ANSI_P {
            onTogglePinShortcut?()
            return true
        }
        if isZoomInKey(flags: flags, chars: chars, keyCode: keyCode) {
            onZoomInShortcut?()
            return true
        }
        if flags == [.command], chars == "-" || keyCode == kVK_ANSI_Minus || keyCode == kVK_ANSI_KeypadMinus {
            onZoomOutShortcut?()
            return true
        }
        if flags == [.command], chars == "0" || keyCode == kVK_ANSI_0 || keyCode == kVK_ANSI_Keypad0 {
            onResetZoomShortcut?()
            return true
        }
        if flags == [.command, .shift], chars == "o" || keyCode == kVK_ANSI_O {
            onOpenNoteFolderShortcut?()
            return true
        }
        if flags == [.command], chars == "," || keyCode == kVK_ANSI_Comma {
            onOpenSettingsShortcut?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    /// Runs the `NSTextFinder.Action` in the sender's tag on the editor, whichever view has focus.
    @objc public func performEditorFindAction(_ sender: Any?) {
        editorView.performTextFinderAction(sender)
    }

    /// Opens the list of headings to jump to, or closes it.
    @objc public func toggleHeadingList(_ sender: Any?) {
        guard headingList == nil else {
            closeHeadingList()
            return
        }
        guard let contentView else { return }
        headerView.commitTitleEditing()
        editorView.commitMarkedTextIfNeeded()
        let list = HeadingListView(
            outline: HeadingOutline(text: editorView.string),
            caretLocation: editorView.selectedRange().location,
            palette: editorView.currentTheme.palette
        )
        list.onChoose = { [weak self] heading in
            self?.closeHeadingList()
            self?.editorView.jump(to: heading)
        }
        list.onCancel = { [weak self] in self?.closeHeadingList() }
        list.onFocusLost = { [weak self] in self?.closeHeadingList(returnsFocus: false) }
        headingList = list
        headerView.setHeadingListOpen(true)

        contentView.addSubview(list)
        let width = list.widthAnchor.constraint(equalToConstant: 300)
        width.priority = .defaultHigh
        NSLayoutConstraint.activate([
            width,
            list.topAnchor.constraint(equalTo: headerView.bottomAnchor, constant: 6),
            list.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -10),
            list.leadingAnchor.constraint(greaterThanOrEqualTo: contentView.leadingAnchor, constant: 10),
            list.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -10)
        ])
        contentView.layoutSubtreeIfNeeded()
        list.focusSearchField()
        updateCursor()
    }

    private func closeHeadingList(returnsFocus: Bool = true) {
        guard let list = headingList else { return }
        // Cleared first: moving focus ends editing in the search field, which asks to close again.
        headingList = nil
        headerView.setHeadingListOpen(false)
        if returnsFocus {
            makeFirstResponder(editorView)
        }
        list.removeFromSuperview()
        updateCursor()
    }

    private func isZoomInKey(flags: NSEvent.ModifierFlags, chars: String?, keyCode: Int) -> Bool {
        if flags == [.command] {
            return chars == "=" || chars == "+" || keyCode == kVK_ANSI_Equal || keyCode == kVK_ANSI_KeypadPlus
        }
        if flags == [.command, .shift] {
            return chars == "+" || chars == "=" || keyCode == kVK_ANSI_Equal
        }
        return false
    }

    private func configureSharedWindow() {
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        acceptsMouseMovedEvents = true
        isReleasedWhenClosed = false
        appearance = nil
        minSize = CapturePanelLayout.minimumSize
        backgroundColor = .windowBackgroundColor

        for buttonType in [NSWindow.ButtonType.miniaturizeButton, .zoomButton] {
            standardWindowButton(buttonType)?.isHidden = true
        }
        configureCloseButton()
    }

    private func configureCloseButton() {
        guard let button = standardWindowButton(.closeButton) else { return }
        button.toolTip = role == .capturePanel ? "Close Note (⌘W)" : "Close Window (⌘W)"
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(centerCloseButtonInHeader),
            name: NSWindow.didResizeNotification,
            object: self
        )
        centerCloseButtonInHeader()
    }

    /// AppKit puts the close button back at its title-bar position whenever it lays out the title bar (on resize,
    /// theme or title changes), so it is moved again after a resize, before drawing, and after each event.
    public override func layoutIfNeeded() {
        super.layoutIfNeeded()
        centerCloseButtonInHeader()
    }

    public override func update() {
        super.update()
        centerCloseButtonInHeader()
    }

    @objc private func centerCloseButtonInHeader() {
        guard let button = standardWindowButton(.closeButton), let titleBar = button.superview else { return }
        let centerY = CapturePanelHeaderView.preferredHeight / 2
        let origin = NSPoint(
            x: CapturePanelHeaderView.closeButtonCenterX - button.frame.width / 2,
            y: (titleBar.isFlipped ? centerY : titleBar.bounds.height - centerY) - button.frame.height / 2
        )
        if button.frame.origin != origin {
            button.setFrameOrigin(origin)
        }
    }

    public func applyTheme(_ theme: AppTheme) {
        closeHeadingList()
        let palette = theme.palette
        appearance = theme.preferredAppearance
        backgroundColor = palette.windowBackground

        if palette.usesVibrancyBackground {
            effectView.isHidden = false
            solidBackgroundView.layer?.backgroundColor = nil
        } else {
            effectView.isHidden = true
            solidBackgroundView.wantsLayer = true
            solidBackgroundView.layer?.backgroundColor = palette.windowBackground.cgColor
        }

        headerView.applyTheme(theme)
        editorView.applyTheme(theme)
    }

    private func configureContentLayout() {
        solidBackgroundView.wantsLayer = true
        solidBackgroundView.translatesAutoresizingMaskIntoConstraints = false

        effectView.material = .windowBackground
        effectView.blendingMode = .behindWindow
        effectView.state = .followsWindowActiveState
        effectView.translatesAutoresizingMaskIntoConstraints = false

        editorScrollView.translatesAutoresizingMaskIntoConstraints = false
        solidBackgroundView.addSubview(effectView)
        solidBackgroundView.addSubview(headerView)
        solidBackgroundView.addSubview(editorScrollView)

        contentView = solidBackgroundView

        NSLayoutConstraint.activate([
            effectView.topAnchor.constraint(equalTo: solidBackgroundView.topAnchor),
            effectView.leadingAnchor.constraint(equalTo: solidBackgroundView.leadingAnchor),
            effectView.trailingAnchor.constraint(equalTo: solidBackgroundView.trailingAnchor),
            effectView.bottomAnchor.constraint(equalTo: solidBackgroundView.bottomAnchor),

            headerView.topAnchor.constraint(equalTo: solidBackgroundView.topAnchor),
            headerView.leadingAnchor.constraint(equalTo: solidBackgroundView.leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: solidBackgroundView.trailingAnchor),

            editorScrollView.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            editorScrollView.leadingAnchor.constraint(equalTo: solidBackgroundView.leadingAnchor),
            editorScrollView.trailingAnchor.constraint(equalTo: solidBackgroundView.trailingAnchor),
            editorScrollView.bottomAnchor.constraint(equalTo: solidBackgroundView.bottomAnchor)
        ])
    }
}

/// Floating resizable panel for quick Markdown capture, summoned by the global shortcut.
@MainActor
public final class CapturePanel: NoteEditorPanel {
    public init(
        contentRect: NSRect,
        fontSize: CGFloat = PreferencesDefaults.editorFontSize
    ) {
        super.init(contentRect: contentRect, fontSize: fontSize, role: .capturePanel)
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    }

    public override var canBecomeMain: Bool {
        false
    }
}

/// Ordinary window holding one Note, separate from the Capture Panel: normal window level (unless pinned),
/// never auto-hidden; the global shortcut only brings it forward along with the Capture Panel.
@MainActor
public final class NoteWindow: NoteEditorPanel {
    public init(
        contentRect: NSRect,
        fontSize: CGFloat = PreferencesDefaults.editorFontSize
    ) {
        super.init(contentRect: contentRect, fontSize: fontSize, role: .noteWindow)
        isFloatingPanel = false
        level = .normal
        becomesKeyOnlyIfNeeded = false
        collectionBehavior = [.managed, .fullScreenPrimary]
    }

    public override var canBecomeMain: Bool {
        true
    }
}
