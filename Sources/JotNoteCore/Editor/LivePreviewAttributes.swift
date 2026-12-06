import AppKit

/// Custom `NSAttributedString.Key` values used by Jot Note's live-preview engine without mutating `NSTextStorage.string`.
public extension NSAttributedString.Key {
    static let jotSyntaxHidden = NSAttributedString.Key("jotnote.syntaxHidden")
    static let jotLinkURL = NSAttributedString.Key("jotnote.linkURL")
    static let jotCheckbox = NSAttributedString.Key("jotnote.checkbox")
    static let jotBullet = NSAttributedString.Key("jotnote.bullet")
    static let jotBlockquoteDepth = NSAttributedString.Key("jotnote.blockquoteDepth")
    static let jotHorizontalRule = NSAttributedString.Key("jotnote.horizontalRule")
    static let jotCodeBackground = NSAttributedString.Key("jotnote.codeBackground")
    static let jotMathExpression = NSAttributedString.Key("jotnote.mathExpression")
    static let jotTable = NSAttributedString.Key("jotnote.table")
    static let jotFootnoteReference = NSAttributedString.Key("jotnote.footnoteReference")
    static let jotFootnoteDefinition = NSAttributedString.Key("jotnote.footnoteDefinition")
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

/// Extension protocol allowing future tickets (tables, footnotes, images, math) to plug into live-preview styling.
@MainActor
public protocol LivePreviewExtension: AnyObject {
    func applyAdditionalPreview(
        to textStorage: NSTextStorage,
        document: MarkdownParsedDocument,
        activeRange: NSRange,
        baseFontSize: CGFloat
    )
}
