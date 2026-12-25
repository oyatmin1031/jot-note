import AppKit

/// Native AppKit `NSTextView` editor backing Jot Note's plain Markdown storage and future inline live preview.
@MainActor
open class NoteEditorView: NSTextView {
    /// Invoked when the user presses `Esc` while no IME composition (`hasMarkedText()`) is active.
    public var onEscapeWithoutMarkedText: (() -> Void)?

    /// Invoked when IME marked text composition ends via `unmarkText()`.
    public var onIMECompositionDidEnd: (() -> Void)?

    /// Invoked whenever plain Markdown text changes in the editor.
    public var onTextChanged: ((String) -> Void)?

    /// Invoked after any text change, including text set by the app rather than typed.
    var onContentReplacedOrEdited: (() -> Void)?

    /// Invoked when the caret or selection settles somewhere new.
    public var onSelectionChanged: (() -> Void)?

    /// Extension hook for inline live-preview rendering passes (only invoked when `hasMarkedText()` is false).
    public var onLivePreviewPassRequested: ((NSTextView) -> Void)?

    /// Extension hook for `Cmd+Enter` checklist toggling.
    public var onCommandEnter: (() -> Bool)?

    /// Optional Asset manager used to auto-save pasted or dropped images into `<Note Folder>/assets/`.
    public var assetManager: AssetManager?

    /// Native live-preview controller managing inline formatting, syntax hiding, and click interactions.
    public let livePreviewController = LivePreviewController()

    /// Installed image live-preview extension when configured for a Note Folder.
    public private(set) var imageLivePreviewExtension: ImageLivePreviewExtension?

    /// Currently active theme applied to editor chrome and live preview.
    public private(set) var currentTheme: AppTheme = .system

    private var autoPairingTracker = AutoPairingTracker()
    private var tableFootnoteExtension: GFMTableFootnoteExtension?
    private var isApplyingLivePreview = false
    private var isApplyingAutoPairing = false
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
            autoPairingTracker.reset()
            requestLivePreviewPassIfAllowed()
            onContentReplacedOrEdited?()
        }
    }

    /// Creates an `NSScrollView` configured to host this `NoteEditorView` cleanly inside a Note Window.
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
        let hadMarkedText = hasMarkedText()
        isUnmarkingText = true
        super.unmarkText()
        isUnmarkingText = false
        requestLivePreviewPassIfAllowed()
        if hadMarkedText, !hasMarkedText() {
            onIMECompositionDidEnd?()
        }
    }

    /// Commits any active IME marked text cleanly before hide, New Note, or app termination.
    public func commitMarkedTextIfNeeded() {
        guard hasMarkedText() else { return }
        if let window, window.firstResponder === self {
            window.makeFirstResponder(nil)
            if hasMarkedText() {
                unmarkText()
            }
            window.makeFirstResponder(self)
        } else {
            unmarkText()
        }
    }

    /// Forgets undo and redo steps once the text they were recorded against is replaced. Replaying them on other
    /// text raises a range exception that leaves the window's undo manager stuck, so undo stops working.
    public func clearUndoHistory() {
        breakUndoCoalescing()
        undoManager?.removeAllActions()
    }

    open override func cancelOperation(_ sender: Any?) {
        if hasMarkedText() {
            inputContext?.discardMarkedText()
            if hasMarkedText() {
                unmarkText()
            }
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
            if !isApplyingAutoPairing, charRange.length == 0 {
                autoPairingTracker.pruneForCaret(location: charRange.location)
            }
            requestLivePreviewPassIfAllowed()
        }
    }

    open override func setSelectedRanges(
        _ ranges: [NSValue],
        affinity: NSSelectionAffinity,
        stillSelecting stillSelectingFlag: Bool
    ) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelectingFlag)
        if !stillSelectingFlag {
            onSelectionChanged?()
        }
    }

    open override func insertText(_ string: Any, replacementRange: NSRange) {
        let plainText: String?
        if let str = string as? String {
            plainText = str
        } else if let attr = string as? NSAttributedString {
            plainText = attr.string
        } else {
            plainText = nil
        }

        if let plainText,
           plainText.count == 1,
           let ch = plainText.first,
           !hasMarkedText(),
           replacementRange.location == NSNotFound || replacementRange == selectedRange(),
           let decision = EditorAutoPairing.decisionForInsert(
               character: ch,
               in: self.string,
               selectedRange: selectedRange(),
               tracker: &autoPairingTracker
           ) {
            applyAutoPairingDecision(decision)
            return
        }

        if let plainText, !hasMarkedText() {
            let currentSelection = selectedRange()
            let targetRange = replacementRange.location == NSNotFound ? currentSelection : replacementRange
            let delta = (plainText as NSString).length - targetRange.length
            autoPairingTracker.applyEditShift(at: NSMaxRange(targetRange), deltaUTF16: delta)
        }

        super.insertText(string, replacementRange: replacementRange)

        if plainText == " " || plainText == "\t",
           !hasMarkedText(),
           selectedRange().length == 0,
           let action = EditorErgonomics.snapNewListItemAction(in: self.string, caret: selectedRange().location) {
            // Its own undo step, so one Undo brings back the spaces as typed.
            breakUndoCoalescing()
            _ = applyErgonomicsAction(action)
        }
    }

    open override func deleteBackward(_ sender: Any?) {
        if !hasMarkedText(),
           let decision = EditorAutoPairing.decisionForDeleteBackward(
               in: string,
               selectedRange: selectedRange(),
               tracker: &autoPairingTracker
           ) {
            applyAutoPairingDecision(decision)
            return
        }
        if !hasMarkedText() {
            let sel = selectedRange()
            if sel.length > 0 {
                autoPairingTracker.applyEditShift(at: sel.location, deltaUTF16: -sel.length)
            } else if sel.location > 0 {
                autoPairingTracker.applyEditShift(at: sel.location - 1, deltaUTF16: -1)
            }
        }
        super.deleteBackward(sender)
    }

    private func applyAutoPairingDecision(_ decision: AutoPairingDecision) {
        isApplyingAutoPairing = true
        defer { isApplyingAutoPairing = false }
        switch decision {
        case let .replaceText(range, replacement, newSelection):
            guard let storage = textStorage,
                  shouldChangeText(in: range, replacementString: replacement) else {
                return
            }
            storage.replaceCharacters(in: range, with: replacement)
            didChangeText()
            setSelectedRange(newSelection)
        case let .skipOver(newSelection):
            setSelectedRange(newSelection)
        }
    }

    open override func didChangeText() {
        super.didChangeText()
        onTextChanged?(string)
        onContentReplacedOrEdited?()
        if !isUnmarkingText {
            requestLivePreviewPassIfAllowed()
        }
    }

    /// Runs live-preview styling only when IME composition is inactive (`hasMarkedText() == false`).
    public func requestLivePreviewPassIfAllowed() {
        redrawEverything()
        guard !hasMarkedText(), !isApplyingLivePreview else { return }
        isApplyingLivePreview = true
        defer { isApplyingLivePreview = false }
        livePreviewController.applyIfAllowed(to: self)
        tableFootnoteExtension?.syncTableOverlayFrames()
        onLivePreviewPassRequested?(self)
    }

    /// When the text gets shorter, AppKit asks to clear the space below it `textContainerInset.height` too low. Nothing
    /// else erases that strip because the editor has no background, so a slice of the old last line would stay visible.
    private func redrawEverything() {
        needsDisplay = true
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

    open override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(NSText.paste(_:)),
           assetManager != nil,
           Self.pasteboardHasInsertableImage(.general) {
            return true
        }
        return super.validateUserInterfaceItem(item)
    }

    /// Copies list indentation at the depths the editor shows (see `EditorErgonomics.copiedText`).
    open override func writeSelection(to pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        let ranges = selectedRanges.map(\.rangeValue)
        guard type == .string || type.rawValue == "NSStringPboardType", ranges.count == 1, ranges[0].length > 0 else {
            return super.writeSelection(to: pboard, type: type)
        }
        return pboard.setString(EditorErgonomics.copiedText(in: string, range: ranges[0]), forType: type)
    }

    open override func paste(_ sender: Any?) {
        if handlePaste(from: .general) {
            return
        }
        super.paste(sender)
    }

    /// Saves image data or image file URLs from `pasteboard` into `assets/` and inserts `![](assets/<filename>)`.
    /// Returns `false` for plain-text pasteboards so normal text pasting remains intact.
    @discardableResult
    public func handlePaste(from pasteboard: NSPasteboard) -> Bool {
        guard let assetManager else { return false }
        let references = Self.saveImagesFromPasteboard(pasteboard, using: assetManager)
        guard !references.isEmpty else { return false }
        if hasMarkedText() {
            unmarkText()
        }
        return insertMarkdownReferences(references)
    }

    open override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if assetManager != nil, Self.pasteboardHasInsertableImage(sender.draggingPasteboard) {
            return .copy
        }
        return super.draggingEntered(sender)
    }

    open override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        if assetManager != nil, Self.pasteboardHasInsertableImage(sender.draggingPasteboard) {
            return .copy
        }
        return super.draggingUpdated(sender)
    }

    open override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let insertionLocation: Int?
        if window != nil {
            let pointInView = convert(sender.draggingLocation, from: nil)
            insertionLocation = characterIndexForInsertion(at: pointInView)
        } else {
            insertionLocation = nil
        }

        if handleImageDrop(from: sender.draggingPasteboard, at: insertionLocation) {
            return true
        }
        return super.performDragOperation(sender)
    }

    /// Saves dragged image files (or image data) from `pasteboard` into `assets/` and inserts `![](assets/<filename>)`.
    @discardableResult
    public func handleImageDrop(from pasteboard: NSPasteboard, at insertionLocation: Int? = nil) -> Bool {
        guard let assetManager else { return false }
        let references = Self.saveImagesFromPasteboard(pasteboard, using: assetManager)
        guard !references.isEmpty else { return false }
        if hasMarkedText() {
            unmarkText()
        }
        let targetRange = insertionLocation.map { NSRange(location: $0, length: 0) }
        return insertMarkdownReferences(references, at: targetRange)
    }

    private func insertMarkdownReferences(_ references: [String], at targetRange: NSRange? = nil) -> Bool {
        guard !references.isEmpty, let storage = textStorage else { return false }
        let joined = references.joined(separator: "\n")
        let rawRange = targetRange ?? selectedRange()
        let clampedLocation = min(max(0, rawRange.location), storage.length)
        let clampedLength = min(max(0, rawRange.length), storage.length - clampedLocation)
        let replaceRange = NSRange(location: clampedLocation, length: clampedLength)
        guard shouldChangeText(in: replaceRange, replacementString: joined) else {
            return false
        }
        storage.replaceCharacters(in: replaceRange, with: joined)
        didChangeText()
        let caret = clampedLocation + (joined as NSString).length
        setSelectedRange(NSRange(location: caret, length: 0))
        return true
    }

    /// Configures inline image live-preview rendering for local Assets and `https://` URLs.
    public func configureImageLivePreview(
        noteFolderURLProvider: @escaping () -> URL,
        urlSession: URLSession = .shared
    ) {
        livePreviewController.extensions.removeAll { $0 is ImageLivePreviewExtension }

        let imageExtension = ImageLivePreviewExtension(
            noteFolderURLProvider: noteFolderURLProvider,
            availableWidthProvider: { [weak self] in
                guard let self else { return 480 }
                let containerWidth = self.textContainer?.size.width ?? 0
                let effectiveWidth = containerWidth > 120 ? containerWidth : max(120, self.bounds.width - self.textContainerInset.width * 2)
                let padding = (self.textContainer?.lineFragmentPadding ?? 5) * 2
                return max(120, effectiveWidth - padding)
            },
            urlSession: urlSession,
            onRemoteImageLoaded: { [weak self] in
                self?.refreshPreviewAfterAsyncImageLoad()
            }
        )
        imageLivePreviewExtension = imageExtension
        livePreviewController.extensions.append(imageExtension)
        requestLivePreviewPassIfAllowed()
    }

    private func refreshPreviewAfterAsyncImageLoad() {
        guard !hasMarkedText() else { return }
        requestLivePreviewPassIfAllowed()
        if let layoutManager, let textContainer {
            layoutManager.invalidateLayout(forCharacterRange: NSRange(location: 0, length: textStorage?.length ?? 0), actualCharacterRange: nil)
            layoutManager.ensureLayout(for: textContainer)
        }
        needsDisplay = true
    }

    open override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = abs(bounds.width - newSize.width) > 0.5
        super.setFrameSize(newSize)
        if widthChanged, imageLivePreviewExtension != nil {
            requestLivePreviewPassIfAllowed()
        }
    }

    private static let directImagePasteboardTypes: [(type: NSPasteboard.PasteboardType, fileExtension: String)] = [
        (.png, "png"),
        (NSPasteboard.PasteboardType("public.jpeg"), "jpg"),
        (NSPasteboard.PasteboardType("com.compuserve.gif"), "gif"),
        (NSPasteboard.PasteboardType("org.webmproject.webp"), "webp"),
        (NSPasteboard.PasteboardType("public.heic"), "heic")
    ]

    private static func imageFileURLs(from pasteboard: NSPasteboard) -> [URL] {
        guard let urls = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] else {
            return []
        }
        return urls.filter { $0.isFileURL && AssetManager.isSupportedImageExtension($0.pathExtension) }
    }

    private static func pasteboardHasInsertableImage(_ pasteboard: NSPasteboard) -> Bool {
        if !imageFileURLs(from: pasteboard).isEmpty {
            return true
        }
        let types = Set(pasteboard.types ?? [])
        if types.contains(.rtf) && types.contains(.string) {
            return false
        }
        if directImagePasteboardTypes.contains(where: { types.contains($0.type) }) || types.contains(.tiff) {
            return true
        }
        if pasteboard.string(forType: .string) == nil,
           pasteboard.canReadObject(forClasses: [NSImage.self], options: nil) {
            return true
        }
        return false
    }

    private static func saveImagesFromPasteboard(
        _ pasteboard: NSPasteboard,
        using assetManager: AssetManager
    ) -> [String] {
        let fileURLs = imageFileURLs(from: pasteboard)
        if !fileURLs.isEmpty {
            return fileURLs.compactMap { try? assetManager.saveImageFile(at: $0) }
        }

        let types = Set(pasteboard.types ?? [])
        // Rich text copied from word processors often carries an extra bitmap snapshot alongside text; keep text paste intact.
        if types.contains(.rtf) && types.contains(.string) {
            return []
        }

        for candidate in directImagePasteboardTypes where types.contains(candidate.type) {
            if let data = pasteboard.data(forType: candidate.type),
               !data.isEmpty,
               let ref = try? assetManager.saveImageData(data, fileExtension: candidate.fileExtension) {
                return [ref]
            }
        }

        if types.contains(.tiff),
           let tiffData = pasteboard.data(forType: .tiff),
           let image = NSImage(data: tiffData),
           let ref = try? assetManager.saveImage(image) {
            return [ref]
        }

        if pasteboard.string(forType: .string) == nil,
           let images = pasteboard.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage],
           !images.isEmpty {
            return images.compactMap { try? assetManager.saveImage($0) }
        }

        return []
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

    // MARK: Formatting shortcuts

    @objc public func toggleMarkdownBold(_ sender: Any?) {
        toggleMarkdown(.bold)
    }

    @objc public func toggleMarkdownItalic(_ sender: Any?) {
        toggleMarkdown(.italic)
    }

    @objc public func toggleMarkdownStrikethrough(_ sender: Any?) {
        toggleMarkdown(.strikethrough)
    }

    @objc public func toggleMarkdownInlineCode(_ sender: Any?) {
        toggleMarkdown(.inlineCode)
    }

    @objc public func insertMarkdownLink(_ sender: Any?) {
        insertMarkdownLink(clipboardURL: { NSPasteboard.general.string(forType: .string) })
    }

    func insertMarkdownLink(clipboardURL: () -> String?) {
        commitMarkedTextIfNeeded()
        applyFormatting(MarkdownFormatting.link(in: string, selectedRange: selectedRange(), clipboardURL: clipboardURL))
    }

    private func toggleMarkdown(_ kind: MarkdownFormatting.Kind) {
        commitMarkedTextIfNeeded()
        applyFormatting(MarkdownFormatting.toggle(kind, in: string, selectedRange: selectedRange()))
    }

    private func applyFormatting(_ action: EditorErgonomics.EditAction?) {
        guard let action else { return }
        if action.replaceRange.length == 0, action.replacement.isEmpty {
            setSelectedRange(action.newSelection)
        } else {
            // Keep the formatting its own undo step, apart from the typing around it.
            breakUndoCoalescing()
            autoPairingTracker.reset()
            guard applyErgonomicsAction(action) else { return }
            breakUndoCoalescing()
        }
        scrollRangeToVisible(selectedRange())
    }

    /// Puts the caret at the end of the heading's line and scrolls the heading to the top of the editor.
    func jump(to heading: HeadingOutline.Item) {
        guard let storage = textStorage, NSMaxRange(heading.lineRange) <= storage.length else { return }
        setSelectedRange(NSRange(location: NSMaxRange(heading.lineRange), length: 0))
        guard let layoutManager, let textContainer, let clipView = enclosingScrollView?.contentView else { return }
        // Moving the caret restyles lines, so measure only now.
        layoutManager.ensureLayout(for: textContainer)
        let glyph = layoutManager.glyphIndexForCharacter(at: heading.lineRange.location)
        let line = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        var visible = clipView.bounds
        visible.origin.y = line.minY + textContainerOrigin.y
        clipView.scroll(to: clipView.constrainBoundsRect(visible).origin)
        enclosingScrollView?.reflectScrolledClipView(clipView)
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

    /// `NSTextView` shows the text cursor all over itself, even where a checkbox, an image or another view lies on top.
    open override func cursorUpdate(with event: NSEvent) {
        guard let panel = window as? NoteEditorPanel else { return super.cursorUpdate(with: event) }
        panel.cursor(at: event.locationInWindow)?.set()
    }

    /// The cursor for what a click at `windowPoint` does: follow a link, press something, or place the caret.
    func cursor(at windowPoint: NSPoint) -> NSCursor {
        guard let storage = textStorage, let index = interactionCharacterIndex(atWindowPoint: windowPoint) else {
            return .iBeam
        }
        func has(_ key: NSAttributedString.Key) -> Bool {
            storage.attribute(key, at: index, effectiveRange: nil) != nil
        }
        if has(.jotCheckbox) || has(.jotImage) { return .arrow }
        // A link being edited has no `.link`: clicking it places the caret.
        if has(.link) || has(.jotFootnoteReference) { return .pointingHand }
        return .iBeam
    }

    public func interactionCharacterIndex(forMouseEvent event: NSEvent) -> Int? {
        interactionCharacterIndex(atWindowPoint: event.locationInWindow)
    }

    private func interactionCharacterIndex(atWindowPoint windowPoint: NSPoint) -> Int? {
        guard let layoutManager, let textContainer, let storage = textStorage, storage.length > 0 else {
            return nil
        }
        layoutManager.ensureLayout(for: textContainer)
        let viewPoint = convert(windowPoint, from: nil)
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

        // Check rendered inline image hit on the line containing `charIndex` using shared layout geometry
        if let previewLayoutManager = layoutManager as? LivePreviewLayoutManager {
            var matchedImageChar: Int?
            storage.enumerateAttribute(.jotImage, in: lineRange, options: []) { value, range, stop in
                if let meta = value as? JotImageMetadata,
                   let imageRect = previewLayoutManager.imageContainerRect(for: meta),
                   imageRect.contains(containerPoint) {
                    matchedImageChar = range.location
                    stop.pointee = true
                }
            }
            if let matchedImageChar {
                return matchedImageChar
            }
        }

        // For links, footnotes, tables, and math, require the click to land on or right next to an interactive glyph rect
        let isInteractiveGlyph = storage.attribute(.jotLinkURL, at: charIndex, effectiveRange: nil) != nil
            || storage.attribute(.jotFootnoteReference, at: charIndex, effectiveRange: nil) != nil
            || storage.attribute(.jotTable, at: charIndex, effectiveRange: nil) != nil
            || storage.attribute(.jotMathExpression, at: charIndex, effectiveRange: nil) != nil
        guard isInteractiveGlyph else {
            return nil
        }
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
        let newFont = EditorFonts.body(size: clamped)
        font = newFont
        livePreviewController.baseFontSize = clamped
        redrawEverything()

        if !hasMarkedText(), !isApplyingLivePreview, let storage = textStorage, storage.length > 0 {
            isApplyingLivePreview = true
            defer { isApplyingLivePreview = false }
            livePreviewController.applyIfAllowed(to: self)
            tableFootnoteExtension?.syncTableOverlayFrames()
        }

        var attributes = typingAttributes
        attributes[.font] = newFont
        attributes[.foregroundColor] = currentTheme.palette.text
        typingAttributes = attributes
    }

    /// Switches body/code font families and restyles without mutating backing Markdown.
    public func applyEditorFonts(_ fonts: EditorFontSelection) {
        EditorFonts.selection = fonts
        applyEditorFontSize(livePreviewController.baseFontSize)
    }

    /// Applies `theme` to editor colors, caret, selection, layout manager, and live preview without mutating backing Markdown.
    public func applyTheme(_ theme: AppTheme) {
        currentTheme = theme
        let palette = theme.palette
        livePreviewController.theme = theme
        (layoutManager as? LivePreviewLayoutManager)?.theme = theme

        textColor = palette.text
        insertionPointColor = palette.insertionPoint
        if palette.usesVibrancyBackground {
            selectedTextAttributes = [.backgroundColor: NSColor.selectedTextBackgroundColor]
        } else {
            selectedTextAttributes = [
                .backgroundColor: palette.selectionBackground,
                .foregroundColor: palette.text
            ]
        }

        // Without this AppKit draws every link in its own blue, whatever color the text has.
        linkTextAttributes = [
            .foregroundColor: palette.link,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .cursor: NSCursor.pointingHand
        ]

        // AppKit's default marked-text style is system `textColor` on a yellow box, which renders
        // in-progress Hangul composition nearly invisible (white-on-yellow under dark appearances).
        markedTextAttributes = [
            .foregroundColor: palette.text,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .underlineColor: palette.accent
        ]

        var attributes = typingAttributes
        attributes[.font] = font ?? EditorFonts.body(size: livePreviewController.baseFontSize)
        attributes[.foregroundColor] = palette.text
        typingAttributes = attributes

        requestLivePreviewPassIfAllowed()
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
        markedTextAttributes = [
            .foregroundColor: NSColor.textColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .underlineColor: NSColor.controlAccentColor
        ]
        textContainerInset = NSSize(width: 16, height: 14)
        registerForDraggedTypes([
            .fileURL,
            .png,
            .tiff,
            NSPasteboard.PasteboardType("public.jpeg"),
            NSPasteboard.PasteboardType("com.compuserve.gif"),
            NSPasteboard.PasteboardType("org.webmproject.webp"),
            NSPasteboard.PasteboardType("public.heic")
        ])
        let tableFootnote = GFMTableFootnoteExtension(editorView: self)
        tableFootnoteExtension = tableFootnote
        if !livePreviewController.extensions.contains(where: { $0 is GFMTableFootnoteExtension }) {
            livePreviewController.extensions.append(tableFootnote)
        }
        applyEditorFontSize(PreferencesDefaults.editorFontSize)
    }
}
