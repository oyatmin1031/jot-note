import AppKit

/// Custom `NSAttributedString.Key` values used by Jot Note's live-preview engine without mutating `NSTextStorage.string`.
public extension NSAttributedString.Key {
    static let jotSyntaxHidden = NSAttributedString.Key("jotnote.syntaxHidden")
    static let jotLinkURL = NSAttributedString.Key("jotnote.linkURL")
    static let jotCheckbox = NSAttributedString.Key("jotnote.checkbox")
    static let jotBullet = NSAttributedString.Key("jotnote.bullet")
    static let jotBlockquoteDepth = NSAttributedString.Key("jotnote.blockquoteDepth")
    static let jotHorizontalRule = NSAttributedString.Key("jotnote.horizontalRule")
    static let jotCodeBlock = NSAttributedString.Key("jotnote.codeBlock")
    static let jotInlineCode = NSAttributedString.Key("jotnote.inlineCode")
    static let jotIndentGuides = NSAttributedString.Key("jotnote.indentGuides")
    /// Width (`CGFloat`) a tab character takes instead of advancing to the next tab stop, used in list indentation.
    static let jotFixedTabWidth = NSAttributedString.Key("jotnote.fixedTabWidth")
    static let jotCodeBackground = NSAttributedString.Key("jotnote.codeBackground")
    static let jotImage = NSAttributedString.Key("jotnote.image")
    static let jotMathExpression = NSAttributedString.Key("jotnote.mathExpression")
    static let jotTable = NSAttributedString.Key("jotnote.table")
    static let jotFootnoteReference = NSAttributedString.Key("jotnote.footnoteReference")
    static let jotFootnoteDefinition = NSAttributedString.Key("jotnote.footnoteDefinition")
}

/// Indent-guide positions for one nested list line.
public struct JotIndentGuides: Hashable, Sendable {
    /// X offsets (from the line fragment's padding edge) of each ancestor's bullet center.
    public let renderedOffsets: [CGFloat]

    public init(renderedOffsets: [CGFloat]) {
        self.renderedOffsets = renderedOffsets
    }
}

/// Metadata attached to every paragraph of a fenced code block so the layout manager can draw one box per block.
public struct JotCodeBlockMetadata: Hashable, Sendable {
    /// Paragraph span of the whole block, including fence lines and their newlines.
    public let fullRange: NSRange
    public let openFenceRange: NSRange
    public let language: String?
    public let isActive: Bool

    public init(fullRange: NSRange, openFenceRange: NSRange, language: String?, isActive: Bool) {
        self.fullRange = fullRange
        self.openFenceRange = openFenceRange
        self.language = language
        self.isActive = isActive
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(fullRange.location)
        hasher.combine(fullRange.length)
        hasher.combine(isActive)
    }
}

/// Metadata attached to a task-list checkbox range for hit-testing and custom rendering.
public struct JotCheckboxMetadata: Hashable, Sendable {
    public let isChecked: Bool
    /// Range of the `[ ]` or `[x]` token in the backing Markdown string.
    public let boxRange: NSRange
    /// Full line range (excluding trailing newline) containing the checkbox.
    public let lineRange: NSRange

    public init(isChecked: Bool, boxRange: NSRange, lineRange: NSRange) {
        self.isChecked = isChecked
        self.boxRange = boxRange
        self.lineRange = lineRange
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(isChecked)
        hasher.combine(boxRange.location)
        hasher.combine(boxRange.length)
        hasher.combine(lineRange.location)
        hasher.combine(lineRange.length)
    }
}

/// Metadata attached to an inactive image span for inline rendering and click-to-reveal editing.
public struct JotImageMetadata: Hashable {
    public let fullRange: NSRange
    public let lineRange: NSRange
    public let altText: String
    public let sourceString: String
    public let image: NSImage?
    public let displaySize: NSSize

    public init(
        fullRange: NSRange,
        lineRange: NSRange,
        altText: String,
        sourceString: String,
        image: NSImage?,
        displaySize: NSSize
    ) {
        self.fullRange = fullRange
        self.lineRange = lineRange
        self.altText = altText
        self.sourceString = sourceString
        self.image = image
        self.displaySize = displaySize
    }

    public static func == (lhs: JotImageMetadata, rhs: JotImageMetadata) -> Bool {
        lhs.fullRange == rhs.fullRange
            && lhs.lineRange == rhs.lineRange
            && lhs.altText == rhs.altText
            && lhs.sourceString == rhs.sourceString
            && lhs.displaySize == rhs.displaySize
            && lhs.image === rhs.image
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(fullRange.location)
        hasher.combine(fullRange.length)
        hasher.combine(lineRange.location)
        hasher.combine(lineRange.length)
        hasher.combine(altText)
        hasher.combine(sourceString)
        hasher.combine(displaySize.width)
        hasher.combine(displaySize.height)
    }
}

/// Extension protocol allowing rich Markdown blocks (tables, footnotes, images, math) to plug into live-preview styling.
@MainActor
public protocol LivePreviewExtension: AnyObject {
    func applyAdditionalPreview(
        to textStorage: NSTextStorage,
        note: ParsedMarkdownNote,
        activeRange: NSRange,
        baseFontSize: CGFloat
    )

    func updateTheme(_ theme: AppTheme)

    /// The caret or selection itself, for inline content that shows its source only when touched.
    func updateCaretRange(_ caretRange: NSRange)
}

public extension LivePreviewExtension {
    func updateTheme(_ theme: AppTheme) {}
    func updateCaretRange(_ caretRange: NSRange) {}
}
