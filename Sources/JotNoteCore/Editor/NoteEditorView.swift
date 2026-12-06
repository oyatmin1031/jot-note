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

    /// Native live-preview controller managing inline formatting, syntax hiding, and click interactions.
    public let livePreviewController = LivePreviewController()

    private var tableFootnoteExtension: GFMTableFootnoteExtension?
    private var isApplyingLivePreview = false
    private var isUnmarkingText = false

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

    open override var string: String {
        didSet {
            requestLivePreviewPassIfAllowed()
        }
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
        let layoutManager = LivePreviewLayoutManager()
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

    open override func unmarkText() {
        isUnmarkingText = true
        super.unmarkText()
        isUnmarkingText = false
        requestLivePreviewPassIfAllowed()
    }

    open override func cancelOperation(_ sender: Any?) {
        if hasMarkedText() {
            inputContext?.discardMarkedText()
            unmarkText()
            return
        }
        onEscapeWithoutMarkedText?()
    }

    open override func setSelectedRange(
        _ charRange: NSRange,
        affinity: NSSelectionAffinity,
        stillSelecting stillSelectingFlag: Bool
    ) {
        super.setSelectedRange(charRange, affinity: affinity, stillSelecting: stillSelectingFlag)
        if !stillSelectingFlag && !isApplyingLivePreview && !isUnmarkingText {
            requestLivePreviewPassIfAllowed()
        }
    }

    open override func didChangeText() {
        super.didChangeText()
        onTextChanged?(string)
        if !isUnmarkingText {
            requestLivePreviewPassIfAllowed()
        }
    }

    /// Runs live-preview styling only when IME composition is inactive (`hasMarkedText() == false`).
    public func requestLivePreviewPassIfAllowed() {
        guard !hasMarkedText(), !isApplyingLivePreview else { return }
        isApplyingLivePreview = true
        defer { isApplyingLivePreview = false }
        livePreviewController.applyIfAllowed(to: self)
        tableFootnoteExtension?.syncTableOverlayFrames()
        onLivePreviewPassRequested?(self)
    }

    open override func layout() {
        super.layout()
        guard !hasMarkedText(), !isApplyingLivePreview else { return }
        isApplyingLivePreview = true
        defer { isApplyingLivePreview = false }
        tableFootnoteExtension?.handleLayoutChange(in: self)
    }

    /// Handles interactive live-preview clicks (links, checkboxes) at a UTF-16 character offset.
    @discardableResult
    public func handleInteractionClick(at characterIndex: Int, modifierFlags: NSEvent.ModifierFlags) -> Bool {
        livePreviewController.handleInteractionClick(at: characterIndex, modifierFlags: modifierFlags, in: self)
    }

    /// Toggles the task list checkbox (`[ ]` <-> `[x]`) on the current cursor line.
    @discardableResult
    public func toggleCheckboxOnCurrentLine() -> Bool {
        livePreviewController.toggleCheckboxOnCurrentLine(in: self)
    }

    open override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let isReturn = event.keyCode == 36 || event.charactersIgnoringModifiers == "\r"
        if flags == [.command], isReturn, !hasMarkedText() {
            if onCommandEnter?() == true {
                return true
            }
            if toggleCheckboxOnCurrentLine() {
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    open override func insertNewline(_ sender: Any?) {
        if !hasMarkedText(),
           let action = EditorErgonomics.newlineAction(in: string, selectedRange: selectedRange()),
           applyErgonomicsAction(action) {
            return
        }
        super.insertNewline(sender)
    }

    open override func insertTab(_ sender: Any?) {
        if !hasMarkedText(),
           let action = EditorErgonomics.indentAction(in: string, selectedRange: selectedRange(), indent: true),
           applyErgonomicsAction(action) {
            return
        }
        super.insertTab(sender)
    }

    open override func insertBacktab(_ sender: Any?) {
        if !hasMarkedText(),
           let action = EditorErgonomics.indentAction(in: string, selectedRange: selectedRange(), indent: false) {
            _ = applyErgonomicsAction(action)
            return
        }
        super.insertBacktab(sender)
    }

    private func applyErgonomicsAction(_ action: EditorErgonomics.EditAction) -> Bool {
        guard let storage = textStorage,
              shouldChangeText(in: action.replaceRange, replacementString: action.replacement) else {
            return false
        }
        storage.replaceCharacters(in: action.replaceRange, with: action.replacement)
        didChangeText()
        setSelectedRange(action.newSelection)
        return true
    }

    open override func clicked(onLink link: Any, at charIndex: Int) {
        if let url = link as? URL {
            _ = livePreviewController.urlOpener(url)
            return
        }
        if let urlString = link as? String, let url = URL(string: urlString) {
            _ = livePreviewController.urlOpener(url)
            return
        }
        super.clicked(onLink: link, at: charIndex)
    }

    open override func mouseDown(with event: NSEvent) {
        if !hasMarkedText(), let charIndex = interactionCharacterIndex(forMouseEvent: event) {
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if handleInteractionClick(at: charIndex, modifierFlags: flags) {
                return
            }
        }
        super.mouseDown(with: event)
    }

    private func interactionCharacterIndex(forMouseEvent event: NSEvent) -> Int? {
        guard let layoutManager, let textContainer, let storage = textStorage, storage.length > 0 else {
            return nil
        }
        let viewPoint = convert(event.locationInWindow, from: nil)
        let origin = textContainerOrigin
        let containerPoint = NSPoint(x: viewPoint.x - origin.x, y: viewPoint.y - origin.y)

        var fraction: CGFloat = 0
        let glyphIndex = layoutManager.glyphIndex(
            for: containerPoint,
            in: textContainer,
            fractionOfDistanceThroughGlyph: &fraction
        )
        guard glyphIndex < layoutManager.numberOfGlyphs else { return nil }
        let charIndex = layoutManager.characterIndexForGlyph(at: glyphIndex)
        guard charIndex < storage.length else { return nil }

        // Check checkbox gutter hit on the line containing `charIndex`
        let nsText = storage.string as NSString
        let lineRange = nsText.lineRange(for: NSRange(location: charIndex, length: 0))
        var checkboxHitCharIndex: Int?
        storage.enumerateAttribute(.jotCheckbox, in: lineRange, options: []) { value, range, stop in
            if value is JotCheckboxMetadata {
                checkboxHitCharIndex = range.location
                stop.pointee = true
            }
        }
        if let checkboxChar = checkboxHitCharIndex {
            let lineRect = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: nil)
            let para = storage.attribute(.paragraphStyle, at: checkboxChar, effectiveRange: nil) as? NSParagraphStyle
            let indent = para?.firstLineHeadIndent ?? 4
            let padding = textContainer.lineFragmentPadding
            let boxHitRect = NSRect(
                x: padding + indent - 4,
                y: lineRect.minY,
                width: 24,
                height: lineRect.height
            )
            if boxHitRect.contains(containerPoint) {
                return checkboxChar
            }
        }

        // For links, require the click to land on or right next to the glyph bounding rect
        let glyphRect = layoutManager.boundingRect(
            forGlyphRange: NSRange(location: glyphIndex, length: 1),
            in: textContainer
        )
        guard glyphRect.insetBy(dx: -2, dy: -2).contains(containerPoint) else {
            return nil
        }
        return charIndex
    }

    /// Updates editor font size without ever mutating `textStorage.string`.
    public func applyEditorFontSize(_ size: CGFloat) {
        let clamped = max(
            PreferencesDefaults.minEditorFontSize,
            min(PreferencesDefaults.maxEditorFontSize, size)
        )
        let newFont = NSFont.systemFont(ofSize: clamped)
        font = newFont
        livePreviewController.baseFontSize = clamped

        if !hasMarkedText(), !isApplyingLivePreview, let storage = textStorage, storage.length > 0 {
            isApplyingLivePreview = true
            defer { isApplyingLivePreview = false }
            livePreviewController.applyIfAllowed(to: self)
            tableFootnoteExtension?.syncTableOverlayFrames()
        }

        var attributes = typingAttributes
        attributes[.font] = newFont
        attributes[.foregroundColor] = NSColor.textColor
        typingAttributes = attributes
    }

    private func configureEditorDefaults() {
        if !(layoutManager is LivePreviewLayoutManager) {
            textContainer?.replaceLayoutManager(LivePreviewLayoutManager())
        }
        if !livePreviewController.extensions.contains(where: { $0 is LatexMathLivePreviewExtension }) {
            livePreviewController.extensions.append(LatexMathLivePreviewExtension())
        }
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
        let tableFootnote = GFMTableFootnoteExtension(editorView: self)
        tableFootnoteExtension = tableFootnote
        if !livePreviewController.extensions.contains(where: { $0 is GFMTableFootnoteExtension }) {
            livePreviewController.extensions.append(tableFootnote)
        }
        applyEditorFontSize(PreferencesDefaults.editorFontSize)
    }
}
