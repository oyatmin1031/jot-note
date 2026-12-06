import AppKit
import Testing
@testable import JotNoteCore

@Suite("NoteEditorView")
@MainActor
struct NoteEditorViewTests {
    @Test("Configures plain Markdown editing defaults and accepts first responder")
    func defaults() {
        let editor = NoteEditorView(frame: NSRect(x: 0, y: 0, width: 500, height: 350))
        #expect(editor.acceptsFirstResponder)
        #expect(editor.isRichText == false)
        #expect(editor.allowsUndo)
        #expect(editor.isAutomaticQuoteSubstitutionEnabled == false)
        #expect(editor.isAutomaticDashSubstitutionEnabled == false)
        #expect(editor.string == "")
    }

    @Test("Plain text insertion preserves exact Markdown characters")
    func plainTyping() {
        let editor = NoteEditorView(frame: NSRect(x: 0, y: 0, width: 500, height: 350))
        editor.insertText("# Hello Jot Note\n- [ ] item", replacementRange: NSRange(location: 0, length: 0))
        #expect(editor.string == "# Hello Jot Note\n- [ ] item")
    }

    @Test("Esc invokes hide callback only when IME marked text is inactive")
    func escapeRespectsMarkedText() {
        let editor = NoteEditorView(frame: NSRect(x: 0, y: 0, width: 500, height: 350))
        var escapeTriggeredCount = 0
        editor.onEscapeWithoutMarkedText = {
            escapeTriggeredCount += 1
        }

        // Simulate active Korean Hangul IME composition.
        editor.setMarkedText(
            "한",
            selectedRange: NSRange(location: 1, length: 0),
            replacementRange: NSRange(location: 0, length: 0)
        )
        #expect(editor.hasMarkedText())

        editor.cancelOperation(nil)
        #expect(escapeTriggeredCount == 0)

        // End composition and press Esc again.
        editor.unmarkText()
        #expect(editor.hasMarkedText() == false)

        editor.cancelOperation(nil)
        #expect(escapeTriggeredCount == 1)
    }

    @Test("Font size update and live preview hook respect marked text guard")
    func fontSizeAndLivePreviewGuard() {
        let editor = NoteEditorView(frame: NSRect(x: 0, y: 0, width: 500, height: 350))
        editor.string = "# Title"

        var livePreviewPassCount = 0
        editor.onLivePreviewPassRequested = { _ in
            livePreviewPassCount += 1
        }

        editor.setMarkedText(
            "ㄱ",
            selectedRange: NSRange(location: 1, length: 0),
            replacementRange: NSRange(location: 7, length: 0)
        )
        #expect(editor.hasMarkedText())

        editor.requestLivePreviewPassIfAllowed()
        #expect(livePreviewPassCount == 0)

        editor.unmarkText()
        editor.applyEditorFontSize(18)

        #expect(editor.font?.pointSize == 18)
        #expect(editor.string == "# Titleㄱ")
        #expect(livePreviewPassCount == 1)
    }

    @Test("unmarkText invokes onIMECompositionDidEnd once when committing marked text and avoids duplicates on cancelOperation")
    func imeCompositionDidEndCallback() {
        let editor = NoteEditorView(frame: NSRect(x: 0, y: 0, width: 500, height: 350))
        var endCount = 0
        editor.onIMECompositionDidEnd = {
            endCount += 1
        }

        // Calling unmarkText with no active marked text does not emit.
        editor.unmarkText()
        #expect(endCount == 0)

        // Start marked text and commit via unmarkText -> emits once.
        editor.setMarkedText(
            "한",
            selectedRange: NSRange(location: 1, length: 0),
            replacementRange: NSRange(location: 0, length: 0)
        )
        #expect(editor.hasMarkedText())
        editor.unmarkText()
        #expect(editor.hasMarkedText() == false)
        #expect(endCount == 1)

        // Canceling active marked text emits at most once (no duplicate call).
        editor.setMarkedText(
            "글",
            selectedRange: NSRange(location: 1, length: 0),
            replacementRange: NSRange(location: 1, length: 0)
        )
        editor.cancelOperation(nil)
        #expect(editor.hasMarkedText() == false)
        #expect(endCount <= 2)
        let afterCancelCount = endCount
        editor.unmarkText()
        #expect(endCount == afterCancelCount)
    }
}
