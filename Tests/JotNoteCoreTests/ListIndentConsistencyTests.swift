import AppKit
import Testing
@testable import JotNoteCore

@Suite("List indentation other programs read the same way")
@MainActor
struct ListIndentConsistencyTests {
    /// Presses Tab (or Shift+Tab) with the caret after `target`, or with `target` selected.
    private func press(outdent: Bool = false, at target: String, selecting: Bool = false, in text: String) -> String {
        let editor = NoteEditorView(frame: NSRect(x: 0, y: 0, width: 520, height: 360))
        editor.string = text
        let range = (text as NSString).range(of: target)
        editor.setSelectedRange(selecting ? range : NSRange(location: NSMaxRange(range), length: 0))
        if outdent { editor.insertBacktab(nil) } else { editor.insertTab(nil) }
        return editor.string
    }

    @Test("Tab on a space-indented item adds spaces even when the Note has a tab-indented list elsewhere")
    func tabKeepsSpaces() {
        let tail = "\n\ntext\n\n- b\n\t- c"
        #expect(press(at: "first", in: "- a\n  - page\n  - first" + tail) == "- a\n  - page\n    - first" + tail)
        #expect(press(at: "first", in: "- a\n\t- page\n\t- first\n\ntext\n\n- b\n  - c")
            == "- a\n\t- page\n\t\t- first\n\ntext\n\n- b\n  - c")
        #expect(press(at: "new", in: "- a\n  - b\n\ntext\n\n- c\n- new" + tail)
            == "- a\n  - b\n\ntext\n\n- c\n  - new" + tail)
    }

    @Test("Tab joins the items already nested there, with their exact whitespace")
    func tabCopiesSibling() {
        #expect(press(at: "new", in: "- a\n\t- b\n- new\n  - c") == "- a\n\t- b\n\t- new\n  - c")
        #expect(press(at: "new", in: "5. a\n  - b\n    - c\n6. new") == "5. a\n  - b\n    - c\n  6. new")
    }

    @Test("Tab under a numbered item reaches its content, or Markdown would not nest it")
    func tabUnderNumberedItem() {
        #expect(press(at: "new", in: "5. a\n- new") == "5. a\n   - new")
        #expect(press(at: "new", in: "10. a\n- new") == "10. a\n    - new")
        #expect(press(outdent: true, at: "new", in: "10. a\n    - new") == "10. a\n- new")
    }

    @Test("Shift+Tab lands on the parent's whitespace, also from a mixed line")
    func outdentCopiesParent() {
        #expect(press(outdent: true, at: "first", in: "- a\n  - page\n\t  - first") == "- a\n  - page\n  - first")
    }

    @Test("A moved item takes the selected items under it along, and back")
    func selectionKeepsStructure() {
        let text = "- p\n1. a\n   - a1\n     - a2\n2. b"
        let selection = "1. a\n   - a1\n     - a2\n2. b"
        let indented = press(at: selection, selecting: true, in: text)
        #expect(indented == "- p\n  1. a\n     - a1\n       - a2\n  2. b")
        #expect(press(outdent: true, at: String(indented.dropFirst(4)), selecting: true, in: indented) == text)
    }

    @Test("Enter on an empty item under a numbered one moves it out fully")
    func enterOutdentsUnderNumberedItem() {
        let editor = NoteEditorView(frame: NSRect(x: 0, y: 0, width: 520, height: 360))
        editor.string = "10. a\n    - "
        editor.setSelectedRange(NSRange(location: 12, length: 0))
        editor.insertNewline(nil)
        #expect(editor.string == "10. a\n- ")
        #expect(editor.selectedRange() == NSRange(location: 8, length: 0))
    }

    /// Types `typed` at the end of `text`, one character at a time.
    private func type(_ typed: String, after text: String) -> NoteEditorView {
        let editor = NoteEditorView(frame: NSRect(x: 0, y: 0, width: 520, height: 360))
        editor.string = text
        editor.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        for character in typed {
            editor.insertText(String(character), replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        return editor
    }

    @Test("An item typed between two indent levels moves back to the shallower one", arguments: [
        ("", "     - x", "    - x"),
        ("- a\n", "     - x", "    - x"),
        ("- a\n", "   - x", "  - x"),
        ("- a\n", " - x", "- x"),
        ("- a\n  - b\n", "     - x", "    - x"),
        ("- a\n  - b\n", "     1. x", "    1. x"),
        ("- a\n\t- b\n", "     - x", "\t\t- x"),
        ("- a\n", "    - x", "    - x"),
        ("- a\n  - b\n", "  - x", "  - x"),
        ("1. a\n", "  - x", "   - x"),
        ("1. a\n", "    - x", "   - x"),
        ("1. a\n  - b\n", "   - x", "  - x")
    ])
    func typedItemSnaps(text: String, typed: String, expected: String) {
        let editor = type(typed, after: text)
        #expect(editor.string == text + expected)
        #expect(editor.selectedRange() == NSRange(location: (editor.string as NSString).length, length: 0))
    }

    @Test("Indented text and code that are not list items stay as typed")
    func otherLinesDoNotSnap() {
        #expect(type("     text - x", after: "- a\n").string == "- a\n     text - x")
        #expect(type("     - x", after: "```\n").string == "```\n     - x")
    }

    @Test("Undo brings back the spaces as typed")
    func undoSnap() {
        let window = NoteWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 300))
        let editor = window.editorView
        editor.string = "- a\n     -"
        editor.setSelectedRange(NSRange(location: 10, length: 0))
        editor.insertText(" ", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(editor.string == "- a\n    - ")
        editor.undoManager?.undo()
        #expect(editor.string.hasPrefix("- a\n     -"))
    }

    @Test("Enter and Tab from an item between two levels continue on a level")
    func enterAndTabSnap() {
        let editor = NoteEditorView(frame: NSRect(x: 0, y: 0, width: 520, height: 360))
        editor.string = "- a\n     - b"
        editor.setSelectedRange(NSRange(location: 12, length: 0))
        editor.insertNewline(nil)
        #expect(editor.string == "- a\n    - b\n    - ")
        #expect(editor.selectedRange() == NSRange(location: 18, length: 0))
        #expect(press(at: "b", in: "- a\n     - b") == "- a\n      - b")
        #expect(press(outdent: true, at: "b", in: "- a\n     - b") == "- a\n- b")
    }

    private func copy(_ text: String, from start: String? = nil) -> String? {
        let editor = NoteEditorView(frame: NSRect(x: 0, y: 0, width: 520, height: 360))
        editor.string = text
        let nsText = text as NSString
        let location = start.map { nsText.range(of: $0).location } ?? 0
        editor.setSelectedRange(NSRange(location: location, length: nsText.length - location))
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        #expect(editor.writeSelection(to: pasteboard, types: editor.writablePasteboardTypes))
        #expect(editor.string == text)
        return pasteboard.string(forType: .string)
    }

    @Test("Copying items that mix tabs and spaces gives the depths shown in the editor")
    func copyMixedIndentation() {
        #expect(copy("- a\n  - page\n\t  - first\n    - second\n  \t- third\n\t  text\tend")
            == "- a\n  - page\n    - first\n    - second\n    - third\n    text\tend")
        #expect(copy("- a\n  - page\n\t  - first\n    - second", from: "page") == "page\n    - first\n    - second")
        #expect(copy("- a\n  - b\n\t- c\n```\n\tcode\n```") == "- a\n  - b\n  - c\n```\n\tcode\n```")
    }

    @Test("Copying a list that uses only tabs or only spaces keeps it as written", arguments: [
        "- a\n\t- b\n\t\t- c", "- a\n  - b\n    - c\n\nx\ty", "\tplain\n  text"
    ])
    func copyUniformIndentation(text: String) {
        #expect(copy(text) == text)
    }
}
