import AppKit

/// Attributed-string payload attaching a parsed and laid-out LaTeX math expression to `NSTextStorage`
/// without mutating `NSTextStorage.string`.
public final class JotMathExpressionAttribute: NSObject, @unchecked Sendable {
    public let span: LatexMathSpan
    public let layout: MathRenderedLayout
    public let isCenteredBlock: Bool

    public init(span: LatexMathSpan, layout: MathRenderedLayout, isCenteredBlock: Bool) {
        self.span = span
        self.layout = layout
        self.isCenteredBlock = isCenteredBlock
        super.init()
    }

    public override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? JotMathExpressionAttribute else { return false }
        return span == other.span
            && isCenteredBlock == other.isCenteredBlock
            && layout.size == other.layout.size
            && layout.isFallback == other.layout.isFallback
    }

    public override var hash: Int {
        var hasher = Hasher()
        hasher.combine(span.fullRange.location)
        hasher.combine(span.fullRange.length)
        hasher.combine(span.latex)
        hasher.combine(isCenteredBlock)
        hasher.combine(Double(layout.size.width))
        hasher.combine(Double(layout.size.height))
        return hasher.finalize()
    }
}

/// Live-preview extension rendering inactive inline (`$...$`) and display (`$$...$$`) LaTeX math natively.
@MainActor
public final class LatexMathLivePreviewExtension: LivePreviewExtension {
    private var hadMathAttributesInLastPass = false
    private var theme: AppTheme = .system
    private var caretRange: NSRange?

    public init() {}

    public func updateTheme(_ theme: AppTheme) {
        self.theme = theme
    }

    public func updateCaretRange(_ caretRange: NSRange) {
        self.caretRange = caretRange
    }

    public func applyAdditionalPreview(
        to textStorage: NSTextStorage,
        note: ParsedMarkdownNote,
        activeRange: NSRange,
        baseFontSize: CGFloat
    ) {
        let fullRange = NSRange(location: 0, length: textStorage.length)
        guard fullRange.length > 0 else {
            hadMathAttributesInLastPass = false
            return
        }

        let spans = LatexMathParser.parse(in: note)
        if spans.isEmpty {
            if hadMathAttributesInLastPass {
                LivePreviewStyler.invalidateLayout(in: textStorage, range: fullRange)
                hadMathAttributesInLastPass = false
            }
            return
        }

        let baseFont = EditorFonts.body(size: baseFontSize)
        var appliedAnyMathControl = false

        for span in spans {
            guard NSMaxRange(span.fullRange) <= textStorage.length else { continue }

            // Math within a line shows its source only when the caret touches it, like bold or links; a block of its
            // own does so for the whole line.
            let revealRange = span.isStandaloneBlock ? activeRange : caretRange ?? activeRange
            if LivePreviewStyler.isRangeActive(span.fullRange, activeRange: revealRange) {
                // Ensure multi-line active math blocks reveal 100% raw LaTeX even if inner `_` or `*` was parsed as emphasis.
                textStorage.addAttributes(
                    [
                        .font: baseFont,
                        .foregroundColor: theme.palette.text
                    ],
                    range: span.fullRange
                )
                textStorage.removeAttribute(.jotSyntaxHidden, range: span.fullRange)
                textStorage.removeAttribute(.jotMathExpression, range: span.fullRange)
                textStorage.removeAttribute(.strikethroughStyle, range: span.fullRange)
                continue
            }

            let targetFontSize = resolvedFontSize(for: span, in: textStorage, fallback: baseFontSize)
            let rendered = MathExpressionRenderer.layout(
                span.latex,
                fontSize: targetFontSize,
                displayStyle: span.isDisplay
            )

            if rendered.isFallback {
                applyMalformedFallbackStyle(for: span, in: textStorage, fontSize: targetFontSize)
                continue
            }

            let payload = JotMathExpressionAttribute(
                span: span,
                layout: rendered,
                isCenteredBlock: span.isStandaloneBlock
            )

            var attributes: [NSAttributedString.Key: Any] = [
                .jotMathExpression: payload,
                .font: EditorFonts.body(size: targetFontSize),
                .foregroundColor: NSColor.clear
            ]

            if span.isStandaloneBlock {
                let centered = NSMutableParagraphStyle()
                centered.alignment = .center
                centered.paragraphSpacingBefore = 4
                centered.paragraphSpacing = 4
                attributes[.paragraphStyle] = centered
            }

            textStorage.removeAttribute(.strikethroughStyle, range: span.fullRange)
            textStorage.removeAttribute(.jotSyntaxHidden, range: span.fullRange)
            textStorage.addAttributes(attributes, range: span.fullRange)
            appliedAnyMathControl = true
        }

        if appliedAnyMathControl || hadMathAttributesInLastPass {
            LivePreviewStyler.invalidateLayout(in: textStorage, range: fullRange)
        }
        hadMathAttributesInLastPass = appliedAnyMathControl
    }

    private func applyMalformedFallbackStyle(
        for span: LatexMathSpan,
        in textStorage: NSTextStorage,
        fontSize: CGFloat
    ) {
        let monoSize = max(10, (fontSize * 0.90).rounded())
        let monoFont = EditorFonts.code(size: monoSize, weight: .regular)
        let errorTint = NSColor.systemRed.withAlphaComponent(0.08)

        textStorage.removeAttribute(.jotMathExpression, range: span.fullRange)
        textStorage.removeAttribute(.jotSyntaxHidden, range: span.fullRange)
        textStorage.removeAttribute(.strikethroughStyle, range: span.fullRange)

        textStorage.addAttributes(
            [
                .font: monoFont,
                .foregroundColor: theme.palette.text,
                .backgroundColor: errorTint,
                .jotCodeBackground: true
            ],
            range: span.fullRange
        )

        if span.openMarkerRange.length > 0 {
            textStorage.addAttribute(.foregroundColor, value: theme.palette.secondaryText, range: span.openMarkerRange)
        }
        if span.closeMarkerRange.length > 0 {
            textStorage.addAttribute(.foregroundColor, value: theme.palette.secondaryText, range: span.closeMarkerRange)
        }
    }

    private func resolvedFontSize(for span: LatexMathSpan, in textStorage: NSTextStorage, fallback: CGFloat) -> CGFloat {
        guard span.contentRange.length > 0, span.contentRange.location < textStorage.length else {
            return fallback
        }
        if let font = textStorage.attribute(.font, at: span.contentRange.location, effectiveRange: nil) as? NSFont,
           font.pointSize >= fallback {
            return font.pointSize
        }
        return fallback
    }
}
