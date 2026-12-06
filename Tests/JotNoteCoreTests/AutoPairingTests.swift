import AppKit
import Foundation
import Testing
@testable import JotNoteCore

@Suite("Editor Auto-Pairing & Skip-Over")
@MainActor
struct AutoPairingTests {
    @Test("Auto-pairs backtick, single quote, double quote, and brackets then skips over closing delimiter")
    func autoPairsAndSkipsClosingDelimiter() {
        let editor = NoteEditorView(frame: NSRect(x: 0, y: 0, width: 520, height: 320))
        editor.string = ""

        // Inline backticks: ` -> `|` -> code -> `code|` -> ` -> `code`|
        editor.insertText("`", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(editor.string == "``")
        #expect(editor.selectedRange() == NSRange(location: 1, length: 0))

        editor.insertText("code", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(editor.string == "`code`")
        #expect(editor.selectedRange() == NSRange(location: 5, length: 0))

        editor.insertText("`", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(editor.string == "`code`")
        #expect(editor.selectedRange() == NSRange(location: 6, length: 0))

        // Nested quotes inside parentheses: ("hi")
        editor.insertText(" ", replacementRange: NSRange(location: NSNotFound, length: 0))
        editor.insertText("(", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(editor.string == "`code` ()")
        #expect(editor.selectedRange() == NSRange(location: 8, length: 0))

        editor.insertText("\"", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(editor.string == "`code` (\"\")")
        #expect(editor.selectedRange() == NSRange(location: 9, length: 0))

        editor.insertText("hi", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(editor.string == "`code` (\"hi\")")
        #expect(editor.selectedRange() == NSRange(location: 11, length: 0))

        editor.insertText("\"", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(editor.string == "`code` (\"hi\")")
        #expect(editor.selectedRange() == NSRange(location: 12, length: 0))

        editor.insertText(")", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(editor.string == "`code` (\"hi\")")
        #expect(editor.selectedRange() == NSRange(location: 13, length: 0))

        // Single quotes, square brackets, curly braces
        editor.insertText(" ", replacementRange: NSRange(location: NSNotFound, length: 0))
        editor.insertText("'", replacementRange: NSRange(location: NSNotFound, length: 0))
        editor.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
        editor.insertText("'", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(editor.string == "`code` (\"hi\") 'x'")

        editor.insertText("[", replacementRange: NSRange(location: NSNotFound, length: 0))
        editor.insertText("{", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(editor.string == "`code` (\"hi\") 'x'[{}]")
        editor.insertText("}", replacementRange: NSRange(location: NSNotFound, length: 0))
        editor.insertText("]", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(editor.string == "`code` (\"hi\") 'x'[{}]")
        #expect(editor.selectedRange() == NSRange(location: 21, length: 0))
    }

    @Test("Typing three backticks at line start expands into a fenced code block and avoids re-expanding when closing")
    func threeBackticksExpandToFencedCodeBlock() {
        let editor = NoteEditorView(frame: NSRect(x: 0, y: 0, width: 520, height: 320))
        editor.string = ""

        editor.insertText("`", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(editor.string == "``")
        #expect(editor.selectedRange() == NSRange(location: 1, length: 0))

        editor.insertText("`", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(editor.string == "``")
        #expect(editor.selectedRange() == NSRange(location: 2, length: 0))

        editor.insertText("`", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(editor.string == "```\n```")
        #expect(editor.selectedRange() == NSRange(location: 3, length: 0))

        editor.insertText("swift", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(editor.string == "```swift\n```")
        #expect(editor.selectedRange() == NSRange(location: 8, length: 0))

        // Indented 3-backtick expansion and no expansion when closing an already open fence
        var tracker = AutoPairingTracker()
        let indented = EditorAutoPairing.decisionForInsert(
            character: "`",
            in: "  ``",
            selectedRange: NSRange(location: 4, length: 0),
            tracker: &tracker
        )
        #expect(indented == .replaceText(
            range: NSRange(location: 4, length: 0),
            replacement: "`\n  ```",
            newSelection: NSRange(location: 5, length: 0)
        ))

        let closingOpenFence = EditorAutoPairing.decisionForInsert(
            character: "`",
            in: "```swift\nlet x = 1\n``",
            selectedRange: NSRange(location: 21, length: 0),
            tracker: &tracker
        )
        #expect(closingOpenFence == nil)
    }

    @Test("Does not auto-pair apostrophe inside contractions or brackets before word characters")
    func contractionAndAdjacentWordGuard() {
        let editor = NoteEditorView(frame: NSRect(x: 0, y: 0, width: 520, height: 320))
        editor.string = "don"
        editor.setSelectedRange(NSRange(location: 3, length: 0))

        editor.insertText("'", replacementRange: NSRange(location: NSNotFound, length: 0))
        editor.insertText("t", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(editor.string == "don't")

        editor.string = "word"
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        editor.insertText("(", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(editor.string == "(word")
    }

    @Test("Selection wrapping, empty-pair backspace, cursor-jump invalidation, and IME guard")
    func selectionWrapBackspaceCursorJumpAndIMEGuard() {
        let editor = NoteEditorView(frame: NSRect(x: 0, y: 0, width: 520, height: 320))
        editor.string = "hello"
        editor.setSelectedRange(NSRange(location: 0, length: 5))

        editor.insertText("`", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(editor.string == "`hello`")
        #expect(editor.selectedRange() == NSRange(location: 1, length: 5))

        // Empty-pair backspace removes both delimiters
        editor.string = ""
        editor.insertText("(", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(editor.string == "()")
        editor.deleteBackward(nil)
        #expect(editor.string == "")
        #expect(editor.selectedRange() == NSRange(location: 0, length: 0))

        // Typing a closing parenthesis manually without auto-pair does NOT skip over
        editor.string = "()"
        editor.setSelectedRange(NSRange(location: 1, length: 0))
        editor.insertText(")", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(editor.string == "())")
        #expect(editor.selectedRange() == NSRange(location: 2, length: 0))

        // Korean IME marked text disables auto-pairing
        editor.string = ""
        editor.setMarkedText("ㅎ", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: 0, length: 0))
        editor.insertText("(", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(editor.string == "(")
        editor.unmarkText()
    }
}
