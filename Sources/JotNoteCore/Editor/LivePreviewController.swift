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
        extensions: [LivePreviewExtension] = [],
        selectionRange: NSRange? = nil
    ) {
        let fullRange = NSRange(location: 0, length: textStorage.length)
        guard fullRange.length > 0 else { return }

        let palette = theme.palette
        // Inline spans and links reveal their syntax only when the caret/selection touches the span itself
        // (Obsidian-style); block markers (headings, lists, quotes) still reveal per active line.
        let caretRange = selectionRange ?? activeRange
        let baseFont = EditorFonts.body(size: baseFontSize)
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

        for item in note.listItems {
            if Self.isRangeActive(item.lineRange, activeRange: activeRange) {
                alignActiveListItem(item, to: textStorage)
            } else {
                applyListItem(item, to: textStorage, palette: palette)
            }
        }
        applyIndentGuides(note.listItems, activeRange: activeRange, to: textStorage)
        alignListContinuationLines(of: note, in: textStorage)

        for span in note.inlineSpans where !Self.isRangeActive(span.fullRange, activeRange: caretRange) {
            applyInlineSpan(span, to: textStorage, palette: palette)
        }

        for link in note.links {
            let active = Self.isRangeActive(link.fullRange, activeRange: caretRange)
            applyLink(link, isActive: active, to: textStorage, palette: palette)
        }

        for ext in extensions {
            ext.updateTheme(theme)
            ext.updateCaretRange(caretRange)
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
        let headingFont = EditorFonts.body(size: (baseFontSize * spec.scale).rounded(), weight: spec.weight)
        let contentColor = palette.headingColor(level: heading.level)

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

    /// Horizontal inset of code text inside the drawn code-block box.
    public static let codeBlockHorizontalPadding: CGFloat = 10
    /// Height of a collapsed (inactive, hidden) fence line, acting as the box's top/bottom padding.
    public static let collapsedFenceLineHeight: CGFloat = 6

    public static func codeBlockLabelFont(baseFontSize: CGFloat) -> NSFont {
        EditorFonts.code(size: max(9, (baseFontSize * 0.72).rounded()), weight: .medium)
    }

    private func applyFencedCodeBlock(
        _ block: ParsedMarkdownNote.FencedCodeBlock,
        isActive: Bool,
        to textStorage: NSTextStorage,
        baseFontSize: CGFloat,
        palette: ThemePalette
    ) {
        let monoSize = max(10, (baseFontSize * 0.93).rounded())
        let monoFont = EditorFonts.code(size: monoSize, weight: .regular)
        let nsText = textStorage.string as NSString
        let paragraphSpan = nsText.lineRange(for: block.fullRange)
        let language = block.language.flatMap { $0.isEmpty ? nil : $0 }

        let pad = Self.codeBlockHorizontalPadding
        let boxStyle = NSMutableParagraphStyle()
        boxStyle.firstLineHeadIndent = pad
        boxStyle.headIndent = pad
        boxStyle.tailIndent = -pad

        textStorage.addAttributes(
            [
                .paragraphStyle: boxStyle,
                .jotCodeBlock: JotCodeBlockMetadata(
                    fullRange: paragraphSpan,
                    openFenceRange: block.openFenceRange,
                    language: language,
                    isActive: isActive
                )
            ],
            range: paragraphSpan
        )

        let fenceLines = [block.openFenceRange] + (block.closeFenceRange.map { [$0] } ?? [])
        if isActive {
            for fence in fenceLines where fence.length > 0 {
                textStorage.addAttributes(
                    [.font: monoFont, .foregroundColor: palette.codeFence],
                    range: fence
                )
            }
        } else {
            for (index, fence) in fenceLines.enumerated() {
                Self.hideSyntax(in: fence, of: textStorage)
                let collapsed = NSMutableParagraphStyle()
                collapsed.setParagraphStyle(boxStyle)
                let height: CGFloat
                if index == 0, language != nil {
                    let labelFont = Self.codeBlockLabelFont(baseFontSize: baseFontSize)
                    height = (labelFont.ascender - labelFont.descender + 8).rounded()
                } else {
                    height = Self.collapsedFenceLineHeight
                }
                collapsed.minimumLineHeight = height
                collapsed.maximumLineHeight = height
                let fenceParagraph = nsText.lineRange(for: NSRange(location: fence.location, length: 0))
                textStorage.addAttribute(.paragraphStyle, value: collapsed, range: fenceParagraph)
            }
        }

        for contentLine in block.contentLineRanges where contentLine.length > 0 {
            textStorage.addAttributes(
                [.font: monoFont, .foregroundColor: palette.text],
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
        let baseIndent = Self.listIndent(columns: item.indentColumns)
        let style = NSMutableParagraphStyle()
        style.firstLineHeadIndent = baseIndent
        // Indent comes from the paragraph style; collapse the raw leading whitespace so it doesn't add on top.
        let leading = NSRange(location: item.lineRange.location, length: item.markerRange.location - item.lineRange.location)
        Self.hideSyntax(in: leading, of: textStorage)
        Self.fixTabWidths(in: leading, width: 0, of: textStorage)
        Self.fixTabWidths(in: item.markerRange, width: Self.spaceWidth(at: item.markerRange.location, in: textStorage), of: textStorage)
        style.headIndent = baseIndent + Self.contentOffset(of: item, in: textStorage)

        textStorage.addAttribute(.paragraphStyle, value: style, range: item.lineRange)

        switch item.kind {
        case .unordered:
            Self.hideSyntax(in: item.glyphRange, of: textStorage)
            textStorage.addAttribute(.jotBullet, value: true, range: item.glyphRange)
            reserveMarkerSpace(after: item, contentOffset: Self.bulletContentOffset, in: textStorage)
        case .ordered:
            textStorage.addAttribute(.foregroundColor, value: palette.secondaryText, range: item.markerRange)
        case let .checkbox(checked, boxRange):
            Self.hideSyntax(in: item.glyphRange, of: textStorage)
            reserveMarkerSpace(after: item, contentOffset: Self.checkboxContentOffset, in: textStorage)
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

    /// Distance from a list item's indent to its content for bullets / checkboxes drawn by `LivePreviewLayoutManager`.
    public static let bulletContentOffset: CGFloat = 18
    public static let checkboxContentOffset: CGFloat = 20

    /// Distance from a list item's indent to its wrapped lines and to the text lines indented under it.
    private static func contentOffset(of item: ParsedMarkdownNote.ListItem, in textStorage: NSTextStorage) -> CGFloat {
        switch item.kind {
        case .unordered:
            return bulletContentOffset
        case .checkbox:
            return checkboxContentOffset
        case .ordered:
            // The number is drawn as typed, so a long one pushes its content further right.
            let font = (textStorage.attribute(.font, at: item.glyphRange.location, effectiveRange: nil) as? NSFont)
                ?? EditorFonts.body(size: PreferencesDefaults.editorFontSize)
            let number = (textStorage.string as NSString).substring(with: item.glyphRange) + " "
            return max(bulletContentOffset, (number as NSString).size(withAttributes: [.font: font]).width)
        }
    }

    /// The hidden marker collapses to ~0 width, so kern its last glyph to push content clear of the drawn bullet/checkbox.
    private func reserveMarkerSpace(after item: ParsedMarkdownNote.ListItem, contentOffset: CGFloat, in textStorage: NSTextStorage) {
        guard item.glyphRange.length > 0 else { return }
        let lastMarkerChar = NSRange(location: NSMaxRange(item.glyphRange) - 1, length: 1)
        var separatorWidth: CGFloat = 0
        let separatorStart = NSMaxRange(item.glyphRange)
        if separatorStart < NSMaxRange(item.markerRange), separatorStart < textStorage.length {
            let font = (textStorage.attribute(.font, at: separatorStart, effectiveRange: nil) as? NSFont)
                ?? EditorFonts.body(size: PreferencesDefaults.editorFontSize)
            // A tab separator is drawn as one space (see `fixTabWidths`).
            let separator = (textStorage.string as NSString).substring(with: NSRange(location: separatorStart, length: 1))
            separatorWidth = ((separator == "\t" ? " " : separator) as NSString).size(withAttributes: [.font: font]).width
        }
        textStorage.addAttribute(.kern, value: max(0, contentOffset - separatorWidth), range: lastMarkerChar)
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
            applyEmphasisColor(palette.bold, in: span.contentRange, of: textStorage, palette: palette)
        case .italic:
            ItalicStyle.apply(to: textStorage, in: span.contentRange)
            applyEmphasisColor(palette.italic, in: span.contentRange, of: textStorage, palette: palette)
        case .strikethrough:
            textStorage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: span.contentRange)
        case .inlineCode:
            applyInlineCodeStyle(in: span.contentRange, of: textStorage, palette: palette)
            // Hidden backticks collapse to ~0 width; kern to leave room for the rounded background's padding.
            let pad = Self.inlineCodeHorizontalPadding
            if span.openMarkerRange.length > 0 {
                textStorage.addAttribute(.kern, value: pad, range: NSRange(location: NSMaxRange(span.openMarkerRange) - 1, length: 1))
            }
            textStorage.addAttribute(.kern, value: pad, range: NSRange(location: NSMaxRange(span.contentRange) - 1, length: 1))
        }
    }

    /// Tints emphasis only where text still has the body color, so headings, links and quotes keep their own color.
    private func applyEmphasisColor(_ color: NSColor, in range: NSRange, of textStorage: NSTextStorage, palette: ThemePalette) {
        textStorage.enumerateAttribute(.foregroundColor, in: range, options: []) { value, subrange, _ in
            guard let current = value as? NSColor, current == palette.text else { return }
            textStorage.addAttribute(.foregroundColor, value: color, range: subrange)
        }
    }

    private func addFontTrait(_ trait: NSFontTraitMask, in range: NSRange, of textStorage: NSTextStorage) {
        textStorage.enumerateAttribute(.font, in: range, options: []) { value, subrange, _ in
            guard let existingFont = value as? NSFont else { return }
            let converted = NSFontManager.shared.convert(existingFont, toHaveTrait: trait)
            textStorage.addAttribute(.font, value: converted, range: subrange)
        }
    }

    /// Horizontal padding inside the rounded inline-code background drawn by `LivePreviewLayoutManager`.
    public static let inlineCodeHorizontalPadding: CGFloat = 3

    /// Marks nested list lines with the positions of their ancestors' markers so the layout manager can draw guides.
    /// Inactive lines use rendered indents; the active (raw) line anchors guides to its leading whitespace characters.
    private func applyIndentGuides(
        _ items: [ParsedMarkdownNote.ListItem],
        activeRange: NSRange,
        to textStorage: NSTextStorage
    ) {
        let nsText = textStorage.string as NSString
        var stack: [Int] = []
        var previousEnd: Int?

        for item in items {
            if let previousEnd, previousEnd <= item.lineRange.location {
                let gap = nsText.substring(with: NSRange(location: previousEnd, length: item.lineRange.location - previousEnd))
                if !gap.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    stack.removeAll()
                }
            }
            previousEnd = NSMaxRange(item.lineRange)

            while let last = stack.last, last >= item.indentColumns { stack.removeLast() }
            let ancestors = stack
            stack.append(item.indentColumns)
            guard !ancestors.isEmpty, item.lineRange.length > 0 else { continue }

            let guides = JotIndentGuides(
                renderedOffsets: ancestors.map { Self.listIndent(columns: $0) + Self.listMarkerCenterOffset }
            )
            textStorage.addAttribute(.jotIndentGuides, value: guides, range: item.lineRange)
        }
    }

    /// Rendered paragraph indent for a list item with `columns` of leading whitespace.
    public static func listIndent(columns: Int) -> CGFloat {
        CGFloat(columns) * 8 + 4
    }

    /// Keeps the raw (active) list line where its rendered form sits: shifts it so the `-` / number lands
    /// on the drawn bullet position, so indent guides line up and the line doesn't jump when the caret enters.
    private func alignActiveListItem(_ item: ParsedMarkdownNote.ListItem, to textStorage: NSTextStorage) {
        let baseIndent = Self.listIndent(columns: item.indentColumns)
        let leading = NSRange(location: item.lineRange.location, length: item.markerRange.location - item.lineRange.location)
        // A tab is drawn as wide as the two spaces it counts for, so the raw line lines up with its rendered form.
        let spaceWidth = Self.spaceWidth(at: item.lineRange.location, in: textStorage)
        Self.fixTabWidths(in: leading, width: spaceWidth * 2, of: textStorage)
        Self.fixTabWidths(in: item.markerRange, width: spaceWidth, of: textStorage)
        let leadingWidth = (textStorage.string as NSString).substring(with: leading).reduce(CGFloat(0)) { width, character in
            width + (character == "\t" ? spaceWidth * 2 : spaceWidth)
        }
        let markerTarget: CGFloat
        switch item.kind {
        case .unordered, .checkbox: markerTarget = baseIndent + 5
        case .ordered: markerTarget = baseIndent
        }
        let style = NSMutableParagraphStyle()
        style.firstLineHeadIndent = max(0, markerTarget - leadingWidth)
        style.headIndent = baseIndent + Self.bulletContentOffset
        textStorage.addAttribute(.paragraphStyle, value: style, range: item.lineRange)
    }

    /// Indents text lines under a list item by the same columns as list items, so leading whitespace that reaches the
    /// item's content in the Markdown source also does here. As raw spaces it is far narrower than a list indent.
    /// The whitespace itself stays visible to the caret; only the line's starting position moves.
    private func alignListContinuationLines(of note: ParsedMarkdownNote, in textStorage: NSTextStorage) {
        guard !note.listItems.isEmpty else { return }
        let nsText = textStorage.string as NSString
        let items = Dictionary(note.listItems.map { ($0.lineRange.location, $0) }, uniquingKeysWith: { first, _ in first })
        let styledLines = Set(
            note.headings.map(\.lineRange.location)
                + note.blockquotes.map(\.lineRange.location)
                + note.horizontalRules.map(\.lineRange.location)
                + note.fencedCodeBlocks.flatMap { [$0.openFenceRange, $0.closeFenceRange].compactMap { $0?.location } }
        )
        let codeLines = Set(note.fencedCodeBlocks.flatMap { $0.contentLineRanges.map(\.location) })
        /// The items the current line can belong to, outermost first.
        var openItems: [(item: ParsedMarkdownNote.ListItem, contentColumn: Int)] = []

        for line in note.lines where line.length > 0 && !codeLines.contains(line.location) {
            if let item = items[line.location] {
                while let last = openItems.last, last.item.indentColumns >= item.indentColumns { openItems.removeLast() }
                let markerLength: Int
                if case .ordered = item.kind { markerLength = item.glyphRange.length } else { markerLength = 1 }
                openItems.append((item, item.indentColumns + markerLength + 1))
                continue
            }

            var end = line.location
            var columns = 0
            while end < NSMaxRange(line) {
                let character = nsText.character(at: end)
                guard character == 0x20 || character == 0x09 else { break }
                columns += character == 0x09 ? 2 : 1
                end += 1
            }
            guard columns > 0 else {
                openItems.removeAll()
                continue
            }
            guard !openItems.isEmpty, !styledLines.contains(line.location) else { continue }

            let target: CGFloat
            if let owner = openItems.last(where: { $0.contentColumn <= columns }) {
                target = Self.listIndent(columns: owner.item.indentColumns + columns - owner.contentColumn)
                    + Self.contentOffset(of: owner.item, in: textStorage)
            } else {
                target = Self.listIndent(columns: columns)
            }
            let leading = NSRange(location: line.location, length: end - line.location)
            let spaceWidth = Self.spaceWidth(at: line.location, in: textStorage)
            Self.fixTabWidths(in: leading, width: spaceWidth * 2, of: textStorage)
            let style = NSMutableParagraphStyle()
            style.firstLineHeadIndent = max(0, target - spaceWidth * CGFloat(columns))
            style.headIndent = target
            textStorage.addAttribute(.paragraphStyle, value: style, range: line)
        }
    }

    /// Tabs otherwise advance to the next tab stop, which ignores the list indent the paragraph style sets.
    private static func fixTabWidths(in range: NSRange, width: CGFloat, of textStorage: NSTextStorage) {
        let nsText = textStorage.string as NSString
        for index in range.location..<NSMaxRange(range) where nsText.character(at: index) == 0x09 {
            textStorage.addAttribute(.jotFixedTabWidth, value: width, range: NSRange(location: index, length: 1))
        }
    }

    private static func spaceWidth(at index: Int, in textStorage: NSTextStorage) -> CGFloat {
        let font = (textStorage.attribute(.font, at: index, effectiveRange: nil) as? NSFont)
            ?? EditorFonts.body(size: PreferencesDefaults.editorFontSize)
        return (" " as NSString).size(withAttributes: [.font: font]).width
    }

    /// Horizontal center of a drawn bullet / checkbox, measured from the list item's indent.
    public static let listMarkerCenterOffset: CGFloat = 7.5

    private func applyInlineCodeStyle(in range: NSRange, of textStorage: NSTextStorage, palette: ThemePalette) {
        textStorage.enumerateAttribute(.font, in: range, options: []) { value, subrange, _ in
            let currentSize = (value as? NSFont)?.pointSize ?? PreferencesDefaults.editorFontSize
            let monoSize = max(10, (currentSize * 0.93).rounded())
            let monoFont = EditorFonts.code(size: monoSize, weight: .regular)
            textStorage.addAttributes(
                [
                    .font: monoFont,
                    .foregroundColor: palette.inlineCodeText,
                    .jotInlineCode: true,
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
            extensions: extensions,
            selectionRange: textView.selectedRange()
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
