import AppKit
import Testing
@testable import JotNoteCore

@MainActor
@Suite("Mouse cursor")
struct CursorTests {
    private let text = """
    # One
    - [ ] task
    [link](https://example.com) plain text[^1]

    | a | b |
    |---|---|
    | c | d |

    [^1]: note
    end
    """

    private func makePanel() -> CapturePanel {
        let panel = CapturePanel(contentRect: NSRect(x: 0, y: 0, width: 520, height: 420))
        panel.applyTheme(.flexokiLight)
        panel.headerView.setNoteTitle("Title", isExplicit: true)
        panel.editorView.string = text
        panel.editorView.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        panel.contentView?.layoutSubtreeIfNeeded()
        return panel
    }

    private func center(_ view: NSView) -> NSPoint {
        view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
    }

    private func point(on word: String, in editor: NoteEditorView) throws -> NSPoint {
        let layoutManager = try #require(editor.layoutManager)
        let container = try #require(editor.textContainer)
        let glyph = layoutManager.glyphIndexForCharacter(at: (text as NSString).range(of: word).location)
        let rect = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
        let origin = editor.textContainerOrigin
        return editor.convert(NSPoint(x: rect.midX + origin.x, y: rect.midY + origin.y), to: nil)
    }

    @Test("The editor shows the text cursor over text and other cursors over things to click")
    func editorCursors() throws {
        let panel = makePanel()
        let editor = panel.editorView
        let task = try point(on: "task", in: editor)
        let checkbox = NSPoint(x: editor.convert(NSPoint(x: editor.textContainerOrigin.x + 14, y: 0), to: nil).x, y: task.y)
        #expect(panel.cursor(at: task) == .iBeam)
        #expect(panel.cursor(at: checkbox) == .arrow)
        #expect(panel.cursor(at: try point(on: "plain", in: editor)) == .iBeam)
        #expect(panel.cursor(at: try point(on: "link", in: editor)) == .pointingHand)
        #expect(panel.cursor(at: try point(on: "1]", in: editor)) == .pointingHand)
        let table = try #require(editor.subviews.first { $0 is TableOverlayView })
        #expect(panel.cursor(at: center(table)) == .iBeam)
        #expect(panel.cursor(at: NSPoint(x: 200, y: 20)) == .iBeam)
        #expect(panel.cursor(at: NSPoint(x: 2, y: 200)) == nil)

        // The caret's line shows the link's source, which a click edits.
        editor.setSelectedRange((text as NSString).range(of: "link"))
        #expect(panel.cursor(at: try point(on: "link", in: editor)) == .iBeam)
    }

    @Test("The header shows the arrow except over a title being edited")
    func headerCursors() {
        let panel = makePanel()
        let header = panel.headerView
        #expect(panel.cursor(at: center(header.pinButton)) == .arrow)
        #expect(panel.cursor(at: center(header.titleField)) == .arrow)
        panel.makeFirstResponder(header.titleField)
        #expect(panel.cursor(at: center(header.titleField)) == .iBeam)
        panel.makeFirstResponder(panel.editorView)
        #expect(panel.cursor(at: center(header.titleField)) == .arrow)
    }

    @Test("The heading list shows the arrow over its rows, although the editor lies below, and the text cursor in its search field")
    func headingListCursors() throws {
        let panel = makePanel()
        panel.toggleHeadingList(nil)
        let list = try #require(panel.headingList)
        let row = center(list.tableView)
        #expect(panel.cursor(at: row) == .arrow)
        #expect(panel.cursor(at: center(list.searchField)) == .iBeam)

        // AppKit asks the editor for a cursor even where the list covers it.
        NSCursor.crosshair.set()
        panel.editorView.cursorUpdate(with: try #require(NSEvent.enterExitEvent(
            with: .cursorUpdate, location: row, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber,
            context: nil, eventNumber: 0, trackingNumber: 0, userData: nil
        )))
        #expect(NSCursor.current == .arrow)

        panel.toggleHeadingList(nil)
        #expect(panel.cursor(at: row) == .iBeam)
    }
}
