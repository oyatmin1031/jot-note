import AppKit
import Testing
@testable import JotNoteCore

/// `|` marks the caret; a pair of `|` marks the selection.
@MainActor
@Suite("Markdown formatting shortcuts")
struct MarkdownFormattingTests {
    private func parse(_ marked: String) -> (String, NSRange) {
        let parts = marked.components(separatedBy: "|")
        let start = parts[0].utf16.count
        return (parts.joined(), NSRange(location: start, length: parts.count == 3 ? parts[1].utf16.count : 0))
    }

    private func render(_ action: EditorErgonomics.EditAction?, on text: String) -> String? {
        guard let action else { return nil }
        let result = NSMutableString(string: text)
        result.replaceCharacters(in: action.replaceRange, with: action.replacement)
        if action.newSelection.length > 0 {
            result.insert("|", at: NSMaxRange(action.newSelection))
        }
        result.insert("|", at: action.newSelection.location)
        return result as String
    }

    private func toggle(_ kind: MarkdownFormatting.Kind, _ marked: String) -> String? {
        let (text, range) = parse(marked)
        return render(MarkdownFormatting.toggle(kind, in: text, selectedRange: range), on: text)
    }

    private func link(_ marked: String, clipboard: String? = nil) -> String? {
        let (text, range) = parse(marked)
        return render(MarkdownFormatting.link(in: text, selectedRange: range, clipboardURL: { clipboard }), on: text)
    }

    @Test("Wraps a selection and unwraps it again", arguments: [
        (MarkdownFormatting.Kind.bold, "**"), (.italic, "*"), (.strikethrough, "~~"), (.inlineCode, "`")
    ])
    func selectionRoundTrip(kind: MarkdownFormatting.Kind, marker: String) {
        let wrapped = "a \(marker)|한글 👍 b|\(marker) c"
        #expect(toggle(kind, "a |한글 👍 b| c") == wrapped)
        #expect(toggle(kind, wrapped) == "a |한글 👍 b| c")
        #expect(toggle(kind, "a |\(marker)한글\(marker)| c") == "a |한글| c")
    }

    @Test("Leaves surrounding blanks outside the markers")
    func trimsBlanks() {
        #expect(toggle(.bold, "a| b |c") == "a **|b|** c")
        #expect(toggle(.bold, "a|  |c") == nil)
    }

    @Test("Bold and italic combine and come off separately")
    func boldItalic() {
        #expect(toggle(.italic, "**|a|**") == "***|a|***")
        #expect(toggle(.italic, "***|a|***") == "**|a|**")
        #expect(toggle(.bold, "***|a|***") == "*|a|*")
        #expect(toggle(.bold, "*a |b| c*") == "*a **|b|** c*")
        #expect(toggle(.bold, "*a **|b|** c*") == "*a |b| c*")
        #expect(toggle(.italic, "|a **b**|") == "*|a **b**|*")
        #expect(toggle(.italic, "*|a **b**|*") == "|a **b**|")
    }

    @Test("Merges styled parts and never interleaves markers")
    func mergesSpans() {
        #expect(toggle(.bold, "|**a** b **c**|") == "**|a b c|**")
        #expect(toggle(.bold, "**a |b** c| d") == "**|a b c|** d")
        #expect(toggle(.bold, "*a |b* c|") == "**|*a b* c|**")
    }

    @Test("Styles each selected line after its list, quote, or heading marker")
    func multipleLines() {
        let plain = "|# 제목\n\n- [ ] one\n> two\n1. three|"
        let styled = "# **제목**\n\n- [ ] **one**\n> **two**\n1. **three**"
        let result = toggle(.bold, plain)
        #expect(result?.replacingOccurrences(of: "|", with: "") == styled)
        #expect(toggle(.bold, result ?? "")?.replacingOccurrences(of: "|", with: "") == plain.replacingOccurrences(of: "|", with: ""))
    }

    @Test("Uses the word the caret is in, or an empty pair between words")
    func caret() {
        #expect(toggle(.bold, "say 안녕|하세요 now") == "say **안녕|하세요** now")
        #expect(toggle(.bold, "say **안녕|하세요** now") == "say 안녕|하세요 now")
        #expect(toggle(.bold, "**one t|wo**") == "one t|wo")
        #expect(toggle(.bold, "say |") == "say **|**")
        #expect(toggle(.bold, "say **|**") == "say |")
        #expect(toggle(.italic, "**|**") == "***|***")
        #expect(toggle(.italic, "***|***") == "**|**")
        #expect(toggle(.bold, "|") == "**|**")
    }

    @Test("Pressing the shortcut again after typing steps out of the markers")
    func stepsOut() {
        #expect(toggle(.bold, "**글|**") == "**글**|")
        #expect(toggle(.bold, "**글 |**") == "**글** |")
        #expect(toggle(.inlineCode, "`x|` y") == "`x`| y")
    }

    @Test("Leaves code and link addresses alone")
    func literals() {
        #expect(toggle(.bold, "```\nco|de\n```") == nil)
        #expect(toggle(.bold, "`co|de`") == nil)
        #expect(toggle(.bold, "[a](https://exa|mple.com)") == nil)
        #expect(link("`co|de`") == nil)
    }

    @Test("Code containing backticks gets a longer fence")
    func codeWithBackticks() {
        #expect(toggle(.inlineCode, "|a`b|") == "`` |a`b| ``")
        #expect(toggle(.inlineCode, "`` |a`b| ``") == "|a`b|")
    }

    @Test("Creates links from the selection, the caret, and the clipboard")
    func links() {
        #expect(link("see |docs| now", clipboard: "https://a.com/x_(y)\n") == "see [docs](https://a.com/x_%28y%29)| now")
        #expect(link("see |docs| now", clipboard: "not a url") == "see [docs](|) now")
        #expect(link("|", clipboard: "https://a.com") == "[|](https://a.com)")
        #expect(link("|") == "[|]()")
        #expect(link("|https://a.com|", clipboard: "https://b.com") == "[|](https://a.com)")
        #expect(link("[do|cs](https://a.com)") == "[docs](|https://a.com|)")
        #expect(link("|a\nb|") == nil)
    }

    @Test("Parses nested bold and italic")
    func nestedEmphasis() {
        func spans(_ text: String) -> Set<String> {
            Set(MarkdownNoteParser.parse(text).inlineSpans.map { "\($0.kind):" + (text as NSString).substring(with: $0.contentRange) })
        }
        #expect(spans("***a***") == ["bold:*a*", "italic:a"])
        #expect(spans("*a **b***") == ["italic:a **b**", "bold:b"])
        #expect(spans("**a *b***") == ["bold:a *b*", "italic:b"])
        #expect(spans("**a***b*") == ["bold:a", "italic:b"])
    }

    @Test("Formatting is one undo step and reports the change for autosave")
    func undo() throws {
        let panel = CapturePanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300))
        let editor = panel.editorView
        var reported = ""
        editor.onTextChanged = { reported = $0 }
        func closeUndoGroup() { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }

        editor.insertText("hello", replacementRange: NSRange(location: NSNotFound, length: 0))
        closeUndoGroup()
        editor.selectAll(nil)
        editor.toggleMarkdownBold(nil)
        closeUndoGroup()
        #expect(editor.string == "**hello**")
        #expect(reported == "**hello**")

        editor.undoManager?.undo()
        #expect(editor.string == "hello")
        editor.undoManager?.redo()
        #expect(editor.string == "**hello**")
    }

    @Test("Italic is visible in Hangul, which has no italic face")
    func hangulItalic() throws {
        let (_, editor) = NoteEditorView.makeScrollView()
        editor.string = "*ab 한글* 끝\nx"
        editor.setSelectedRange(NSRange(location: 11, length: 0))
        let storage = try #require(editor.textStorage)
        func slant(at index: Int) -> Any? { storage.attribute(.obliqueness, at: index, effectiveRange: nil) }
        #expect(slant(at: 1) == nil)
        #expect(slant(at: 4) != nil)
        #expect(slant(at: 8) == nil)
    }

    @Test("No two menu shortcuts share a key")
    func menuShortcutsAreUnique() {
        let keys = EditorMainMenu.make().items
            .flatMap { $0.submenu?.items ?? [] }
            .filter { !$0.keyEquivalent.isEmpty }
            .map { "\($0.keyEquivalentModifierMask.rawValue)-\($0.keyEquivalent)" }
        #expect(Set(keys).count == keys.count)
    }
}
