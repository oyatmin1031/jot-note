import AppKit
import Testing
@testable import JotNoteCore

@Suite("LatexMath")
@MainActor
struct LatexMathTests {
    @Test("Slice 1: Parses inline and display LaTeX math while rejecting currency and ignoring code")
    func latexMathParserDetectsMathAndRejectsCurrencyAndCode() {
        let markdown = """
        Inline $E=mc^2$ and $a + b$ here.
        Currency $100 and $200 or $ 50 or $x $ or escaped \\$y$.
        Single display $$x^2 + y^2 = z^2$$ end.
        $$
        \\frac{a}{b}
        $$
        Inline code `$not_math$` and `$$also_not$$`.
        ```latex
        $code_math$
        $$
        x^2
        $$
        ```
        """

        let doc = MarkdownNoteParser.parse(markdown)
        let spans = LatexMathParser.parse(in: doc)
        let ns = markdown as NSString

        #expect(spans.count == 4)

        #expect(spans[0].kind == .inline)
        #expect(spans[0].latex == "E=mc^2")
        #expect(ns.substring(with: spans[0].fullRange) == "$E=mc^2$")

        #expect(spans[1].kind == .inline)
        #expect(spans[1].latex == "a + b")
        #expect(ns.substring(with: spans[1].fullRange) == "$a + b$")

        #expect(spans[2].kind == .display(isStandaloneBlock: false))
        #expect(spans[2].latex == "x^2 + y^2 = z^2")
        #expect(ns.substring(with: spans[2].fullRange) == "$$x^2 + y^2 = z^2$$")

        #expect(spans[3].kind == .display(isStandaloneBlock: true))
        #expect(spans[3].latex.trimmingCharacters(in: .whitespacesAndNewlines) == "\\frac{a}{b}")
    }

    @Test("Slice 1b: Single-line standalone $$...$$ is marked standalone block")
    func standaloneSingleLineDisplayMath() {
        let markdown = "Intro\n  $$\\int_0^1 x\\,dx$$\nOutro"
        let doc = MarkdownNoteParser.parse(markdown)
        let spans = LatexMathParser.parse(in: doc)

        #expect(spans.count == 1)
        #expect(spans[0].kind == .display(isStandaloneBlock: true))
        #expect(spans[0].latex == "\\int_0^1 x\\,dx")
    }

    @Test("Slice 2: MathExpressionParser parses core LaTeX constructs and degrades gracefully on malformed input")
    func mathExpressionParserConstructsAndFallback() {
        let richLatex = #"\sum_{i=1}^{n} \frac{\sqrt[3]{\alpha_i + \hat{x}}}{\Omega} + \sin(\theta) \le \infty \Rightarrow \text{ok} \left( \{ a \} \right)"#
        let parsed = MathExpressionParser.parse(richLatex)
        guard case let .parsed(root) = parsed else {
            Issue.record("Expected rich expression to parse cleanly, got \(parsed)")
            return
        }
        #expect(root != .sequence([]))

        // Verify all required operators/functions/accents/relations parse without fallback
        let samples = [
            #"\prod_{k=1}^{m} \int_0^\infty \lim_{x \to 0} \exp(-x)"#,
            #"\pm \times \div \cdot \ge \ne \approx \equiv \rightarrow \in \subset \forall \exists \partial \nabla"#,
            #"\cos(x) + \tan(y) + \log(z) + \ln(w)"#,
            #"\bar{y} + \vec{v} + \hat{u}"#
        ]
        for sample in samples {
            if case .fallback(_, let reason) = MathExpressionParser.parse(sample) {
                Issue.record("Unexpected fallback for '\(sample)': \(reason)")
            }
        }

        // Malformed / unclosed expressions must fall back gracefully without crashing
        let malformed = [
            #"\frac{1"#,
            #"\sqrt{"#,
            #"x^"#,
            #"\left( x + y"#,
            #"\unknownCommand{a}"#,
            ""
        ]
        for bad in malformed {
            let result = MathExpressionParser.parse(bad)
            guard case .fallback = result else {
                Issue.record("Expected fallback for malformed '\(bad)'")
                return
            }
        }
    }

    @Test("Slice 2b: MathExpressionRenderer lays out, scales with fontSize, and draws in Light and Dark appearances")
    func mathExpressionRendererLayoutScalingAndDrawing() throws {
        let simpleLayout = MathExpressionRenderer.layout("x + y", fontSize: 15, displayStyle: false)
        let fracLayout = MathExpressionRenderer.layout(#"\frac{a}{b}"#, fontSize: 15, displayStyle: false)
        let scaledFracLayout = MathExpressionRenderer.layout(#"\frac{a}{b}"#, fontSize: 24, displayStyle: false)
        let fallbackLayout = MathExpressionRenderer.layout(#"\frac{unclosed"#, fontSize: 15, displayStyle: false)

        #expect(simpleLayout.size.width > 10)
        #expect(fracLayout.size.height > simpleLayout.size.height)
        #expect(scaledFracLayout.size.width > fracLayout.size.width)
        #expect(scaledFracLayout.size.height > fracLayout.size.height)
        #expect(fallbackLayout.isFallback)
        #expect(fallbackLayout.size.width > 10)

        for appearanceName in [NSAppearance.Name.aqua, NSAppearance.Name.darkAqua] {
            let rep = try #require(NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: 200,
                pixelsHigh: 80,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ))
            let ctx = try #require(NSGraphicsContext(bitmapImageRep: rep))
            let appearance = try #require(NSAppearance(named: appearanceName))
            appearance.performAsCurrentDrawingAppearance {
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = ctx

                let targetRect = NSRect(x: 10, y: 10, width: fracLayout.size.width, height: fracLayout.size.height)
                MathExpressionRenderer.draw(
                    fracLayout,
                    in: targetRect,
                    textColor: .textColor,
                    context: ctx.cgContext,
                    isFlipped: false
                )
                NSGraphicsContext.restoreGraphicsState()
            }

            // Verify at least one non-transparent pixel was drawn
            let data = try #require(rep.bitmapData)
            var nonZeroAlpha = false
            for idx in stride(from: 3, to: rep.bytesPerRow * rep.pixelsHigh, by: 4) {
                if data[idx] > 0 {
                    nonZeroAlpha = true
                    break
                }
            }
            #expect(nonZeroAlpha)
        }
    }

    @Test("Slice 3: Live preview renders inline and centered display math without mutating backing string, reveals raw on cursor/click, and handles malformed input")
    func livePreviewMathIntegration() throws {
        let (_, editor) = NoteEditorView.makeScrollView(fontSize: 15)
        editor.frame = NSRect(x: 0, y: 0, width: 560, height: 420)

        let markdown = """
        Inline $E=mc^2$ and currency $100 and $200 here.
        $$
        \\frac{a}{b}
        $$
        Broken $\\frac{1$ here.
        Tail
        """
        editor.string = markdown
        let ns = markdown as NSString
        let tailLoc = ns.range(of: "Tail").location
        editor.setSelectedRange(NSRange(location: tailLoc, length: 0))

        // Backing string must remain 100% pure Markdown (never \u{FFFC})
        #expect(editor.string == markdown)
        #expect(!editor.string.contains("\u{FFFC}"))

        let storage = try #require(editor.textStorage)

        // Inactive inline math $E=mc^2$ has .jotMathExpression attribute
        let inlineMathRange = ns.range(of: "$E=mc^2$")
        let inlineAttr = try #require(storage.attribute(.jotMathExpression, at: inlineMathRange.location, effectiveRange: nil) as? JotMathExpressionAttribute)
        #expect(inlineAttr.span.latex == "E=mc^2")
        #expect(inlineAttr.isCenteredBlock == false)
        #expect(inlineAttr.layout.isFallback == false)

        // Currency $100 and $200 has NO .jotMathExpression attribute
        let currencyLoc = ns.range(of: "$100").location
        #expect(storage.attribute(.jotMathExpression, at: currencyLoc, effectiveRange: nil) == nil)

        // Inactive multi-line display math $$...\n\frac{a}{b}\n$$ is centered block
        let blockStart = ns.range(of: "$$").location
        let blockAttr = try #require(storage.attribute(.jotMathExpression, at: blockStart, effectiveRange: nil) as? JotMathExpressionAttribute)
        #expect(blockAttr.isCenteredBlock == true)
        let blockPara = try #require(storage.attribute(.paragraphStyle, at: blockStart, effectiveRange: nil) as? NSParagraphStyle)
        #expect(blockPara.alignment == .center)

        // Malformed inline math $\frac{1$ degrades gracefully to styled raw text (no control-glyph hiding)
        let brokenRange = ns.range(of: "$\\frac{1$")
        #expect(storage.attribute(.jotMathExpression, at: brokenRange.location, effectiveRange: nil) == nil)
        let brokenContentFont = try #require(storage.attribute(.font, at: brokenRange.location + 1, effectiveRange: nil) as? NSFont)
        #expect(brokenContentFont.isFixedPitch)
        #expect(storage.attribute(.foregroundColor, at: brokenRange.location + 1, effectiveRange: nil) as? NSColor != NSColor.clear)

        // Font zoom rescales math layout
        let initialBlockWidth = blockAttr.layout.size.width
        editor.applyEditorFontSize(22)
        let zoomedBlockAttr = try #require(storage.attribute(.jotMathExpression, at: blockStart, effectiveRange: nil) as? JotMathExpressionAttribute)
        #expect(zoomedBlockAttr.layout.size.width > initialBlockWidth)
        editor.applyEditorFontSize(15)

        // Force layout & offscreen draw in both Light and Dark appearance
        if let layoutManager = editor.layoutManager, let textContainer = editor.textContainer {
            layoutManager.ensureLayout(for: textContainer)
            let glyphIdx = layoutManager.glyphIndexForCharacter(at: inlineMathRange.location)
            let rect = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyphIdx, length: 1), in: textContainer)
            #expect(rect.width >= inlineAttr.layout.size.width - 1)

            for appearanceName in [NSAppearance.Name.aqua, NSAppearance.Name.darkAqua] {
                editor.appearance = NSAppearance(named: appearanceName)
                let rep = try #require(NSBitmapImageRep(
                    bitmapDataPlanes: nil,
                    pixelsWide: 560,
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
                NSGraphicsContext.restoreGraphicsState()
            }
            editor.appearance = nil
        }

        // Verify centered display math block actually lays out centered inside the 560pt container
        if let layoutManager = editor.layoutManager, let textContainer = editor.textContainer {
            layoutManager.ensureLayout(for: textContainer)
            let blockGlyphIdx = layoutManager.glyphIndexForCharacter(at: blockStart)
            let blockGlyphLocation = layoutManager.location(forGlyphAt: blockGlyphIdx)
            #expect(blockGlyphLocation.x > 100)
        }

        // Moving cursor into inner line of multi-line display math switches ENTIRE block back to raw LaTeX
        let fracLineLoc = ns.range(of: "\\frac{a}{b}").location
        editor.setSelectedRange(NSRange(location: fracLineLoc, length: 0))
        #expect(storage.attribute(.jotMathExpression, at: blockStart, effectiveRange: nil) == nil)
        #expect(storage.attribute(.jotMathExpression, at: fracLineLoc, effectiveRange: nil) == nil)
        let activeBlockFont = try #require(storage.attribute(.font, at: blockStart, effectiveRange: nil) as? NSFont)
        #expect(activeBlockFont.pointSize == 15)
        #expect(storage.attribute(.foregroundColor, at: blockStart, effectiveRange: nil) as? NSColor == NSColor.textColor)

        // Clicking on inactive inline math reveals raw LaTeX
        editor.setSelectedRange(NSRange(location: tailLoc, length: 0))
        #expect(storage.attribute(.jotMathExpression, at: inlineMathRange.location, effectiveRange: nil) != nil)
        let clicked = editor.handleInteractionClick(at: inlineMathRange.location, modifierFlags: [])
        #expect(clicked)
        #expect(storage.attribute(.jotMathExpression, at: inlineMathRange.location, effectiveRange: nil) == nil)
        #expect(NSLocationInRange(editor.selectedRange().location, inlineMathRange) || editor.selectedRange().location == NSMaxRange(inlineMathRange))

        // IME marked text guard prevents math live-preview mutation while composing, then resumes on unmarkText()
        editor.setSelectedRange(NSRange(location: tailLoc, length: 0))
        #expect(storage.attribute(.jotMathExpression, at: inlineMathRange.location, effectiveRange: nil) != nil)
        editor.setMarkedText("가", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: inlineMathRange.location + 1, length: 0))
        #expect(editor.hasMarkedText())
        editor.requestLivePreviewPassIfAllowed()
        #expect(storage.attribute(.jotMathExpression, at: inlineMathRange.location, effectiveRange: nil) != nil)
        editor.unmarkText()
        #expect(editor.hasMarkedText() == false)
        #expect(storage.attribute(.jotMathExpression, at: inlineMathRange.location, effectiveRange: nil) == nil)
    }

    @Test("Inline math stays rendered while typing elsewhere on its line")
    func inlineMathRevealsOnlyWhenTouched() throws {
        let (_, editor) = NoteEditorView.makeScrollView()
        let text = "- 값은 $e^{10.82} \\approx 50257$가 된다. $e$ 끝"
        editor.string = text
        let storage = try #require(editor.textStorage)
        let nsText = text as NSString
        let first = nsText.range(of: "$e^").location
        let second = nsText.range(of: "$e$").location
        func isRendered(_ location: Int) -> Bool {
            storage.attribute(.jotMathExpression, at: location, effectiveRange: nil) != nil
        }

        editor.setSelectedRange(NSRange(location: nsText.length, length: 0))
        #expect(isRendered(first))
        #expect(isRendered(second))

        editor.setSelectedRange(NSRange(location: second + 1, length: 0))
        #expect(isRendered(first))
        #expect(!isRendered(second))
        #expect(editor.string == text)
    }

    @Test("Handles Korean Hangul, emoji UTF-16 offsets, underscores inside math, and blackboard bold")
    func unicodeAndUnderscoresInsideMath() throws {
        let (_, editor) = NoteEditorView.makeScrollView(fontSize: 15)
        editor.frame = NSRect(x: 0, y: 0, width: 560, height: 300)

        let markdown = "📝 수식 $a_i + b_j \\in \\mathbb{R}$ 확인\ncursor"
        editor.string = markdown
        let ns = markdown as NSString
        editor.setSelectedRange(NSRange(location: ns.range(of: "cursor").location, length: 0))

        let storage = try #require(editor.textStorage)
        let mathRange = ns.range(of: "$a_i + b_j \\in \\mathbb{R}$")
        let attr = try #require(storage.attribute(.jotMathExpression, at: mathRange.location, effectiveRange: nil) as? JotMathExpressionAttribute)
        #expect(attr.layout.isFallback == false)
        #expect(editor.string == markdown)

        // Switching cursor into $a_i + b_j$ reveals raw underscores without italic hiding
        editor.setSelectedRange(NSRange(location: mathRange.location + 2, length: 0))
        let underscoreFont = try #require(storage.attribute(.font, at: mathRange.location + 2, effectiveRange: nil) as? NSFont)
        #expect(underscoreFont.pointSize == 15)
        #expect(storage.attribute(.jotMathExpression, at: mathRange.location, effectiveRange: nil) == nil)
    }
}
