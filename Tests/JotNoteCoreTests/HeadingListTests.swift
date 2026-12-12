import AppKit
import Testing
@testable import JotNoteCore

@MainActor
@Suite("Go to heading")
struct HeadingListTests {
    private let note = """
    intro
    # 개요
    text
    ## 설치 **방법**
    ```
    # not a heading
    ```
    #
    ### [링크](https://example.com) 헤더
    text
    ## Setup
    """

    private func makePanel(text: String) -> CapturePanel {
        let panel = CapturePanel(contentRect: NSRect(x: 0, y: 0, width: 480, height: 300))
        panel.editorView.string = text
        panel.editorView.setSelectedRange(NSRange(location: 0, length: 0))
        panel.makeFirstResponder(panel.editorView)
        return panel
    }

    private func type(_ text: String, in list: HeadingListView) throws {
        let fieldEditor = try #require(list.searchField.currentEditor() as? NSTextView)
        fieldEditor.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
    }

    private func press(_ command: Selector, in list: HeadingListView) throws {
        let fieldEditor = try #require(list.searchField.currentEditor() as? NSTextView)
        fieldEditor.doCommand(by: command)
    }

    @Test("The outline lists headings in order without Markdown syntax, code blocks or empty headings")
    func outline() {
        let outline = HeadingOutline(text: note)
        #expect(outline.items.map(\.title) == ["개요", "설치 방법", "링크 헤더", "Setup"])
        #expect(outline.items.map(\.level) == [1, 2, 3, 2])
        #expect(outline.item(at: 0) == nil)
        #expect(outline.item(at: outline.items[1].lineRange.location)?.title == "설치 방법")
        #expect(outline.item(at: (note as NSString).length)?.title == "Setup")
    }

    @Test("Search ignores case and matches Hangul at every step of typing it", arguments: [
        ("set", "Setup"), ("ㅎ", "링크 헤더"), ("헤", "링크 헤더"), ("헫", "링크 헤더"), ("헤더", "링크 헤더"), ("설칩", "설치방법"), ("고", "과제")
    ])
    func search(query: String, expected: String) {
        let outline = HeadingOutline(text: "# Setup\n# 링크 헤더\n# 설치방법\n# 과제")
        #expect(outline.items(matching: query).map(\.title) == [expected])
        #expect(outline.items(matching: "없음").isEmpty)
        #expect(outline.items(matching: " ") == outline.items)
    }

    @Test("Enter jumps to the chosen heading, puts it at the top, and returns focus to the editor")
    func jump() throws {
        let filler = String(repeating: "line\n", count: 80)
        let panel = makePanel(text: "# One\n\(filler)## Two\n\(filler)## Three\n\(filler)")
        panel.toggleHeadingList(nil)
        let list = try #require(panel.headingList)
        #expect(list.tableView.selectedRow == 0)
        try press(#selector(NSResponder.moveDown(_:)), in: list)
        #expect(list.tableView.selectedRow == 1)
        try press(#selector(NSResponder.insertNewline(_:)), in: list)

        let editor = panel.editorView
        let target = (editor.string as NSString).range(of: "## Two")
        #expect(panel.headingList == nil)
        #expect(panel.firstResponder === editor)
        #expect(editor.selectedRange() == NSRange(location: NSMaxRange(target), length: 0))
        let layoutManager = try #require(editor.layoutManager)
        let line = layoutManager.lineFragmentRect(
            forGlyphAt: layoutManager.glyphIndexForCharacter(at: target.location), effectiveRange: nil
        )
        let distance = line.minY + editor.textContainerOrigin.y - panel.editorScrollView.contentView.bounds.minY
        #expect(abs(distance) < 1)
    }

    @Test("Typing filters, the current section is preselected, and Esc leaves the caret alone")
    func filterAndCancel() throws {
        let panel = makePanel(text: note)
        let caret = NSRange(location: (note as NSString).range(of: "방법").location, length: 0)
        panel.editorView.setSelectedRange(caret)
        panel.toggleHeadingList(nil)
        let list = try #require(panel.headingList)
        #expect(panel.headerView.headingsButton.accessibilityValue() as? String == "On")
        #expect(list.tableView.selectedRow == 1)

        try type("set", in: list)
        #expect(list.visibleItems.map(\.title) == ["Setup"])
        #expect(list.tableView.selectedRow == 0)

        try press(#selector(NSResponder.cancelOperation(_:)), in: list)
        #expect(panel.headingList == nil)
        #expect(panel.firstResponder === panel.editorView)
        #expect(panel.editorView.selectedRange() == caret)
        #expect(panel.editorView.string == note)
    }

    @Test("Hangul still being composed filters the list")
    func composingFilter() throws {
        let panel = makePanel(text: note)
        panel.toggleHeadingList(nil)
        let list = try #require(panel.headingList)
        let fieldEditor = try #require(list.searchField.currentEditor() as? NSTextView)
        fieldEditor.setMarkedText(
            "헫", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0)
        )
        #expect(list.visibleItems.map(\.title) == ["링크 헤더"])
    }

    @Test("The list closes when toggled, when the editor takes focus, and when the text changes")
    func closing() {
        let panel = makePanel(text: note)
        let ways: [() -> Void] = [
            { panel.headerView.headingsButton.performClick(nil) },
            { panel.makeFirstResponder(panel.editorView) },
            { panel.editorView.string = "# Other" }
        ]
        for close in ways {
            panel.headerView.headingsButton.performClick(nil)
            #expect(panel.headingList != nil)
            close()
            #expect(panel.headingList == nil)
            #expect(panel.headerView.headingsButton.accessibilityValue() as? String == "Off")
            #expect(panel.firstResponder === panel.editorView)
        }
    }

    @Test("Opening the list keeps an unpinned Capture Panel visible")
    func unpinnedPanelStays() {
        let controller = CapturePanelController(preferences: InMemoryPreferencesStore())
        controller.show()
        controller.panel.toggleHeadingList(nil)
        #expect(controller.isVisible)
        #expect(controller.panel.headingList != nil)
        #expect(controller.panel.childWindows?.isEmpty ?? true)
        controller.hide(restorePreviousApp: false)
        controller.show()
        #expect(controller.panel.headingList == nil)
        controller.hide(restorePreviousApp: false)
    }
}
