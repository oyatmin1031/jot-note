import AppKit
import Carbon.HIToolbox

/// Floating resizable `NSPanel` for quick Markdown capture that adapts to Light/Dark appearance.
@MainActor
public final class CapturePanel: NSPanel {
    public var onNewNoteShortcut: (() -> Void)?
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

    public init(
        contentRect: NSRect,
        fontSize: CGFloat = PreferencesDefaults.editorFontSize
    ) {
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

        configureWindow()
        configureContentLayout()
    }

    public override var canBecomeKey: Bool {
        true
    }

    public override var canBecomeMain: Bool {
        false
    }

    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let chars = event.charactersIgnoringModifiers?.lowercased()
        let keyCode = Int(event.keyCode)

        if flags == [.command], chars == "n" || keyCode == kVK_ANSI_N {
            onNewNoteShortcut?()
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

    private func isZoomInKey(flags: NSEvent.ModifierFlags, chars: String?, keyCode: Int) -> Bool {
        if flags == [.command] {
            return chars == "=" || chars == "+" || keyCode == kVK_ANSI_Equal || keyCode == kVK_ANSI_KeypadPlus
        }
        if flags == [.command, .shift] {
            return chars == "+" || chars == "=" || keyCode == kVK_ANSI_Equal
        }
        return false
    }

    private func configureWindow() {
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        appearance = nil
        minSize = CapturePanelLayout.minimumSize
        backgroundColor = .windowBackgroundColor

        for buttonType in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            standardWindowButton(buttonType)?.isHidden = true
        }
    }

    public func applyTheme(_ theme: AppTheme) {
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
