import AppKit
import Testing
@testable import JotNoteCore

@Suite("Text lines indented under a list item")
@MainActor
struct ListContinuationIndentTests {
    /// The x of the first `needle` in `text`, laid out with the caret right after `caretAfter` (default: end of the Note).
    private func x(of needle: String, in text: String, caretAfter: String? = nil) -> CGFloat {
        let editor = NoteWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 300)).editorView
        let nsText = text as NSString
        editor.string = text
        let caret = caretAfter.map { NSMaxRange(nsText.range(of: $0)) } ?? nsText.length
        editor.setSelectedRange(NSRange(location: caret, length: 0))
        editor.livePreviewController.applyIfAllowed(to: editor)
        let layoutManager = editor.layoutManager!
        layoutManager.ensureLayout(for: editor.textContainer!)
        let glyph = layoutManager.glyphIndexForCharacter(at: nsText.range(of: needle).location)
        return layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minX
            + layoutManager.location(forGlyphAt: glyph).x
    }

    @Test("Text indented to an item's content starts where that content does", arguments: [
        "- Item\n  Text\n\nend",
        "- a\n  - Item\n    Text\n\nend",
        "- a\n\t- Item\n\t  Text\n\nend",
        "- a\n\t- Item\n\t\tText\n\nend",
        "- a\n  - Item\n\n    Text\n\nend",
        "- a\n  - Item\n    - b\n    Text\n\nend",
        "- [ ] Item\n  Text\n\nend",
        "10. Item\n    Text\n\nend"
    ])
    func alignsWithContent(text: String) {
        #expect(abs(x(of: "Text", in: text) - x(of: "Item", in: text)) < 0.5)
    }

    @Test("Text under a numbered item starts where the item's wrapped lines do")
    func alignsWithWrappedNumberedItem() {
        #expect(abs(x(of: "Text", in: "1. Item\n   Text\n\nend") - x(of: "Text", in: "- Item\n  Text\n\nend")) < 0.5)
    }

    @Test("Each space past the content moves the text as far as it moves a list item")
    func extraSpacesCount() {
        let aligned = x(of: "Text", in: "- Item\n  Text\n\nend")
        let deeper = x(of: "Text", in: "- Item\n    Text\n\nend")
        let itemStep = LivePreviewStyler.listIndent(columns: 2) - LivePreviewStyler.listIndent(columns: 0)
        #expect(abs(deeper - aligned - itemStep) < 0.5)
    }

    @Test("The text does not move when the caret enters its line")
    func caretDoesNotMoveText() {
        let text = "- a\n  - Item\n    Text\n\nend"
        #expect(abs(x(of: "Text", in: text) - x(of: "Text", in: text, caretAfter: "Text")) < 0.5)
    }

    @Test("Indented text outside a list keeps its own spaces")
    func outsideListUnchanged() {
        let afterList = x(of: "Text", in: "- Item\nplain\n  Text\n\nend")
        let withoutList = x(of: "Text", in: "plain\n  Text\n\nend")
        #expect(abs(afterList - withoutList) < 0.5)
    }
}
