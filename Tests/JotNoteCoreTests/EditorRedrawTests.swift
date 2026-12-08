import AppKit
import Testing
@testable import JotNoteCore

@MainActor
@Suite("Editor redraw")
struct EditorRedrawTests {
    private final class RecordingEditor: NoteEditorView {
        var redrawn = NSRect.null

        override func setNeedsDisplay(_ rect: NSRect, avoidAdditionalLayout flag: Bool) {
            redrawn = redrawn.union(rect.intersection(bounds))
            super.setNeedsDisplay(rect, avoidAdditionalLayout: flag)
        }
    }

    private func expectFullRedraw(_ action: String, _ change: (NoteEditorView) -> Void) {
        let editor = RecordingEditor(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        editor.string = "# Heading\nbelow\nlast"
        editor.setSelectedRange(NSRange(location: 20, length: 0))
        editor.redrawn = .null
        change(editor)
        #expect(editor.redrawn == editor.bounds, "\(action)")
    }

    @Test("Every change that can shorten the text redraws the whole editor, leaving no slice of the old last line")
    func redrawsWholeEditor() {
        expectFullRedraw("caret enters a heading") { $0.setSelectedRange(NSRange(location: 3, length: 0)) }
        expectFullRedraw("deleting") { $0.deleteBackward(nil) }
        expectFullRedraw("zooming") { $0.applyEditorFontSize(12) }
        expectFullRedraw("composing Hangul") {
            $0.setMarkedText("하", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: 10, length: 10))
        }
    }
}
