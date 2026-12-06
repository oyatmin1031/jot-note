import AppKit

/// Floating resizable `NSPanel` for quick Markdown capture that adapts to Light/Dark appearance.
@MainActor
public final class CapturePanel: NSPanel {
    public var onNewNoteShortcut: (() -> Void)?
    public var onTogglePinShortcut: (() -> Void)?

    public let headerView: CapturePanelHeaderView
    public let editorScrollView: NSScrollView
    public let editorView: NoteEditorView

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
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let chars = event.charactersIgnoringModifiers?.lowercased()

        if flags == [.command], chars == "n" {
            onNewNoteShortcut?()
            return true
        }
        if flags == [.command, .shift], chars == "p" {
            onTogglePinShortcut?()
            return true
        }
        return super.performKeyEquivalent(with: event)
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

    private func configureContentLayout() {
        let effectView = NSVisualEffectView()
        effectView.material = .windowBackground
        effectView.blendingMode = .behindWindow
        effectView.state = .followsWindowActiveState
        effectView.translatesAutoresizingMaskIntoConstraints = false

        editorScrollView.translatesAutoresizingMaskIntoConstraints = false
        effectView.addSubview(headerView)
        effectView.addSubview(editorScrollView)

        contentView = effectView

        NSLayoutConstraint.activate([
            headerView.topAnchor.constraint(equalTo: effectView.topAnchor),
            headerView.leadingAnchor.constraint(equalTo: effectView.leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: effectView.trailingAnchor),

            editorScrollView.topAnchor.constraint(equalTo: headerView.bottomAnchor),
            editorScrollView.leadingAnchor.constraint(equalTo: effectView.leadingAnchor),
            editorScrollView.trailingAnchor.constraint(equalTo: effectView.trailingAnchor),
            editorScrollView.bottomAnchor.constraint(equalTo: effectView.bottomAnchor)
        ])
    }
}
