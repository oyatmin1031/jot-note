import AppKit
import Testing
@testable import JotNoteCore

@Suite("TableAndFootnote")
@MainActor
struct TableFootnoteTests {
    @Test("Slice 1: Parses GFM pipe tables with alignments, escaped pipes, uneven rows, and ignores fenced code blocks")
    func parseGFMTables() {
        let markdown = """
        Intro
        | Name | Role | Score |
        | :--- | :---: | ---: |
        | Alice \\| Admin | **Lead** | 98 |
        | Bob | User |
        | Carol | QA | 85 | Extra |

        ```markdown
        | Ignored | Table |
        | --- | --- |
        | 1 | 2 |
        ```

        Not | A | Table
        just text
        """

        let document = MarkdownNoteParser.parse(markdown)
        let tables = GFMTableParser.parse(in: document)

        #expect(tables.count == 1)
        let table = tables[0]
        #expect(table.columns == [.left, .center, .right])
        #expect(table.headerCells.map(\.trimmedText) == ["Name", "Role", "Score"])
        #expect(table.rows.count == 3)
        #expect(table.rows[0].map(\.trimmedText) == ["Alice | Admin", "**Lead**", "98"])
        #expect(table.rows[1].map(\.trimmedText) == ["Bob", "User", ""])
        #expect(table.rows[2].map(\.trimmedText) == ["Carol", "QA", "85"])

        let ns = markdown as NSString
        #expect(ns.substring(with: table.headerCells[0].trimmedRange) == "Name")
        #expect(ns.substring(with: table.rows[0][1].trimmedRange) == "**Lead**")
        #expect(table.lineRanges.count == 5)
    }

    @Test("Slice 2: Renders inactive GFM table natively via TableOverlayView without mutating string and switches to raw Markdown on click or cursor entry")
    func tableOverlayRenderingAndActiveSwitching() throws {
        let (_, editor) = NoteEditorView.makeScrollView(fontSize: 15)
        editor.frame = NSRect(x: 0, y: 0, width: 520, height: 420)

        let markdown = """
        Intro line
        | Name | Role | Score |
        | :--- | :---: | ---: |
        | Alice | Admin | 98 |
        | Bob | User | 85 |
        Outro line
        """
        editor.string = markdown
        let ns = markdown as NSString

        // Place cursor on "Outro line" -> table is inactive.
        let outroRange = ns.range(of: "Outro line")
        editor.setSelectedRange(NSRange(location: outroRange.location, length: 0))

        #expect(editor.string == markdown)
        #expect(!editor.string.contains("\u{FFFC}"))

        let storage = try #require(editor.textStorage)
        let headerLoc = ns.range(of: "| Name").location
        let bodyLoc = ns.range(of: "Bob").location
        #expect((storage.attribute(.font, at: headerLoc, effectiveRange: nil) as? NSFont)?.pointSize ?? 99 < 0.1)
        #expect((storage.attribute(.font, at: bodyLoc, effectiveRange: nil) as? NSFont)?.pointSize ?? 99 < 0.1)
        #expect(storage.attribute(.foregroundColor, at: headerLoc, effectiveRange: nil) as? NSColor == NSColor.clear)
        #expect(storage.attribute(.jotSyntaxHidden, at: headerLoc, effectiveRange: nil) as? Bool == true)
        #expect(storage.attribute(.jotTable, at: headerLoc, effectiveRange: nil) is JotTableMetadata)

        let overlays = editor.subviews.compactMap { $0 as? TableOverlayView }
        #expect(overlays.count == 1)
        let overlay = overlays[0]
        #expect(overlay.table.columns == [.left, .center, .right])
        #expect(overlay.frame.width > 100)
        #expect(overlay.frame.height > 40)

        // Ensure layout reserves vertical space for the table so Outro line sits below the overlay
        if let lm = editor.layoutManager, let tc = editor.textContainer {
            lm.ensureLayout(for: tc)
            let outroGlyph = lm.glyphIndexForCharacter(at: outroRange.location)
            let outroRect = lm.lineFragmentRect(forGlyphAt: outroGlyph, effectiveRange: nil)
            let overlayBottomInContainer = overlay.frame.maxY - editor.textContainerOrigin.y
            #expect(outroRect.minY >= overlayBottomInContainer - 1.0)
        }

        // Exercise offscreen drawing of TableOverlayView
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 520,
            pixelsHigh: 420,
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
        overlay.displayIgnoringOpacity(overlay.bounds, in: ctx)
        NSGraphicsContext.restoreGraphicsState()

        // Clicking a cell in TableOverlayView (row 1 = Alice row, column 1 = Admin) switches table back to raw pipe Markdown
        overlay.clickCell(row: 1, column: 1)
        #expect(editor.subviews.compactMap { $0 as? TableOverlayView }.isEmpty)
        #expect((storage.attribute(.font, at: headerLoc, effectiveRange: nil) as? NSFont)?.pointSize == 15)
        #expect(storage.attribute(.foregroundColor, at: headerLoc, effectiveRange: nil) as? NSColor == NSColor.textColor)
        #expect(storage.attribute(.jotSyntaxHidden, at: headerLoc, effectiveRange: nil) == nil)
        let adminRange = ns.range(of: "Admin")
        #expect(editor.selectedRange().location == adminRange.location)
        #expect(editor.string == markdown)

        // Move cursor back outside -> overlay returns
        editor.setSelectedRange(NSRange(location: outroRange.location, length: 0))
        #expect(editor.subviews.compactMap { $0 as? TableOverlayView }.count == 1)

        // IME marked text guard: while composing, requesting live preview or layout change does NOT hide/re-render
        editor.setSelectedRange(NSRange(location: headerLoc, length: 0))
        #expect(editor.subviews.compactMap { $0 as? TableOverlayView }.isEmpty)
        editor.setMarkedText("한", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: outroRange.location, length: 0))
        editor.requestLivePreviewPassIfAllowed()
        editor.frame = NSRect(x: 0, y: 0, width: 640, height: 420)
        editor.layoutSubtreeIfNeeded()
        #expect(editor.subviews.compactMap { $0 as? TableOverlayView }.isEmpty)
        editor.unmarkText()
    }

    @Test("Slice 3: Parses and styles inactive GFM footnote references as superscripts and definition lines with footnote styling")
    func footnoteParsingAndStyling() throws {
        let editor = NoteEditorView(frame: NSRect(x: 0, y: 0, width: 520, height: 360))
        editor.applyEditorFontSize(15)

        let markdown = """
        Body text with ref[^note-1] and `[^ignored]` and [^link](https://example.com).

        ```
        [^fenced]
        ```

        [^note-1]: Footnote **detail** here.
        Tail line
        """
        editor.string = markdown
        let ns = markdown as NSString

        // Put cursor on "Tail line" so both reference and definition lines are inactive.
        let tailRange = ns.range(of: "Tail line")
        editor.setSelectedRange(NSRange(location: tailRange.location, length: 0))

        #expect(editor.string == markdown)
        let storage = try #require(editor.textStorage)

        // 1. Inline reference `[^note-1]` -> `[^` and `]` hidden, `note-1` superscripted
        let refRange = ns.range(of: "[^note-1]")
        let refIdRange = ns.range(of: "note-1", options: [], range: refRange)
        #expect((storage.attribute(.font, at: refRange.location, effectiveRange: nil) as? NSFont)?.pointSize ?? 99 < 0.1)
        #expect((storage.attribute(.font, at: NSMaxRange(refRange) - 1, effectiveRange: nil) as? NSFont)?.pointSize ?? 99 < 0.1)
        let supFont = try #require(storage.attribute(.font, at: refIdRange.location, effectiveRange: nil) as? NSFont)
        #expect(supFont.pointSize < 15)
        let baseline = try #require(storage.attribute(.baselineOffset, at: refIdRange.location, effectiveRange: nil) as? CGFloat)
        #expect(baseline > 0)
        let refMeta = try #require(storage.attribute(.jotFootnoteReference, at: refIdRange.location, effectiveRange: nil) as? JotFootnoteReferenceMetadata)
        #expect(refMeta.id == "note-1")

        // 2. Exclusions: `[^ignored]` in inline code, `[^fenced]` in fenced block, `[^link](url)` link are NOT footnote refs
        let ignoredLoc = ns.range(of: "[^ignored]").location + 2
        let fencedLoc = ns.range(of: "[^fenced]").location + 2
        let linkLoc = ns.range(of: "[^link]").location + 2
        #expect(storage.attribute(.jotFootnoteReference, at: ignoredLoc, effectiveRange: nil) == nil)
        #expect(storage.attribute(.jotFootnoteReference, at: fencedLoc, effectiveRange: nil) == nil)
        #expect(storage.attribute(.jotFootnoteReference, at: linkLoc, effectiveRange: nil) == nil)

        // 3. Definition line `[^note-1]: Footnote **detail** here.` -> distinct footnote styling + bold preserved
        let defLineRange = ns.range(of: "[^note-1]: Footnote **detail** here.")
        let defMeta = try #require(storage.attribute(.jotFootnoteDefinition, at: defLineRange.location, effectiveRange: nil) as? JotFootnoteDefinitionMetadata)
        #expect(defMeta.id == "note-1")
        let detailRange = ns.range(of: "detail", options: [], range: defLineRange)
        let detailFont = try #require(storage.attribute(.font, at: detailRange.location, effectiveRange: nil) as? NSFont)
        #expect(detailFont.pointSize < 15)
        #expect(NSFontManager.shared.traits(of: detailFont).contains(.boldFontMask))
        #expect(storage.attribute(.foregroundColor, at: detailRange.location, effectiveRange: nil) as? NSColor == NSColor.secondaryLabelColor)

        // 4. Move cursor onto reference line -> reveals raw `[^note-1]`
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        #expect((storage.attribute(.font, at: refRange.location, effectiveRange: nil) as? NSFont)?.pointSize == 15)
        #expect(storage.attribute(.baselineOffset, at: refIdRange.location, effectiveRange: nil) == nil)

        // 5. Move cursor onto definition line -> reveals raw `[^note-1]:`
        editor.setSelectedRange(NSRange(location: defLineRange.location, length: 0))
        #expect((storage.attribute(.font, at: defLineRange.location, effectiveRange: nil) as? NSFont)?.pointSize == 15)
        #expect(storage.attribute(.foregroundColor, at: defLineRange.location, effectiveRange: nil) as? NSColor == NSColor.textColor)
    }

    @Test("Slice 4: Clicking inactive footnote reference jumps and scrolls to matching definition and ignores missing or active refs")
    func footnoteClickJumpsAndScrolls() throws {
        let (scrollView, editor) = NoteEditorView.makeScrollView(fontSize: 15)
        scrollView.frame = NSRect(x: 0, y: 0, width: 520, height: 180)
        editor.frame = NSRect(x: 0, y: 0, width: 520, height: 180)

        let filler = (1...30).map { "Filler line \($0)" }.joined(separator: "\n")
        let markdown = """
        See note[^jump] and missing[^missing].
        Cursor parking line
        \(filler)
        [^jump]: Target footnote definition
        """
        editor.string = markdown
        let ns = markdown as NSString

        let parkingLoc = ns.range(of: "Cursor parking line").location
        editor.setSelectedRange(NSRange(location: parkingLoc, length: 0))
        editor.layoutManager?.ensureLayout(for: editor.textContainer!)

        let jumpRef = ns.range(of: "[^jump]")
        let jumpIdLoc = jumpRef.location + 2
        let missingIdLoc = ns.range(of: "[^missing]").location + 2
        let defTargetLoc = ns.range(of: "Target footnote definition").location

        // Unmatched footnote reference does not jump
        let missingHandled = editor.handleInteractionClick(at: missingIdLoc, modifierFlags: [])
        #expect(missingHandled == false)
        #expect(editor.selectedRange().location == parkingLoc)

        // Clicking inactive [^jump] jumps cursor to definition content and scrolls definition into view
        let jumpHandled = editor.handleInteractionClick(at: jumpIdLoc, modifierFlags: [])
        #expect(jumpHandled == true)
        #expect(editor.selectedRange() == NSRange(location: defTargetLoc, length: 0))
        #expect(editor.string == markdown)

        if let lm = editor.layoutManager, let tc = editor.textContainer {
            lm.ensureLayout(for: tc)
            let defGlyph = lm.glyphIndexForCharacter(at: defTargetLoc)
            let defRect = lm.lineFragmentRect(forGlyphAt: defGlyph, effectiveRange: nil)
            let defYInEditor = defRect.midY + editor.textContainerOrigin.y
            let visible = scrollView.documentVisibleRect
            #expect(defYInEditor >= visible.minY && defYInEditor <= visible.maxY)
        }

        // Active line click does NOT jump
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        #expect(editor.handleInteractionClick(at: jumpIdLoc, modifierFlags: []) == false)

        // IME marked text guard blocks click jump
        editor.setSelectedRange(NSRange(location: parkingLoc, length: 0))
        editor.setMarkedText("가", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: parkingLoc, length: 0))
        #expect(editor.handleInteractionClick(at: jumpIdLoc, modifierFlags: []) == false)
        editor.unmarkText()
    }

    @Test("Handles multiple tables, Korean Hangul + emoji UTF-16 ranges, font zoom, and undo history cleanly")
    func unicodeMultiTableZoomAndUndo() throws {
        let (scrollView, editor) = NoteEditorView.makeScrollView(fontSize: 15)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 420),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView = scrollView
        editor.frame = NSRect(x: 0, y: 0, width: 520, height: 420)

        let markdown = """
        | 항목 | 메모 |
        | :--- | ---: |
        | 📝 한글 | **중요** |

        본문 각주[^한글]

        | Col1 | Col2 |
        | :---: | :--- |
        | A | B |

        [^한글]: 한국어 각주 설명
        Tail
        """
        editor.string = markdown
        let ns = markdown as NSString
        editor.setSelectedRange(NSRange(location: ns.range(of: "Tail").location, length: 0))

        // Both tables render as overlays initially
        let overlays = editor.subviews.compactMap { $0 as? TableOverlayView }
        #expect(overlays.count == 2)
        let initialHeight = overlays[0].frame.height

        // Font zoom rescales overlays and preserves footnote superscript
        editor.applyEditorFontSize(22)
        let zoomedOverlays = editor.subviews.compactMap { $0 as? TableOverlayView }
        #expect(zoomedOverlays.count == 2)
        #expect(zoomedOverlays[0].frame.height > initialHeight)

        let storage = try #require(editor.textStorage)
        let refIdLoc = ns.range(of: "[^한글]").location + 2
        let refMeta = try #require(storage.attribute(.jotFootnoteReference, at: refIdLoc, effectiveRange: nil) as? JotFootnoteReferenceMetadata)
        #expect(refMeta.id == "한글")

        // Clicking first table leaves second table rendered as an overlay
        zoomedOverlays[0].clickCell(row: 1, column: 0)
        let remainingOverlays = editor.subviews.compactMap { $0 as? TableOverlayView }
        #expect(remainingOverlays.count == 1)
        #expect(remainingOverlays[0].table.headerCells.map(\.trimmedText) == ["Col1", "Col2"])

        // Editing inside the active table records clean undo without overlay corruption
        let undoManager = try #require(editor.undoManager)
        undoManager.groupsByEvent = false
        undoManager.beginUndoGrouping()
        let insertRange = editor.selectedRange()
        editor.insertText("추가 ", replacementRange: insertRange)
        undoManager.endUndoGrouping()
        #expect(editor.string.contains("추가 📝 한글"))
        undoManager.undo()
        #expect(editor.string == markdown)
    }
}
