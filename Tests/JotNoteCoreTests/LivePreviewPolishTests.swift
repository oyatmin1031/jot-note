import AppKit
import Testing
@testable import JotNoteCore

@Suite("Live preview polish")
@MainActor
struct LivePreviewPolishTests {
    private func typeText(_ text: String, into editor: NoteEditorView) {
        for ch in text {
            editor.insertText(String(ch), replacementRange: NSRange(location: NSNotFound, length: 0))
        }
    }

    @Test("Typing ``` below existing text still auto-inserts the closing fence")
    func fenceExpandsAfterExistingText() {
        let editor = NoteEditorView(frame: NSRect(x: 0, y: 0, width: 500, height: 350))
        typeText("hello\n```", into: editor)
        #expect(editor.string == "hello\n```\n```")
        #expect(editor.selectedRange() == NSRange(location: 9, length: 0))
    }

    @Test("IME marked text uses the theme text color with an underline instead of the yellow box")
    func markedTextUsesThemeColors() {
        let editor = NoteEditorView(frame: NSRect(x: 0, y: 0, width: 500, height: 350))
        editor.applyTheme(.catppuccinMocha)
        let attrs = editor.markedTextAttributes ?? [:]
        #expect(attrs[.foregroundColor] as? NSColor == AppTheme.catppuccinMocha.palette.text)
        #expect(attrs[.backgroundColor] == nil)
        #expect(attrs[.underlineStyle] as? Int == NSUnderlineStyle.single.rawValue)
    }

    @Test("Inline syntax reveals only for the span under the caret, not the whole line")
    func spanLevelReveal() throws {
        let editor = NoteEditorView(frame: NSRect(x: 0, y: 0, width: 500, height: 350))
        let text = "a `code` and **bold** z"
        editor.string = text
        let ns = text as NSString
        let storage = try #require(editor.textStorage)
        let tick = ns.range(of: "`").location
        let stars = ns.range(of: "**").location

        // Caret at line end: same line, but touching neither span -> both stay rendered.
        editor.setSelectedRange(NSRange(location: ns.length, length: 0))
        #expect(storage.attribute(.jotSyntaxHidden, at: tick, effectiveRange: nil) != nil)
        #expect(storage.attribute(.jotSyntaxHidden, at: stars, effectiveRange: nil) != nil)

        // Caret inside `code` -> backticks visible, bold markers still hidden.
        editor.setSelectedRange(NSRange(location: tick + 2, length: 0))
        #expect(storage.attribute(.jotSyntaxHidden, at: tick, effectiveRange: nil) == nil)
        #expect(storage.attribute(.jotSyntaxHidden, at: stars, effectiveRange: nil) != nil)
    }

    @Test("Bullet and checkbox markers reserve space so content clears the drawn glyph")
    func listMarkersReserveSpace() throws {
        let editor = NoteEditorView(frame: NSRect(x: 0, y: 0, width: 500, height: 350))
        editor.string = "- bullet\n- [ ] task\ncaret"
        editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
        let storage = try #require(editor.textStorage)
        let bulletKern = storage.attribute(.kern, at: 0, effectiveRange: nil) as? CGFloat ?? 0
        let checkboxKern = storage.attribute(.kern, at: 9 + 4, effectiveRange: nil) as? CGFloat ?? 0
        #expect(bulletKern > 8)
        #expect(checkboxKern > 8)
    }

    @Test("Headings, bold and italic take theme accent colors")
    func emphasisColors() throws {
        let editor = NoteEditorView(frame: NSRect(x: 0, y: 0, width: 500, height: 350))
        editor.applyTheme(.flexokiLight)
        let text = "## Two\n**b** *i*\ncaret"
        editor.string = text
        editor.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        let storage = try #require(editor.textStorage)
        let palette = AppTheme.flexokiLight.palette
        let ns = text as NSString
        #expect(storage.attribute(.foregroundColor, at: 3, effectiveRange: nil) as? NSColor == palette.headingColor(level: 2))
        #expect(storage.attribute(.foregroundColor, at: ns.range(of: "b").location, effectiveRange: nil) as? NSColor == palette.bold)
        #expect(storage.attribute(.foregroundColor, at: ns.range(of: "i").location, effectiveRange: nil) as? NSColor == palette.italic)
    }
}
