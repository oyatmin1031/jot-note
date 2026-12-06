import AppKit
import Testing
@testable import JotNoteCore

@Suite("LivePreview")
@MainActor
struct LivePreviewTests {
    @Test("Slice 1: Keeps backing Markdown pure and hides heading syntax only on inactive lines")
    func headingActiveVsInactive() {
        let editor = NoteEditorView(frame: NSRect(x: 0, y: 0, width: 520, height: 360))
        editor.applyEditorFontSize(15)
        editor.string = "# Heading One\n## Heading Two\nBody line"

        // Place cursor on line 3 ("Body line") -> lines 1 and 2 are inactive.
        editor.setSelectedRange(NSRange(location: 30, length: 0))
        editor.requestLivePreviewPassIfAllowed()

        #expect(editor.string == "# Heading One\n## Heading Two\nBody line")

        let storage = try! #require(editor.textStorage)
        // "# " on line 1 should be hidden
        let h1MarkerFont = storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        let h1MarkerColor = storage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        #expect((h1MarkerFont?.pointSize ?? 99) < 0.1)
        #expect(h1MarkerColor == NSColor.clear)

        // "Heading One" should be scaled larger than base font (15pt) and bold
        let h1TextFont = storage.attribute(.font, at: 2, effectiveRange: nil) as? NSFont
        #expect((h1TextFont?.pointSize ?? 0) > 20)
        #expect(NSFontManager.shared.traits(of: h1TextFont!).contains(.boldFontMask))

        // "## " on line 2 should be hidden, "Heading Two" larger than body but smaller than H1
        let h2MarkerFont = storage.attribute(.font, at: 14, effectiveRange: nil) as? NSFont
        #expect((h2MarkerFont?.pointSize ?? 99) < 0.1)
        let h2TextFont = storage.attribute(.font, at: 17, effectiveRange: nil) as? NSFont
        #expect((h2TextFont?.pointSize ?? 0) > 15)
        #expect((h2TextFont?.pointSize ?? 99) < (h1TextFont?.pointSize ?? 0))

        // Move cursor onto line 1 ("# Heading One") -> line 1 becomes active (raw Markdown)
        editor.setSelectedRange(NSRange(location: 4, length: 0))
        editor.requestLivePreviewPassIfAllowed()

        let activeH1MarkerFont = storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        let activeH1MarkerColor = storage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        #expect(activeH1MarkerFont?.pointSize == 15)
        #expect(activeH1MarkerColor == NSColor.textColor)
        #expect(editor.string == "# Heading One\n## Heading Two\nBody line")
    }

    @Test("Slice 2: Renders bold, italic, strikethrough, inline code on inactive lines and preserves plain Markdown copy")
    func inlineFormattingAndCopyPaste() throws {
        let editor = NoteEditorView(frame: NSRect(x: 0, y: 0, width: 520, height: 360))
        editor.applyEditorFontSize(15)
        let markdown = "**bold** *ital* _under_ ~~strike~~ `code` snake_case_var\ncursor"
        editor.string = markdown
        editor.setSelectedRange(NSRange(location: markdown.utf16.count, length: 0))

        let storage = try #require(editor.textStorage)
        let ns = markdown as NSString

        // **bold** -> markers hidden, "bold" has bold trait
        let boldOpen = ns.range(of: "**")
        #expect((storage.attribute(.font, at: boldOpen.location, effectiveRange: nil) as? NSFont)?.pointSize ?? 99 < 0.1)
        let boldText = ns.range(of: "bold")
        let boldFont = try #require(storage.attribute(.font, at: boldText.location, effectiveRange: nil) as? NSFont)
        #expect(NSFontManager.shared.traits(of: boldFont).contains(.boldFontMask))

        // *ital* -> "ital" has italic trait
        let italText = ns.range(of: "ital")
        let italFont = try #require(storage.attribute(.font, at: italText.location, effectiveRange: nil) as? NSFont)
        #expect(NSFontManager.shared.traits(of: italFont).contains(.italicFontMask))

        // _under_ -> "under" has italic trait
        let underText = ns.range(of: "under")
        let underFont = try #require(storage.attribute(.font, at: underText.location, effectiveRange: nil) as? NSFont)
        #expect(NSFontManager.shared.traits(of: underFont).contains(.italicFontMask))

        // ~~strike~~ -> "strike" has strikethroughStyle
        let strikeText = ns.range(of: "strike")
        let strikeStyle = storage.attribute(.strikethroughStyle, at: strikeText.location, effectiveRange: nil) as? Int
        #expect(strikeStyle == NSUnderlineStyle.single.rawValue)

        // `code` -> "code" has fixed-pitch monospace font and a (layout-manager drawn) rounded background
        let codeText = ns.range(of: "code")
        let codeFont = try #require(storage.attribute(.font, at: codeText.location, effectiveRange: nil) as? NSFont)
        #expect(codeFont.isFixedPitch)
        #expect(storage.attribute(.jotInlineCode, at: codeText.location, effectiveRange: nil) as? Bool == true)

        // snake_case_var -> underscores inside identifiers are NOT italic
        let snakeRange = ns.range(of: "case")
        let snakeFont = try #require(storage.attribute(.font, at: snakeRange.location, effectiveRange: nil) as? NSFont)
        #expect(!NSFontManager.shared.traits(of: snakeFont).contains(.italicFontMask))

        // Copying selected range across hidden syntax copies exact plain Markdown
        let pasteboard = NSPasteboard.withUniqueName()
        pasteboard.clearContents()
        let firstLineRange = ns.lineRange(for: NSRange(location: 0, length: 0))
        let trimmedLineRange = NSRange(location: 0, length: firstLineRange.length - 1)
        editor.setSelectedRange(trimmedLineRange)
        let wrote = editor.writeSelection(to: pasteboard, types: editor.writablePasteboardTypes)
        #expect(wrote)
        #expect(pasteboard.string(forType: .string) == "**bold** *ital* _under_ ~~strike~~ `code` snake_case_var")
    }

    @Test("Slice 3: Fenced code blocks render monospace with background when inactive and reveal entire block when active")
    func fencedCodeBlockActiveAndInactive() throws {
        let editor = NoteEditorView(frame: NSRect(x: 0, y: 0, width: 520, height: 360))
        editor.applyEditorFontSize(15)
        let markdown = """
        Outside line
        ```swift
        let a = "**not bold**"
        let b = 2
        ```
        After line
        """
        editor.string = markdown
        let ns = markdown as NSString

        // Cursor on "After line" -> fenced code block is inactive
        let afterRange = ns.range(of: "After line")
        editor.setSelectedRange(NSRange(location: afterRange.location, length: 0))

        let storage = try #require(editor.textStorage)
        let openFence = ns.range(of: "```swift")
        let codeLine = ns.range(of: "let a")
        let notBold = ns.range(of: "not bold")
        let closeFence = ns.range(of: "```", options: .backwards)

        // Fence markers hidden when inactive
        #expect((storage.attribute(.font, at: openFence.location, effectiveRange: nil) as? NSFont)?.pointSize ?? 99 < 0.1)
        #expect((storage.attribute(.font, at: closeFence.location, effectiveRange: nil) as? NSFont)?.pointSize ?? 99 < 0.1)

        // Code content is monospace inside one block-level box, and **not bold** is NOT bold
        let codeFont = try #require(storage.attribute(.font, at: codeLine.location, effectiveRange: nil) as? NSFont)
        #expect(codeFont.isFixedPitch)
        let blockMeta = try #require(storage.attribute(.jotCodeBlock, at: codeLine.location, effectiveRange: nil) as? JotCodeBlockMetadata)
        #expect(blockMeta.isActive == false)
        #expect(blockMeta.language == "swift")
        #expect(NSLocationInRange(openFence.location, blockMeta.fullRange))
        #expect(NSLocationInRange(closeFence.location, blockMeta.fullRange))
        let innerFont = try #require(storage.attribute(.font, at: notBold.location, effectiveRange: nil) as? NSFont)
        #expect(!NSFontManager.shared.traits(of: innerFont).contains(.boldFontMask))

        // Move cursor into first code line -> ENTIRE fenced code block becomes active (opening & closing fences visible!)
        editor.setSelectedRange(NSRange(location: codeLine.location, length: 0))
        let activeOpenFont = try #require(storage.attribute(.font, at: openFence.location, effectiveRange: nil) as? NSFont)
        let activeCloseFont = try #require(storage.attribute(.font, at: closeFence.location, effectiveRange: nil) as? NSFont)
        #expect(activeOpenFont.pointSize >= 13)
        #expect(activeCloseFont.pointSize >= 13)
        // Active fences are shown dimmed inside the box
        #expect(storage.attribute(.foregroundColor, at: openFence.location, effectiveRange: nil) as? NSColor == AppTheme.system.palette.codeFence)
        #expect((storage.attribute(.jotCodeBlock, at: openFence.location, effectiveRange: nil) as? JotCodeBlockMetadata)?.isActive == true)
        #expect(editor.string == markdown)
    }

    @Test("Slice 4: Renders unordered/ordered lists, blockquotes, and horizontal rules on inactive lines")
    func listsBlockquotesAndHorizontalRules() throws {
        let editor = NoteEditorView(frame: NSRect(x: 0, y: 0, width: 520, height: 360))
        editor.applyEditorFontSize(15)
        let markdown = """
        - **bullet** item
          * nested item
        1. ordered item
        > quoted **text**
        ---
        cursor line
        """
        editor.string = markdown
        let ns = markdown as NSString
        editor.setSelectedRange(NSRange(location: ns.range(of: "cursor line").location, length: 0))

        let storage = try #require(editor.textStorage)

        // Unordered list `- ` -> bullet attribute + hidden `-` + bold inside content
        let dashIdx = ns.range(of: "- ").location
        #expect(storage.attribute(.jotBullet, at: dashIdx, effectiveRange: nil) as? Bool == true)
        #expect((storage.attribute(.font, at: dashIdx, effectiveRange: nil) as? NSFont)?.pointSize ?? 99 < 0.1)
        let bulletBold = ns.range(of: "bullet")
        let bulletBoldFont = try #require(storage.attribute(.font, at: bulletBold.location, effectiveRange: nil) as? NSFont)
        #expect(NSFontManager.shared.traits(of: bulletBoldFont).contains(.boldFontMask))

        // Nested `* ` -> bullet attribute + greater headIndent than top-level
        let starIdx = ns.range(of: "  * nested").location + 2
        #expect(storage.attribute(.jotBullet, at: starIdx, effectiveRange: nil) as? Bool == true)
        let topPara = try #require(storage.attribute(.paragraphStyle, at: dashIdx, effectiveRange: nil) as? NSParagraphStyle)
        let nestedPara = try #require(storage.attribute(.paragraphStyle, at: starIdx, effectiveRange: nil) as? NSParagraphStyle)
        #expect(nestedPara.headIndent > topPara.headIndent)

        // Ordered list `1. ` -> muted marker color + headIndent
        let ordIdx = ns.range(of: "1. ").location
        #expect(storage.attribute(.foregroundColor, at: ordIdx, effectiveRange: nil) as? NSColor == NSColor.secondaryLabelColor)
        let ordPara = try #require(storage.attribute(.paragraphStyle, at: ordIdx, effectiveRange: nil) as? NSParagraphStyle)
        #expect(ordPara.headIndent > 0)

        // Blockquote `> ` -> marker hidden, blockquote depth attribute, secondaryLabelColor on content
        let quoteIdx = ns.range(of: "> ").location
        #expect((storage.attribute(.font, at: quoteIdx, effectiveRange: nil) as? NSFont)?.pointSize ?? 99 < 0.1)
        let quotedWord = ns.range(of: "quoted")
        #expect(storage.attribute(.jotBlockquoteDepth, at: quotedWord.location, effectiveRange: nil) as? Int == 1)
        #expect(storage.attribute(.foregroundColor, at: quotedWord.location, effectiveRange: nil) as? NSColor == NSColor.secondaryLabelColor)

        // Horizontal rule `---` -> hidden syntax + jotHorizontalRule + minimumLineHeight preserved
        let hrIdx = ns.range(of: "---").location
        #expect((storage.attribute(.font, at: hrIdx, effectiveRange: nil) as? NSFont)?.pointSize ?? 99 < 0.1)
        #expect(storage.attribute(.jotHorizontalRule, at: hrIdx, effectiveRange: nil) as? Bool == true)
        let hrPara = try #require(storage.attribute(.paragraphStyle, at: hrIdx, effectiveRange: nil) as? NSParagraphStyle)
        #expect(hrPara.minimumLineHeight >= 15)

        // Move cursor onto blockquote line -> raw `> ` visible again
        editor.setSelectedRange(NSRange(location: quotedWord.location, length: 0))
        #expect((storage.attribute(.font, at: quoteIdx, effectiveRange: nil) as? NSFont)?.pointSize == 15)
        #expect(storage.attribute(.foregroundColor, at: quoteIdx, effectiveRange: nil) as? NSColor == NSColor.textColor)
    }

    @Test("Slice 5: Links hide markup when inactive, preserve URLs with underscores, and open on inactive click or active Cmd+Click")
    func linksAndClickHandling() throws {
        let editor = NoteEditorView(frame: NSRect(x: 0, y: 0, width: 520, height: 360))
        editor.applyEditorFontSize(15)

        var openedURLs: [URL] = []
        editor.livePreviewController.urlOpener = { url in
            openedURLs.append(url)
            return true
        }

        let markdown = "Visit [Jot Note](https://example.com/foo_bar_(v1)) and ![img](a.png)\ncursor"
        editor.string = markdown
        let ns = markdown as NSString
        editor.setSelectedRange(NSRange(location: ns.range(of: "cursor").location, length: 0))

        let storage = try #require(editor.textStorage)
        let openBracket = ns.range(of: "[Jot Note]")
        let labelRange = ns.range(of: "Jot Note")
        let closePart = ns.range(of: "](https://example.com/foo_bar_(v1))")

        // On inactive line, `[` and `](url)` are hidden and `Jot Note` has `.link`
        #expect((storage.attribute(.font, at: openBracket.location, effectiveRange: nil) as? NSFont)?.pointSize ?? 99 < 0.1)
        #expect((storage.attribute(.font, at: closePart.location, effectiveRange: nil) as? NSFont)?.pointSize ?? 99 < 0.1)
        let linkAttr = storage.attribute(.link, at: labelRange.location, effectiveRange: nil) as? URL
        #expect(linkAttr == URL(string: "https://example.com/foo_bar_(v1)"))

        // Image syntax `![img](a.png)` must NOT be treated as a plain link
        let imgText = ns.range(of: "img")
        #expect(storage.attribute(.link, at: imgText.location, effectiveRange: nil) == nil)

        // Single click on inactive link opens URL
        let handledInactive = editor.handleInteractionClick(at: labelRange.location, modifierFlags: [])
        #expect(handledInactive)
        #expect(openedURLs == [URL(string: "https://example.com/foo_bar_(v1)")!])

        // Caret on line 1 but outside the link -> link stays rendered (span-level reveal)
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        #expect((storage.attribute(.font, at: openBracket.location, effectiveRange: nil) as? NSFont)?.pointSize ?? 99 < 0.1)

        // Caret inside the link -> raw markdown visible, NO `.link`, single click does NOT open
        editor.setSelectedRange(NSRange(location: labelRange.location + 1, length: 0))
        #expect((storage.attribute(.font, at: openBracket.location, effectiveRange: nil) as? NSFont)?.pointSize == 15)
        #expect(storage.attribute(.link, at: labelRange.location, effectiveRange: nil) == nil)

        let handledActivePlain = editor.handleInteractionClick(at: labelRange.location, modifierFlags: [])
        #expect(handledActivePlain == false)
        #expect(openedURLs.count == 1)

        // Cmd+Click on active link DOES open URL
        let handledActiveCmd = editor.handleInteractionClick(at: labelRange.location, modifierFlags: [.command])
        #expect(handledActiveCmd)
        #expect(openedURLs.count == 2)
    }

    @Test("Slice 6: Task checkboxes render on inactive lines and toggle via click or Cmd+Enter")
    func taskCheckboxesAndToggle() throws {
        let editor = NoteEditorView(frame: NSRect(x: 0, y: 0, width: 520, height: 360))
        editor.applyEditorFontSize(15)
        let markdown = "- [ ] Buy milk\n- [x] Done task\nTail"
        editor.string = markdown
        let ns = markdown as NSString
        editor.setSelectedRange(NSRange(location: ns.range(of: "Tail").location, length: 0))

        let storage = try #require(editor.textStorage)

        // Inactive unchecked box: marker hidden, jotCheckbox metadata attached, text not struck through
        let firstMeta = try #require(storage.attribute(.jotCheckbox, at: 0, effectiveRange: nil) as? JotCheckboxMetadata)
        #expect(firstMeta.isChecked == false)
        #expect((storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize ?? 99 < 0.1)
        let buyMilk = ns.range(of: "Buy milk")
        #expect(storage.attribute(.strikethroughStyle, at: buyMilk.location, effectiveRange: nil) == nil)

        // Inactive checked box: isChecked == true, content struck through
        let secondLineStart = ns.range(of: "- [x]").location
        let secondMeta = try #require(storage.attribute(.jotCheckbox, at: secondLineStart, effectiveRange: nil) as? JotCheckboxMetadata)
        #expect(secondMeta.isChecked == true)
        let doneTask = ns.range(of: "Done task")
        #expect(storage.attribute(.strikethroughStyle, at: doneTask.location, effectiveRange: nil) as? Int == NSUnderlineStyle.single.rawValue)

        // Click on inactive checkbox toggles [ ] -> [x] while keeping cursor on "Tail"
        let toggledByClick = editor.handleInteractionClick(at: 0, modifierFlags: [])
        #expect(toggledByClick)
        #expect(editor.string == "- [x] Buy milk\n- [x] Done task\nTail")
        #expect(editor.selectedRange().location == ns.range(of: "Tail").location)

        // Move cursor onto line 1 ("Buy milk") and invoke Cmd+Enter -> toggles [x] -> [ ]
        editor.setSelectedRange(NSRange(location: 8, length: 0))
        let toggledByCmdEnter = editor.toggleCheckboxOnCurrentLine()
        #expect(toggledByCmdEnter)
        #expect(editor.string == "- [ ] Buy milk\n- [x] Done task\nTail")
        #expect(editor.selectedRange() == NSRange(location: 8, length: 0))
    }

    @Test("Slice 7: Skips all live-preview mutations while IME hasMarkedText() is active and resumes after commit")
    func imeMarkedTextGuard() throws {
        let editor = NoteEditorView(frame: NSRect(x: 0, y: 0, width: 520, height: 360))
        editor.applyEditorFontSize(15)
        editor.string = "# Title\n**bold** "
        editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))

        let storage = try #require(editor.textStorage)
        // Line 1 is inactive so "# " is hidden
        #expect((storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize ?? 99 < 0.1)

        var escapeCount = 0
        editor.onEscapeWithoutMarkedText = { escapeCount += 1 }

        // Start Korean IME composition on line 1 replacement or end of line 2
        editor.setMarkedText(
            "하",
            selectedRange: NSRange(location: 1, length: 0),
            replacementRange: NSRange(location: 2, length: 0) // inside line 1 while marked
        )
        #expect(editor.hasMarkedText())

        // Even if we request live preview or toggle checkbox during marked text, nothing mutates line 1's existing attributes
        editor.requestLivePreviewPassIfAllowed()
        #expect((storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize ?? 99 < 0.1)
        #expect(editor.toggleCheckboxOnCurrentLine() == false)

        // Esc during marked text discards/ends composition without hiding panel
        editor.cancelOperation(nil)
        #expect(editor.hasMarkedText() == false)
        #expect(escapeCount == 0)

        // Now live preview has resumed on line 1 (cursor is on line 1 -> raw visible)
        #expect((storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize == 15)

        // Esc without marked text triggers hide callback
        editor.cancelOperation(nil)
        #expect(escapeCount == 1)
    }

    @Test("Slice 9: Installs LivePreviewLayoutManager, draws all preview elements cleanly, and rescales on font zoom")
    func layoutManagerRenderingAndFontZoom() throws {
        let (_, editor) = NoteEditorView.makeScrollView(fontSize: 15)
        editor.frame = NSRect(x: 0, y: 0, width: 520, height: 360)
        #expect(editor.layoutManager is LivePreviewLayoutManager)

        let directEditor = NoteEditorView(frame: NSRect(x: 0, y: 0, width: 520, height: 360))
        #expect(directEditor.layoutManager is LivePreviewLayoutManager)

        let markdown = """
        # H1 Title
        - bullet
        - [ ] unchecked
        - [x] checked
        > quote
        ---
        [link](https://example.com)
        ```swift
        let x = 1
        ```
        cursor
        """
        editor.string = markdown
        let ns = markdown as NSString
        editor.setSelectedRange(NSRange(location: ns.range(of: "cursor").location, length: 0))

        // Force layout & offscreen bitmap draw to exercise LivePreviewLayoutManager drawing paths
        if let layoutManager = editor.layoutManager, let textContainer = editor.textContainer {
            layoutManager.ensureLayout(for: textContainer)
            let rep = try #require(NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: 520,
                pixelsHigh: 360,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ))
            let ctx = try #require(NSGraphicsContext(bitmapImageRep: rep))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = ctx
            editor.draw(editor.bounds)
            NSGraphicsContext.restoreGraphicsState()
        }

        // Zoom font size -> H1 scales up proportionally without losing live preview
        let storage = try #require(editor.textStorage)
        let titleIdx = ns.range(of: "H1 Title").location
        let oldH1Size = (storage.attribute(.font, at: titleIdx, effectiveRange: nil) as? NSFont)?.pointSize ?? 0
        editor.applyEditorFontSize(20)
        let newH1Size = (storage.attribute(.font, at: titleIdx, effectiveRange: nil) as? NSFont)?.pointSize ?? 0
        #expect(newH1Size > oldH1Size)
        #expect((storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize ?? 99 < 0.1)
    }

    @Test("Handles Korean Hangul, emoji UTF-16 surrogate pairs, programmatic string assignment, and LivePreviewExtension")
    func unicodeAndExtensionSeam() throws {
        final class SpyExtension: LivePreviewExtension {
            var callCount = 0
            func applyAdditionalPreview(
                to textStorage: NSTextStorage,
                note: ParsedMarkdownNote,
                activeRange: NSRange,
                baseFontSize: CGFloat
            ) {
                callCount += 1
            }
        }

        let editor = NoteEditorView(frame: NSRect(x: 0, y: 0, width: 520, height: 360))
        let spy = SpyExtension()
        editor.livePreviewController.extensions.append(spy)

        let markdown = "# 📝 한글 제목\n- [ ] 할 일 **굵게**\n끝"
        editor.string = markdown
        #expect(spy.callCount >= 1)

        let ns = markdown as NSString
        editor.setSelectedRange(NSRange(location: ns.range(of: "끝").location, length: 0))

        let storage = try #require(editor.textStorage)
        // "# " hidden even with emoji + Hangul
        #expect((storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize ?? 99 < 0.1)
        // "굵게" has bold trait
        let boldRange = ns.range(of: "굵게")
        let boldFont = try #require(storage.attribute(.font, at: boldRange.location, effectiveRange: nil) as? NSFont)
        #expect(NSFontManager.shared.traits(of: boldFont).contains(.boldFontMask))
        #expect(editor.string == markdown)
    }
}
