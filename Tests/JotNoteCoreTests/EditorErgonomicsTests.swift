import AppKit
import Testing
@testable import JotNoteCore

@Suite("EditorErgonomics")
@MainActor
struct EditorErgonomicsTests {
    @Test("Enter auto-continues unordered, ordered, checkbox, and blockquote lines and exits on empty item")
    func enterContinuationAndExit() {
        let editor = NoteEditorView(frame: NSRect(x: 0, y: 0, width: 520, height: 360))

        // Unordered list continuation + empty exit
        editor.string = "- first"
        editor.setSelectedRange(NSRange(location: 7, length: 0))
        editor.insertNewline(nil)
        #expect(editor.string == "- first\n- ")
        #expect(editor.selectedRange() == NSRange(location: 10, length: 0))

        // Pressing Enter on empty "- " exits list by clearing prefix
        editor.insertNewline(nil)
        #expect(editor.string == "- first\n")
        #expect(editor.selectedRange() == NSRange(location: 8, length: 0))

        // Ordered list increments number
        editor.string = "  1. step one"
        editor.setSelectedRange(NSRange(location: 13, length: 0))
        editor.insertNewline(nil)
        #expect(editor.string == "  1. step one\n  2. ")
        editor.insertNewline(nil)
        #expect(editor.string == "  1. step one\n2. ")
        editor.insertNewline(nil)
        #expect(editor.string == "  1. step one\n")

        // Checked checkbox continues as unchecked `- [ ] `
        editor.string = "- [x] done"
        editor.setSelectedRange(NSRange(location: 10, length: 0))
        editor.insertNewline(nil)
        #expect(editor.string == "- [x] done\n- [ ] ")
        editor.insertNewline(nil)
        #expect(editor.string == "- [x] done\n")

        // Blockquote continues `> ` and exits on empty `> `
        editor.string = "> quote"
        editor.setSelectedRange(NSRange(location: 7, length: 0))
        editor.insertNewline(nil)
        #expect(editor.string == "> quote\n> ")
        editor.insertNewline(nil)
        #expect(editor.string == "> quote\n")
    }

    @Test("Enter on an empty nested item moves it up one level, then leaves the list at the top level")
    func enterOutdentsEmptyNestedItem() {
        let editor = NoteEditorView(frame: NSRect(x: 0, y: 0, width: 520, height: 360))
        editor.string = "- page\n  - frame\n    - "
        editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))

        editor.insertNewline(nil)
        #expect(editor.string == "- page\n  - frame\n  - ")
        #expect(editor.selectedRange() == NSRange(location: 21, length: 0))

        editor.insertNewline(nil)
        #expect(editor.string == "- page\n  - frame\n- ")
        #expect(editor.selectedRange() == NSRange(location: 19, length: 0))

        editor.insertNewline(nil)
        #expect(editor.string == "- page\n  - frame\n")

        editor.string = "- page\n\t- [ ] "
        editor.setSelectedRange(NSRange(location: 14, length: 0))
        editor.insertNewline(nil)
        #expect(editor.string == "- page\n- [ ] ")
        #expect(editor.selectedRange() == NSRange(location: 13, length: 0))
    }

    @Test("Tab and Shift+Tab indent and outdent list and checkbox lines by 2 spaces")
    func tabIndentAndOutdent() {
        let editor = NoteEditorView(frame: NSRect(x: 0, y: 0, width: 520, height: 360))

        editor.string = "- item\n- [ ] task"
        // Single-line Tab on line 2
        editor.setSelectedRange(NSRange(location: 15, length: 0))
        editor.insertTab(nil)
        #expect(editor.string == "- item\n  - [ ] task")
        #expect(editor.selectedRange() == NSRange(location: 17, length: 0))

        // Multi-line selection Tab indents both lines
        editor.setSelectedRange(NSRange(location: 0, length: (editor.string as NSString).length))
        editor.insertTab(nil)
        #expect(editor.string == "  - item\n    - [ ] task")

        // Shift+Tab outdents both lines by 2 spaces
        editor.insertBacktab(nil)
        #expect(editor.string == "- item\n  - [ ] task")

        // Shift+Tab again outdents line 2 to 0 spaces while leaving line 1 at 0 spaces
        editor.insertBacktab(nil)
        #expect(editor.string == "- item\n- [ ] task")
    }

    @Test("Tab indents with a tab in a Note whose lists already use tabs, as Obsidian writes them")
    func tabFollowsTabIndentedNote() {
        let editor = NoteEditorView(frame: NSRect(x: 0, y: 0, width: 520, height: 360))
        editor.string = "- page\n\t- frame\n- table"
        editor.setSelectedRange(NSRange(location: 22, length: 0))
        editor.insertTab(nil)
        #expect(editor.string == "- page\n\t- frame\n\t- table")
        #expect(editor.selectedRange() == NSRange(location: 23, length: 0))

        editor.insertBacktab(nil)
        #expect(editor.string == "- page\n\t- frame\n- table")
    }

    @Test("Ergonomics do not intercept Enter or Tab while IME marked text is active")
    func imeGuardOnErgonomics() {
        let editor = NoteEditorView(frame: NSRect(x: 0, y: 0, width: 520, height: 360))
        editor.string = "- item"
        editor.setMarkedText(
            "가",
            selectedRange: NSRange(location: 1, length: 0),
            replacementRange: NSRange(location: 6, length: 0)
        )
        #expect(editor.hasMarkedText())

        // Tab during marked text must NOT prepend 2 spaces to the line
        editor.insertTab(nil)
        #expect(editor.string.hasPrefix("  ") == false)
    }
}
