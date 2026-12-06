import AppKit

/// Applies Obsidian-style inline live preview attributes to `NSTextStorage` while keeping `string` pure Markdown.
@MainActor
public final class LivePreviewStyler {
    public static let hiddenFont = NSFont.systemFont(ofSize: 0.01)
    private static let headingScales: [Int: (scale: CGFloat, weight: NSFont.Weight)] = [
        1: (1.65, .bold),
        2: (1.40, .bold),
        3: (1.22, .semibold),
        4: (1.12, .semibold),
        5: (1.05, .medium),
        6: (1.00, .medium)
    ]

    public func apply(
        to textStorage: NSTextStorage,
        note: ParsedMarkdownNote,
        activeRange: NSRange,
        baseFontSize: CGFloat,
        theme: AppTheme = .system,
        extensions: [LivePreviewExtension] = []
    ) {
        let fullRange = NSRange(location: 0, length: textStorage.length)
        guard fullRange.length > 0 else { return }

        let palette = theme.palette
        let baseFont = NSFont.systemFont(ofSize: baseFontSize)
        let defaultParagraphStyle = NSParagraphStyle.default

        textStorage.beginEditing()
        defer { textStorage.endEditing() }

        resetBaseAttributes(in: textStorage, range: fullRange, baseFont: baseFont, textColor: palette.text, paragraphStyle: defaultParagraphStyle)

        for heading in note.headings where !Self.isRangeActive(heading.lineRange, activeRange: activeRange) {
            applyHeading(heading, to: textStorage, baseFontSize: baseFontSize, palette: palette)
        }

        for block in note.fencedCodeBlocks {
            let active = Self.isRangeActive(block.fullRange, activeRange: activeRange)
            applyFencedCodeBlock(block, isActive: active, to: textStorage, baseFontSize: baseFontSize, palette: palette)
        }

        for hr in note.horizontalRules where !Self.isRangeActive(hr.lineRange, activeRange: activeRange) {
            applyHorizontalRule(hr, to: textStorage, baseFontSize: baseFontSize)
        }

        for quote in note.blockquotes where !Self.isRangeActive(quote.lineRange, activeRange: activeRange) {
            applyBlockquote(quote, to: textStorage, palette: palette)
        }

        for item in note.listItems where !Self.isRangeActive(item.lineRange, activeRange: activeRange) {
            applyListItem(item, to: textStorage, palette: palette)
        }

        for span in note.inlineSpans where !Self.isRangeActive(span.fullRange, activeRange: activeRange) {
            applyInlineSpan(span, to: textStorage, palette: palette)
        }

        for link in note.links {
            let active = Self.isRangeActive(link.fullRange, activeRange: activeRange)
            applyLink(link, isActive: active, to: textStorage, palette: palette)
        }

        for ext in extensions {
            ext.updateTheme(theme)
            ext.applyAdditionalPreview(
                to: textStorage,
                note: note,
                activeRange: activeRange,
                baseFontSize: baseFontSize
            )
        }
    }

    private func resetBaseAttributes(
        in textStorage: NSTextStorage,
        range: NSRange,
        baseFont: NSFont,
        textColor: NSColor,
        paragraphStyle: NSParagraphStyle
    ) {
        textStorage.setAttributes(
            [
                .font: baseFont,
                .foregroundColor: textColor,
                .paragraphStyle: paragraphStyle
            ],
            range: range
        )
    }

    private func applyHeading(
        _ heading: ParsedMarkdownNote.Heading,
        to textStorage: NSTextStorage,
        baseFontSize: CGFloat,
        palette: ThemePalette
    ) {
        Self.hideSyntax(in: heading.markerRange, of: textStorage)

        let spec = Self.headingScales[heading.level] ?? (1.0, .semibold)
        let headingFont = NSFont.systemFont(ofSize: (baseFontSize * spec.scale).rounded(), weight: spec.weight)
        let contentColor: NSColor = heading.level == 6 ? palette.secondaryText : palette.heading

        if heading.contentRange.length > 0 {
            textStorage.addAttributes(
                [
                    .font: headingFont,
                    .foregroundColor: contentColor
                ],
                range: heading.contentRange
            )
        }
    }

    private func applyFencedCodeBlock(
        _ block: ParsedMarkdownNote.FencedCodeBlock,
        isActive: Bool,
        to textStorage: NSTextStorage,
        baseFontSize: CGFloat,
        palette: ThemePalette
    ) {
        let monoSize = max(10, (baseFontSize * 0.93).rounded())
        let monoFont = NSFont.monospacedSystemFont(ofSize: monoSize, weight: .regular)

        if isActive {
            textStorage.addAttributes(
                [
                    .font: monoFont,
                    .foregroundColor: palette.text,
                    .backgroundColor: palette.codeBlockBackground,
                    .jotCodeBackground: true
                ],
                range: block.openFenceRange
            )
            if let closeFence = block.closeFenceRange {
                textStorage.addAttributes(
                    [
                        .font: monoFont,
                        .foregroundColor: palette.text,
                        .backgroundColor: palette.codeBlockBackground,
                        .jotCodeBackground: true
                    ],
                    range: closeFence
                )
            }
        } else {
            Self.hideSyntax(in: block.openFenceRange, of: textStorage)
            if let closeFence = block.closeFenceRange {
                Self.hideSyntax(in: closeFence, of: textStorage)
            }
        }

        for contentLine in block.contentLineRanges where contentLine.length > 0 {
            textStorage.addAttributes(
                [
                    .font: monoFont,
                    .foregroundColor: palette.text,
                    .backgroundColor: palette.codeBlockBackground,
                    .jotCodeBackground: true
                ],
                range: contentLine
            )
        }

        let tokens = CodeSyntaxHighlighter.highlight(text: textStorage.string, block: block)
        for token in tokens where NSMaxRange(token.range) <= textStorage.length {
            let tokenColor = CodeSyntaxHighlighter.color(for: token.kind, in: palette)
            textStorage.addAttribute(.foregroundColor, value: tokenColor, range: token.range)
            if token.kind == .comment {
                let italicMono = NSFontManager.shared.convert(monoFont, toHaveTrait: .italicFontMask)
                textStorage.addAttribute(.font, value: italicMono, range: token.range)
            }
        }
    }

    private func applyHorizontalRule(
        _ hr: ParsedMarkdownNote.HorizontalRule,
        to textStorage: NSTextStorage,
        baseFontSize: CGFloat
    ) {
        Self.hideSyntax(in: hr.lineRange, of: textStorage)
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = (baseFontSize * 1.35).rounded()
        textStorage.addAttributes(
            [
                .jotHorizontalRule: true,
                .paragraphStyle: style
            ],
            range: hr.lineRange
        )
    }

    private func applyBlockquote(
        _ quote: ParsedMarkdownNote.BlockquoteLine,
        to textStorage: NSTextStorage,
        palette: ThemePalette
    ) {
        Self.hideSyntax(in: quote.markerRange, of: textStorage)
        let indent = CGFloat(quote.depth) * 14
        let style = NSMutableParagraphStyle()
        style.firstLineHeadIndent = indent
        style.headIndent = indent

        textStorage.addAttributes(
            [
                .paragraphStyle: style,
                .jotBlockquoteDepth: quote.depth
            ],
            range: quote.lineRange
        )
        if quote.contentRange.length > 0 {
            textStorage.addAttribute(.foregroundColor, value: palette.secondaryText, range: quote.contentRange)
        }
    }

    private func applyListItem(
        _ item: ParsedMarkdownNote.ListItem,
        to textStorage: NSTextStorage,
        palette: ThemePalette
    ) {
        let baseIndent = CGFloat(item.indentColumns) * 8 + 4
        let style = NSMutableParagraphStyle()
        style.firstLineHeadIndent = baseIndent
        style.headIndent = baseIndent + 18

        textStorage.addAttribute(.paragraphStyle, value: style, range: item.lineRange)

        switch item.kind {
        case .unordered:
            Self.hideSyntax(in: item.glyphRange, of: textStorage)
            textStorage.addAttribute(.jotBullet, value: true, range: item.glyphRange)
        case .ordered:
            textStorage.addAttribute(.foregroundColor, value: palette.secondaryText, range: item.markerRange)
        case let .checkbox(checked, boxRange):
            Self.hideSyntax(in: item.glyphRange, of: textStorage)
            let metadata = JotCheckboxMetadata(isChecked: checked, boxRange: boxRange, lineRange: item.lineRange)
            textStorage.addAttribute(.jotCheckbox, value: metadata, range: item.markerRange)
            if checked, item.contentRange.length > 0 {
                textStorage.addAttributes(
                    [
                        .foregroundColor: palette.secondaryText,
                        .strikethroughStyle: NSUnderlineStyle.single.rawValue
                    ],
                    range: item.contentRange
                )
            }
        }
    }

    private func applyLink(
        _ link: ParsedMarkdownNote.LinkSpan,
        isActive: Bool,
        to textStorage: NSTextStorage,
        palette: ThemePalette
    ) {
        if let url = link.url {
            textStorage.addAttribute(.jotLinkURL, value: url, range: link.fullRange)
        }
        guard !isActive else { return }

        Self.hideSyntax(in: link.openBracketRange, of: textStorage)
        Self.hideSyntax(in: link.closeAndURLRange, of: textStorage)

        guard link.textRange.length > 0 else { return }
        var attributes: [NSAttributedString.Key: Any] = [
            .foregroundColor: palette.link,
            .underlineStyle: NSUnderlineStyle.single.rawValue
        ]
        if let url = link.url {
            attributes[.link] = url
        }
        textStorage.addAttributes(attributes, range: link.textRange)
    }

    private func applyInlineSpan(
        _ span: ParsedMarkdownNote.InlineSpan,
        to textStorage: NSTextStorage,
        palette: ThemePalette
    ) {
        Self.hideSyntax(in: span.openMarkerRange, of: textStorage)
        Self.hideSyntax(in: span.closeMarkerRange, of: textStorage)

        guard span.contentRange.length > 0 else { return }
        switch span.kind {
        case .bold:
            addFontTrait(.boldFontMask, in: span.contentRange, of: textStorage)
        case .italic:
            addFontTrait(.italicFontMask, in: span.contentRange, of: textStorage)
        case .strikethrough:
            textStorage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: span.contentRange)
        case .inlineCode:
            applyInlineCodeStyle(in: span.contentRange, of: textStorage, palette: palette)
        }
    }

    private func addFontTrait(_ trait: NSFontTraitMask, in range: NSRange, of textStorage: NSTextStorage) {
        textStorage.enumerateAttribute(.font, in: range, options: []) { value, subrange, _ in
            guard let existingFont = value as? NSFont else { return }
            let converted = NSFontManager.shared.convert(existingFont, toHaveTrait: trait)
            textStorage.addAttribute(.font, value: converted, range: subrange)
        }
    }

    private func applyInlineCodeStyle(in range: NSRange, of textStorage: NSTextStorage, palette: ThemePalette) {
        textStorage.enumerateAttribute(.font, in: range, options: []) { value, subrange, _ in
            let currentSize = (value as? NSFont)?.pointSize ?? PreferencesDefaults.editorFontSize
            let monoSize = max(10, (currentSize * 0.93).rounded())
            let monoFont = NSFont.monospacedSystemFont(ofSize: monoSize, weight: .regular)
            textStorage.addAttributes(
                [
                    .font: monoFont,
                    .foregroundColor: palette.inlineCodeText,
                    .backgroundColor: palette.inlineCodeBackground,
                    .jotCodeBackground: true
                ],
                range: subrange
            )
        }
    }

    /// Collapses Markdown syntax tokens visually while keeping `textStorage.string` untouched.
    public static func hideSyntax(in range: NSRange, of textStorage: NSTextStorage) {
        guard range.length > 0 else { return }
        textStorage.addAttributes(
            [
                .font: hiddenFont,
                .foregroundColor: NSColor.clear,
                .jotSyntaxHidden: true
            ],
            range: range
        )
    }

    /// Returns `true` when `targetRange` contains or intersects the active cursor/selection range.
    public static func isRangeActive(_ targetRange: NSRange, activeRange: NSRange) -> Bool {
        if activeRange.length == 0 {
            return NSLocationInRange(activeRange.location, targetRange)
                || activeRange.location == NSMaxRange(targetRange)
        }
        if targetRange.length == 0 {
            return NSLocationInRange(targetRange.location, activeRange)
        }
        return NSIntersectionRange(targetRange, activeRange).length > 0
    }

    /// Invalidates glyph generation and layout for `range` across all attached layout managers.
    public static func invalidateLayout(in textStorage: NSTextStorage, range: NSRange) {
        for layoutManager in textStorage.layoutManagers {
            layoutManager.invalidateGlyphs(forCharacterRange: range, changeInLength: 0, actualCharacterRange: nil)
            layoutManager.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
        }
    }
}

/// Coordinates live-preview parsing, styling, IME guarding, and interactive click/command handlers for `NoteEditorView`.
@MainActor
public final class LivePreviewController {
    public var baseFontSize: CGFloat
    public var theme: AppTheme = .system
    public var extensions: [LivePreviewExtension] = []
    public var urlOpener: (URL) -> Bool

    private let styler = LivePreviewStyler()
    public private(set) var latestParsedNote = ParsedMarkdownNote(text: "", lines: [], headings: [])
    public private(set) var latestActiveRange = NSRange(location: 0, length: 0)

    public init(
        baseFontSize: CGFloat = PreferencesDefaults.editorFontSize,
        theme: AppTheme = .system,
        urlOpener: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) }
    ) {
        self.baseFontSize = baseFontSize
        self.theme = theme
        self.urlOpener = urlOpener
    }

    public func applyIfAllowed(to textView: NSTextView) {
        guard !textView.hasMarkedText(), let textStorage = textView.textStorage else { return }
        let note = MarkdownNoteParser.parse(textStorage.string)
        let active = MarkdownNoteParser.activeRange(for: textView.selectedRange(), in: note)
        latestParsedNote = note
        latestActiveRange = active

        styler.apply(
            to: textStorage,
            note: note,
            activeRange: active,
            baseFontSize: baseFontSize,
            theme: theme,
            extensions: extensions
        )
    }

    /// Handles clicks on inactive checkboxes, inactive links (single click), and active links (`Cmd+Click`).
    public func handleInteractionClick(
        at characterIndex: Int,
        modifierFlags: NSEvent.ModifierFlags,
        in textView: NSTextView
    ) -> Bool {
        guard let textStorage = textView.textStorage,
              characterIndex >= 0,
              characterIndex < textStorage.length else {
            return false
        }

        if let checkbox = textStorage.attribute(.jotCheckbox, at: characterIndex, effectiveRange: nil) as? JotCheckboxMetadata {
            return toggleCheckbox(boxRange: checkbox.boxRange, in: textView, preserveSelection: true)
        }

        if let imageMeta = textStorage.attribute(.jotImage, at: characterIndex, effectiveRange: nil) as? JotImageMetadata {
            guard !textView.hasMarkedText() else { return false }
            let targetLocation = min(NSMaxRange(imageMeta.fullRange), textStorage.length)
            textView.setSelectedRange(NSRange(location: targetLocation, length: 0))
            return true
        }

        if let tableMeta = textStorage.attribute(.jotTable, at: characterIndex, effectiveRange: nil) as? JotTableMetadata {
            guard !textView.hasMarkedText() else { return false }
            let targetLoc = tableMeta.table.headerCells.first?.trimmedRange.location ?? tableMeta.table.fullRange.location
            let safeLoc = min(max(0, targetLoc), textStorage.length)
            textView.setSelectedRange(NSRange(location: safeLoc, length: 0))
            return true
        }

        if let footnoteRef = textStorage.attribute(.jotFootnoteReference, at: characterIndex, effectiveRange: nil) as? JotFootnoteReferenceMetadata {
            guard !textView.hasMarkedText() else { return false }
            let note = MarkdownNoteParser.parse(textStorage.string)
            let tables = GFMTableParser.parse(in: note)
            let (_, definitions) = GFMFootnoteParser.parse(in: note, tables: tables)
            guard let target = definitions.first(where: { $0.id == footnoteRef.id }) else {
                return false
            }
            let targetLoc = min(max(0, target.contentRange.location), textStorage.length)
            textView.setSelectedRange(NSRange(location: targetLoc, length: 0))
            textView.scrollRangeToVisible(target.lineRange)
            return true
        }

        if let url = textStorage.attribute(.jotLinkURL, at: characterIndex, effectiveRange: nil) as? URL {
            let isInactiveLink = textStorage.attribute(.link, at: characterIndex, effectiveRange: nil) != nil
            if isInactiveLink || modifierFlags.contains(.command) {
                return urlOpener(url)
            }
        }

        if let math = textStorage.attribute(.jotMathExpression, at: characterIndex, effectiveRange: nil) as? JotMathExpressionAttribute {
            guard !textView.hasMarkedText() else { return false }
            let target = min(max(0, math.span.contentRange.location), textStorage.length)
            textView.setSelectedRange(NSRange(location: target, length: 0))
            return true
        }
        return false
    }

    /// Toggles the task checkbox (`[ ]` <-> `[x]`) on the current cursor line (for `Cmd+Enter`).
    @discardableResult
    public func toggleCheckboxOnCurrentLine(in textView: NSTextView) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        let note = MarkdownNoteParser.parse(textView.string)
        let caret = textView.selectedRange().location

        for item in note.listItems {
            let onLine = NSLocationInRange(caret, item.lineRange) || caret == NSMaxRange(item.lineRange)
            guard onLine, case let .checkbox(_, boxRange) = item.kind else { continue }
            return toggleCheckbox(boxRange: boxRange, in: textView, preserveSelection: true)
        }
        return false
    }

    private func toggleCheckbox(boxRange: NSRange, in textView: NSTextView, preserveSelection: Bool) -> Bool {
        guard !textView.hasMarkedText(), let textStorage = textView.textStorage else { return false }
        let charRange = NSRange(location: boxRange.location + 1, length: 1)
        guard NSMaxRange(charRange) <= textStorage.length else { return false }

        let nsText = textStorage.string as NSString
        let currentChar = nsText.substring(with: charRange)
        let replacement = (currentChar == "x" || currentChar == "X") ? " " : "x"

        let savedSelection = textView.selectedRange()
        guard textView.shouldChangeText(in: charRange, replacementString: replacement) else {
            return false
        }
        textStorage.replaceCharacters(in: charRange, with: replacement)
        textView.didChangeText()

        if preserveSelection {
            let maxLen = (textView.string as NSString).length
            let clamped = NSRange(
                location: min(savedSelection.location, maxLen),
                length: min(savedSelection.length, max(0, maxLen - min(savedSelection.location, maxLen)))
            )
            textView.setSelectedRange(clamped)
        }
        return true
    }
}
