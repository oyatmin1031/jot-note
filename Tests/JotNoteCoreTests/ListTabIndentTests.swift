import AppKit
import Testing
@testable import JotNoteCore

@Suite("Tab-indented lists")
@MainActor
struct ListTabIndentTests {
    /// Lays out `text` with the caret at `caret` and returns the x of character `index` in the editor.
    private func x(ofCharacterAt index: Int, in text: String, caret: Int) -> CGFloat {
        let panel = CapturePanel(contentRect: NSRect(x: 0, y: 0, width: 480, height: 300))
        let editor = panel.editorView
        editor.string = text
        editor.setSelectedRange(NSRange(location: caret, length: 0))
        editor.livePreviewController.applyIfAllowed(to: editor)
        let layoutManager = editor.layoutManager!
        layoutManager.ensureLayout(for: editor.textContainer!)
        let glyph = layoutManager.glyphIndexForCharacter(at: index)
        return layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minX
            + layoutManager.location(forGlyphAt: glyph).x
    }

    @Test("A tab-indented item is drawn where the same item indented with two spaces is")
    func tabMatchesSpaces() {
        // Caret on the first line, so the nested item is rendered with a drawn bullet.
        let spaces = x(ofCharacterAt: 11, in: "- page\n  - frame", caret: 0)
        let tab = x(ofCharacterAt: 10, in: "- page\n\t- frame", caret: 0)
        #expect(abs(spaces - tab) < 0.5)
    }

    @Test("The caret's tab-indented line shows its dash where the same line indented with spaces does")
    func activeLineMatchesSpaces() {
        let tab = x(ofCharacterAt: 8, in: "- page\n\t- frame", caret: 15)
        let spaces = x(ofCharacterAt: 9, in: "- page\n  - frame", caret: 16)
        #expect(abs(tab - spaces) < 0.5)
    }
}
