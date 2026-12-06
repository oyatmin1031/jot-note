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

    public init() {}

    public func applyAdditionalPreview(
        to textStorage: NSTextStorage,
        document: MarkdownParsedDocument,
        activeRange: NSRange,
        baseFontSize: CGFloat
    ) {
        let fullRange = NSRange(location: 0, length: textStorage.length)
        guard fullRange.length > 0 else {
            hadMathAttributesInLastPass = false
            return
        }

        let spans = LatexMathParser.parse(in: document)
        if spans.isEmpty {
            if hadMathAttributesInLastPass {
                invalidateMathLayout(in: textStorage, range: fullRange)
                hadMathAttributesInLastPass = false
            }
            return
        }

        let baseFont = NSFont.systemFont(ofSize: baseFontSize)
        var appliedAnyMathControl = false

        for span in spans {
            guard NSMaxRange(span.fullRange) <= textStorage.length else { continue }

            if isRangeActive(span.fullRange, activeRange: activeRange) {
                // Ensure multi-line active math blocks reveal 100% raw LaTeX even if inner `_` or `*` was parsed as emphasis.
                textStorage.addAttributes(
                    [
                        .font: baseFont,
                        .foregroundColor: NSColor.textColor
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
                .font: NSFont.systemFont(ofSize: targetFontSize),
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
            invalidateMathLayout(in: textStorage, range: fullRange)
        }
        hadMathAttributesInLastPass = appliedAnyMathControl
    }

    private func applyMalformedFallbackStyle(
        for span: LatexMathSpan,
        in textStorage: NSTextStorage,
        fontSize: CGFloat
    ) {
        let monoSize = max(10, (fontSize * 0.90).rounded())
        let monoFont = NSFont.monospacedSystemFont(ofSize: monoSize, weight: .regular)
        let errorTint = NSColor.systemRed.withAlphaComponent(0.08)

        textStorage.removeAttribute(.jotMathExpression, range: span.fullRange)
        textStorage.removeAttribute(.jotSyntaxHidden, range: span.fullRange)
        textStorage.removeAttribute(.strikethroughStyle, range: span.fullRange)

        textStorage.addAttributes(
            [
                .font: monoFont,
                .foregroundColor: NSColor.textColor,
                .backgroundColor: errorTint,
                .jotCodeBackground: true
            ],
            range: span.fullRange
        )

        if span.openMarkerRange.length > 0 {
            textStorage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: span.openMarkerRange)
        }
        if span.closeMarkerRange.length > 0 {
            textStorage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: span.closeMarkerRange)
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

    private func invalidateMathLayout(in textStorage: NSTextStorage, range: NSRange) {
        for layoutManager in textStorage.layoutManagers {
            layoutManager.invalidateGlyphs(forCharacterRange: range, changeInLength: 0, actualCharacterRange: nil)
            layoutManager.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
        }
    }

    private func isRangeActive(_ targetRange: NSRange, activeRange: NSRange) -> Bool {
        if activeRange.length == 0 {
            return NSLocationInRange(activeRange.location, targetRange)
                || activeRange.location == NSMaxRange(targetRange)
        }
        if targetRange.length == 0 {
            return NSLocationInRange(targetRange.location, activeRange)
        }
        return NSIntersectionRange(targetRange, activeRange).length > 0
    }
}
