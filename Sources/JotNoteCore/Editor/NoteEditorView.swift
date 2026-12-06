import AppKit

/// Native AppKit `NSTextView` editor backing Jot Note's plain Markdown storage and future inline live preview.
@MainActor
open class NoteEditorView: NSTextView {
    /// Invoked when the user presses `Esc` while no IME composition (`hasMarkedText()`) is active.
    public var onEscapeWithoutMarkedText: (() -> Void)?

    /// Invoked whenever plain Markdown text changes in the editor.
    public var onTextChanged: ((String) -> Void)?

    /// Extension hook for inline live-preview rendering passes (only invoked when `hasMarkedText()` is false).
    public var onLivePreviewPassRequested: ((NSTextView) -> Void)?

    /// Extension hook for `Cmd+Enter` checklist toggling.
    public var onCommandEnter: (() -> Bool)?

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configureEditorDefaults()
    }

    public override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) {
        super.init(frame: frameRect, textContainer: container)
        configureEditorDefaults()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureEditorDefaults()
    }

    open override var acceptsFirstResponder: Bool {
        true
    }

    /// Creates an `NSScrollView` configured to host this `NoteEditorView` cleanly inside the Capture Panel.
    public static func makeScrollView(fontSize: CGFloat = PreferencesDefaults.editorFontSize) -> (NSScrollView, NoteEditorView) {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false

        let contentSize = scrollView.contentSize
        let textStorage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        textStorage.addLayoutManager(layoutManager)

        let textContainer = NSTextContainer(
            containerSize: NSSize(width: max(contentSize.width, 100), height: .greatestFiniteMagnitude)
        )
        textContainer.widthTracksTextView = true
        layoutManager.addTextContainer(textContainer)

        let editor = NoteEditorView(
            frame: NSRect(origin: .zero, size: contentSize),
            textContainer: textContainer
        )
        editor.minSize = NSSize(width: 0, height: contentSize.height)
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.applyEditorFontSize(fontSize)

        scrollView.documentView = editor
        return (scrollView, editor)
    }

    open override func cancelOperation(_ sender: Any?) {
        if hasMarkedText() {
            inputContext?.discardMarkedText()
            unmarkText()
            return
        }
        onEscapeWithoutMarkedText?()
    }

    open override func didChangeText() {
        super.didChangeText()
        onTextChanged?(string)
        requestLivePreviewPassIfAllowed()
    }

    /// Runs live-preview styling only when IME composition is inactive (`hasMarkedText() == false`).
    public func requestLivePreviewPassIfAllowed() {
        guard !hasMarkedText() else { return }
        onLivePreviewPassRequested?(self)
    }

    /// Updates editor font size without ever mutating `textStorage.string`.
    public func applyEditorFontSize(_ size: CGFloat) {
        let clamped = max(10, min(36, size))
        let newFont = NSFont.systemFont(ofSize: clamped)
        font = newFont

        var attributes = typingAttributes
        attributes[.font] = newFont
        attributes[.foregroundColor] = NSColor.textColor
        typingAttributes = attributes

        if !hasMarkedText(), let storage = textStorage, storage.length > 0 {
            storage.addAttribute(.font, value: newFont, range: NSRange(location: 0, length: storage.length))
        }
    }

    private func configureEditorDefaults() {
        isRichText = false
        importsGraphics = false
        allowsUndo = true
        usesFindBar = true
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isAutomaticLinkDetectionEnabled = false
        drawsBackground = false
        textColor = .textColor
        insertionPointColor = .textColor
        textContainerInset = NSSize(width: 16, height: 14)
        applyEditorFontSize(PreferencesDefaults.editorFontSize)
    }
}
