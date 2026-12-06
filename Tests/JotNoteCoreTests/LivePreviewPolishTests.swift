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

    @Test("Nested list lines carry indent guides at each ancestor's bullet, including the active line")
    func indentGuides() throws {
        let editor = NoteEditorView(frame: NSRect(x: 0, y: 0, width: 500, height: 350))
        let text = "- a\n  - b\n    - c\ncaret"
        editor.string = text
        let ns = text as NSString
        let storage = try #require(editor.textStorage)
        editor.setSelectedRange(NSRange(location: ns.length, length: 0))

        let top = LivePreviewStyler.listIndent(columns: 0) + LivePreviewStyler.listMarkerCenterOffset
        let mid = LivePreviewStyler.listIndent(columns: 2) + LivePreviewStyler.listMarkerCenterOffset
        #expect(storage.attribute(.jotIndentGuides, at: 0, effectiveRange: nil) == nil)
        let cGuides = try #require(storage.attribute(.jotIndentGuides, at: ns.range(of: "c").location, effectiveRange: nil) as? JotIndentGuides)
        #expect(cGuides.renderedOffsets == [top, mid])

        // Caret on the "c" line: raw text, same guides, and leading whitespace is not hidden.
        editor.setSelectedRange(NSRange(location: ns.range(of: "c").location, length: 0))
        let activeGuides = try #require(storage.attribute(.jotIndentGuides, at: ns.range(of: "c").location, effectiveRange: nil) as? JotIndentGuides)
        #expect(activeGuides.renderedOffsets == [top, mid])
        let cLineStart = ns.range(of: "    - c").location
        #expect(storage.attribute(.jotSyntaxHidden, at: cLineStart, effectiveRange: nil) == nil)
    }

    @Test("Editor font selection applies to body and code text")
    func editorFontSelection() throws {
        let editor = NoteEditorView(frame: NSRect(x: 0, y: 0, width: 500, height: 350))
        defer { editor.applyEditorFonts(.system) }
        editor.applyEditorFonts(EditorFontSelection(bodyFamily: "Georgia", codeFamily: "Menlo"))
        let text = "body `mono`\ncaret"
        editor.string = text
        editor.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        let storage = try #require(editor.textStorage)
        let bodyFont = storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        let codeFont = storage.attribute(.font, at: (text as NSString).range(of: "mono").location, effectiveRange: nil) as? NSFont
        #expect(bodyFont?.familyName == "Georgia")
        #expect(codeFont?.familyName == "Menlo")
    }

    @Test("Font preferences persist through the in-memory store and settings model setters")
    func fontPreferencesRoundTrip() {
        let defaults = UserDefaults(suiteName: "jotnote.tests.fonts.\(UUID().uuidString)")!
        let store = UserDefaultsPreferencesStore(defaults: defaults)
        #expect(store.editorFonts == .system)
        store.editorFonts = EditorFontSelection(bodyFamily: "Georgia", codeFamily: nil)
        #expect(store.editorFonts == EditorFontSelection(bodyFamily: "Georgia", codeFamily: nil))
        store.editorFonts = .system
        #expect(store.editorFonts == .system)
    }
}
