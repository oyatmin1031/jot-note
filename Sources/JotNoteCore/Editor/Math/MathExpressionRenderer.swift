import AppKit
import CoreGraphics
import CoreText

/// Precomputed geometry and vector/text draw commands for a parsed LaTeX math expression.
/// Colors are intentionally NOT baked into `MathRenderedLayout` so `draw(...)` dynamically adapts to Light/Dark appearance.
public struct MathRenderedLayout: @unchecked Sendable {
    fileprivate enum Op {
        case text(line: CTLine, x: CGFloat, y: CGFloat, isMuted: Bool)
        case line(from: CGPoint, to: CGPoint, width: CGFloat)
        case path(CGPath, strokeWidth: CGFloat)
        case badgeBackground(rect: CGRect, cornerRadius: CGFloat)
    }

    public let size: CGSize
    public let ascent: CGFloat
    public let descent: CGFloat
    public let isFallback: Bool
    public let fallbackReason: String?

    fileprivate let ops: [Op]
}

/// Pure-Swift CoreText/CoreGraphics mathematical layout & rendering engine.
public enum MathExpressionRenderer {
    public static func layout(
        _ latex: String,
        fontSize: CGFloat,
        displayStyle: Bool
    ) -> MathRenderedLayout {
        let clampedFont = max(10, fontSize)
        switch MathExpressionParser.parse(latex) {
        case let .parsed(node):
            let box = layoutNode(node, fontSize: clampedFont, displayStyle: displayStyle, isLeadingAtom: true)
            let minHeight = ceil(clampedFont * 1.15)
            let ascent = max(box.ascent, minHeight * 0.78)
            let descent = max(box.descent, minHeight * 0.22)
            let totalWidth = max(4, ceil(box.width))
            let totalHeight = ceil(ascent + descent)
            return MathRenderedLayout(
                size: CGSize(width: totalWidth, height: totalHeight),
                ascent: ascent,
                descent: descent,
                isFallback: false,
                fallbackReason: nil,
                ops: box.ops
            )

        case let .fallback(rawLatex, reason):
            return layoutFallback(rawLatex: rawLatex, reason: reason, fontSize: clampedFont)
        }
    }

    public static func draw(
        _ layout: MathRenderedLayout,
        in rect: NSRect,
        textColor: NSColor,
        context: CGContext,
        isFlipped: Bool
    ) {
        context.saveGState()
        defer { context.restoreGState() }

        let resolvedPrimary = textColor.cgColor
        let resolvedMuted = textColor.withAlphaComponent(0.75).cgColor
        let resolvedBadgeFill = NSColor.systemRed.withAlphaComponent(0.10).cgColor
        let resolvedBadgeStroke = NSColor.systemRed.withAlphaComponent(0.35).cgColor

        let baselineY = isFlipped ? (rect.minY + layout.ascent) : (rect.minY + layout.descent)

        func mapPoint(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            let px = rect.minX + x
            let py = isFlipped ? (baselineY - y) : (baselineY + y)
            return CGPoint(x: px, y: py)
        }

        context.textMatrix = isFlipped ? CGAffineTransform(scaleX: 1, y: -1) : .identity

        for op in layout.ops {
            switch op {
            case let .badgeBackground(badgeRect, cornerRadius):
                let mappedRect: CGRect
                if isFlipped {
                    let topLeft = mapPoint(badgeRect.minX, badgeRect.maxY)
                    mappedRect = CGRect(x: topLeft.x, y: topLeft.y, width: badgeRect.width, height: badgeRect.height)
                } else {
                    let bottomLeft = mapPoint(badgeRect.minX, badgeRect.minY)
                    mappedRect = CGRect(x: bottomLeft.x, y: bottomLeft.y, width: badgeRect.width, height: badgeRect.height)
                }
                let path = CGPath(roundedRect: mappedRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
                context.setFillColor(resolvedBadgeFill)
                context.addPath(path)
                context.fillPath()
                context.setStrokeColor(resolvedBadgeStroke)
                context.setLineWidth(1.0)
                context.addPath(path)
                context.strokePath()

            case let .line(from, to, width):
                let p1 = mapPoint(from.x, from.y)
                let p2 = mapPoint(to.x, to.y)
                context.setStrokeColor(resolvedPrimary)
                context.setLineWidth(width)
                context.setLineCap(.round)
                context.beginPath()
                context.move(to: p1)
                context.addLine(to: p2)
                context.strokePath()

            case let .path(cgPath, strokeWidth):
                var transform = isFlipped
                    ? CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: rect.minX, ty: baselineY)
                    : CGAffineTransform(a: 1, b: 0, c: 0, d: 1, tx: rect.minX, ty: baselineY)
                if let transformed = cgPath.copy(using: &transform) {
                    context.setStrokeColor(resolvedPrimary)
                    context.setLineWidth(strokeWidth)
                    context.setLineJoin(.round)
                    context.setLineCap(.round)
                    context.addPath(transformed)
                    context.strokePath()
                }

            case let .text(line, x, y, isMuted):
                let pos = mapPoint(x, y)
                context.setFillColor(isMuted ? resolvedMuted : resolvedPrimary)
                context.textPosition = pos
                CTLineDraw(line, context)
            }
        }
    }

    // MARK: - Internal Box Model

    private struct Box {
        var width: CGFloat
        var ascent: CGFloat
        var descent: CGFloat
        var ops: [MathRenderedLayout.Op]

        var height: CGFloat { ascent + descent }

        func shifted(dx: CGFloat, dy: CGFloat) -> Box {
            let shiftedOps: [MathRenderedLayout.Op] = ops.map { op in
                switch op {
                case let .text(line, x, y, isMuted):
                    return .text(line: line, x: x + dx, y: y + dy, isMuted: isMuted)
                case let .line(from, to, width):
                    return .line(
                        from: CGPoint(x: from.x + dx, y: from.y + dy),
                        to: CGPoint(x: to.x + dx, y: to.y + dy),
                        width: width
                    )
                case let .path(cgPath, strokeWidth):
                    var t = CGAffineTransform(translationX: dx, y: dy)
                    return .path(cgPath.copy(using: &t) ?? cgPath, strokeWidth: strokeWidth)
                case let .badgeBackground(rect, cornerRadius):
                    return .badgeBackground(rect: rect.offsetBy(dx: dx, dy: dy), cornerRadius: cornerRadius)
                }
            }
            return Box(
                width: width,
                ascent: ascent + dy,
                descent: descent - dy,
                ops: shiftedOps
            )
        }
    }

    private static func layoutFallback(rawLatex: String, reason: String, fontSize: CGFloat) -> MathRenderedLayout {
        let displayString = rawLatex.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "?" : rawLatex
        let monoSize = max(10, (fontSize * 0.88).rounded())
        let font = NSFont.monospacedSystemFont(ofSize: monoSize, weight: .regular)
        let line = makeLine(displayString, font: font)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
        let hPad: CGFloat = 5
        let vPad: CGFloat = 2
        let boxRect = CGRect(x: 0, y: -(descent + vPad), width: width + hPad * 2, height: ascent + descent + vPad * 2)
        return MathRenderedLayout(
            size: CGSize(width: ceil(boxRect.width), height: ceil(boxRect.height)),
            ascent: ascent + vPad,
            descent: descent + vPad,
            isFallback: true,
            fallbackReason: reason,
            ops: [
                .badgeBackground(rect: boxRect, cornerRadius: 4),
                .text(line: line, x: hPad, y: 0, isMuted: true)
            ]
        )
    }

    private static func layoutNode(
        _ node: MathNode,
        fontSize: CGFloat,
        displayStyle: Bool,
        isLeadingAtom: Bool
    ) -> Box {
        switch node {
        case let .sequence(items):
            return layoutSequence(items, fontSize: fontSize, displayStyle: displayStyle)

        case let .group(inner):
            return layoutNode(inner, fontSize: fontSize, displayStyle: displayStyle, isLeadingAtom: isLeadingAtom)

        case let .identifier(name):
            return layoutText(name, font: italicMathFont(size: fontSize))

        case let .number(digits):
            return layoutText(digits, font: uprightMathFont(size: fontSize))

        case let .symbol(sym):
            return layoutText(sym, font: uprightMathFont(size: fontSize))

        case let .largeOperator(sym, _):
            let scale: CGFloat = (sym == "lim") ? 1.0 : (displayStyle ? 1.45 : 1.15)
            let box = layoutText(sym, font: uprightMathFont(size: fontSize * scale))
            // Center large symbol vertically around math axis
            let axis = fontSize * 0.27
            let mid = (box.ascent - box.descent) / 2
            let shift = (sym == "lim") ? 0 : (axis - mid)
            return box.shifted(dx: 0, dy: shift)

        case let .binaryOperator(op):
            let pad = isLeadingAtom ? fontSize * 0.04 : fontSize * 0.16
            let core = layoutText(op, font: uprightMathFont(size: fontSize))
            return paddedBox(core, leading: pad, trailing: pad)

        case let .relation(rel):
            let pad = fontSize * 0.22
            let core = layoutText(rel, font: uprightMathFont(size: fontSize))
            return paddedBox(core, leading: pad, trailing: pad)

        case let .punctuation(punct):
            let core = layoutText(punct, font: uprightMathFont(size: fontSize))
            let trailing = (punct == "," || punct == ";") ? fontSize * 0.14 : 0
            return paddedBox(core, leading: 0, trailing: trailing)

        case let .operatorName(fn):
            let core = layoutText(fn, font: uprightMathFont(size: fontSize))
            return paddedBox(core, leading: 0, trailing: fontSize * 0.10)

        case let .text(str):
            let sysFont = NSFont.systemFont(ofSize: fontSize * 0.94)
            return layoutText(str, font: sysFont)

        case let .space(em):
            let w = fontSize * em
            return Box(width: max(0, w), ascent: 0, descent: 0, ops: [])

        case let .fraction(numerator, denominator):
            return layoutFraction(numerator: numerator, denominator: denominator, fontSize: fontSize, displayStyle: displayStyle)

        case let .sqrt(index, radicand):
            return layoutSqrt(index: index, radicand: radicand, fontSize: fontSize, displayStyle: displayStyle)

        case let .script(base, sub, sup):
            return layoutScript(base: base, sub: sub, sup: sup, fontSize: fontSize, displayStyle: displayStyle)

        case let .accent(kind, body):
            return layoutAccent(kind: kind, body: body, fontSize: fontSize, displayStyle: displayStyle)

        case let .delimited(open, close, body):
            return layoutDelimited(open: open, close: close, body: body, fontSize: fontSize, displayStyle: displayStyle)
        }
    }

    private static func layoutSequence(_ items: [MathNode], fontSize: CGFloat, displayStyle: Bool) -> Box {
        guard !items.isEmpty else {
            return Box(width: 0, ascent: 0, descent: 0, ops: [])
        }
        var cursorX: CGFloat = 0
        var maxAscent: CGFloat = 0
        var maxDescent: CGFloat = 0
        var combinedOps: [MathRenderedLayout.Op] = []

        for (idx, item) in items.enumerated() {
            let leading = (idx == 0) || isOperatorLike(items[idx - 1])
            let box = layoutNode(item, fontSize: fontSize, displayStyle: displayStyle, isLeadingAtom: leading)
            let shifted = box.shifted(dx: cursorX, dy: 0)
            combinedOps.append(contentsOf: shifted.ops)
            cursorX += box.width
            maxAscent = max(maxAscent, shifted.ascent)
            maxDescent = max(maxDescent, shifted.descent)
        }
        return Box(width: max(0, cursorX), ascent: maxAscent, descent: maxDescent, ops: combinedOps)
    }

    private static func layoutFraction(
        numerator: MathNode,
        denominator: MathNode,
        fontSize: CGFloat,
        displayStyle: Bool
    ) -> Box {
        let childSize = max(8, fontSize * (displayStyle ? 0.86 : 0.74))
        let numBox = layoutNode(numerator, fontSize: childSize, displayStyle: false, isLeadingAtom: true)
        let denBox = layoutNode(denominator, fontSize: childSize, displayStyle: false, isLeadingAtom: true)

        let axis = fontSize * 0.27
        let ruleThickness = max(0.8, fontSize * 0.055)
        let gap = max(1.8, fontSize * 0.13)
        let hPad = max(2.0, fontSize * 0.12)
        let barWidth = max(numBox.width, denBox.width) + hPad * 2

        let numDy = axis + ruleThickness / 2 + gap + numBox.descent
        let numDx = (barWidth - numBox.width) / 2
        let placedNum = numBox.shifted(dx: numDx, dy: numDy)

        let denDy = axis - ruleThickness / 2 - gap - denBox.ascent
        let denDx = (barWidth - denBox.width) / 2
        let placedDen = denBox.shifted(dx: denDx, dy: denDy)

        let barOp = MathRenderedLayout.Op.line(
            from: CGPoint(x: 0, y: axis),
            to: CGPoint(x: barWidth, y: axis),
            width: ruleThickness
        )

        var ops: [MathRenderedLayout.Op] = []
        ops.append(contentsOf: placedNum.ops)
        ops.append(barOp)
        ops.append(contentsOf: placedDen.ops)

        return Box(
            width: barWidth + fontSize * 0.08,
            ascent: placedNum.ascent,
            descent: placedDen.descent,
            ops: ops
        ).shifted(dx: fontSize * 0.04, dy: 0)
    }

    private static func layoutSqrt(
        index: MathNode?,
        radicand: MathNode,
        fontSize: CGFloat,
        displayStyle: Bool
    ) -> Box {
        let radBox = layoutNode(radicand, fontSize: fontSize, displayStyle: displayStyle, isLeadingAtom: true)
        let stroke = max(0.9, fontSize * 0.06)
        let topGap = max(2.0, fontSize * 0.14)
        let rightPad = fontSize * 0.12
        let leftTickWidth = fontSize * 0.50
        let totalHeight = max(fontSize * 0.9, radBox.ascent + radBox.descent + topGap)
        let topY = radBox.ascent + topGap
        let bottomY = -(radBox.descent + stroke * 0.5)

        var indexBox: Box?
        var indexShiftX: CGFloat = 0
        if let index {
            let idxSize = max(7.5, fontSize * 0.54)
            let b = layoutNode(index, fontSize: idxSize, displayStyle: false, isLeadingAtom: true)
            indexBox = b
            indexShiftX = max(0, b.width - leftTickWidth * 0.45)
        }

        let radStartX = indexShiftX + leftTickWidth + fontSize * 0.08
        let overlineEndX = radStartX + radBox.width + rightPad

        let path = CGMutablePath()
        let hookX = indexShiftX + leftTickWidth * 0.05
        let hookY = bottomY + totalHeight * 0.36
        let valleyX = indexShiftX + leftTickWidth * 0.45
        let topLeftX = radStartX - fontSize * 0.06
        path.move(to: CGPoint(x: hookX, y: hookY))
        path.addLine(to: CGPoint(x: indexShiftX + leftTickWidth * 0.22, y: hookY + totalHeight * 0.06))
        path.addLine(to: CGPoint(x: valleyX, y: bottomY))
        path.addLine(to: CGPoint(x: topLeftX, y: topY))
        path.addLine(to: CGPoint(x: overlineEndX, y: topY))

        var ops: [MathRenderedLayout.Op] = [.path(path, strokeWidth: stroke)]
        let placedRad = radBox.shifted(dx: radStartX, dy: 0)
        ops.append(contentsOf: placedRad.ops)

        var maxAscent = topY + stroke
        if let idx = indexBox {
            let idxDy = hookY + totalHeight * 0.12 + idx.descent
            let placedIdx = idx.shifted(dx: 0, dy: idxDy)
            ops.append(contentsOf: placedIdx.ops)
            maxAscent = max(maxAscent, placedIdx.ascent)
        }

        return Box(
            width: overlineEndX + fontSize * 0.05,
            ascent: maxAscent,
            descent: max(radBox.descent, -bottomY + stroke),
            ops: ops
        )
    }

    private static func layoutScript(
        base: MathNode,
        sub: MathNode?,
        sup: MathNode?,
        fontSize: CGFloat,
        displayStyle: Bool
    ) -> Box {
        let baseBox = layoutNode(base, fontSize: fontSize, displayStyle: displayStyle, isLeadingAtom: false)
        let scriptSize = max(8, fontSize * 0.66)
        let subBox = sub.map { layoutNode($0, fontSize: scriptSize, displayStyle: false, isLeadingAtom: true) }
        let supBox = sup.map { layoutNode($0, fontSize: scriptSize, displayStyle: false, isLeadingAtom: true) }

        // Stacked limits for \sum, \prod, \lim in display style
        if case let .largeOperator(_, stacked) = base, stacked, displayStyle {
            let gap = fontSize * 0.14
            let maxWidth = max(baseBox.width, max(subBox?.width ?? 0, supBox?.width ?? 0))
            let baseDx = (maxWidth - baseBox.width) / 2
            let placedBase = baseBox.shifted(dx: baseDx, dy: 0)
            var ops = placedBase.ops
            var ascent = placedBase.ascent
            var descent = placedBase.descent

            if let supBox {
                let supDy = placedBase.ascent + gap + supBox.descent
                let placedSup = supBox.shifted(dx: (maxWidth - supBox.width) / 2, dy: supDy)
                ops.append(contentsOf: placedSup.ops)
                ascent = placedSup.ascent
            }
            if let subBox {
                let subDy = -(placedBase.descent + gap + subBox.ascent)
                let placedSub = subBox.shifted(dx: (maxWidth - subBox.width) / 2, dy: subDy)
                ops.append(contentsOf: placedSub.ops)
                descent = placedSub.descent
            }
            return Box(width: maxWidth + fontSize * 0.10, ascent: ascent, descent: descent, ops: ops)
        }

        var ops = baseBox.ops
        var maxAscent = baseBox.ascent
        var maxDescent = baseBox.descent
        let scriptX = baseBox.width + fontSize * 0.04
        var rightEdge = baseBox.width

        if let supBox {
            let supDy = max(baseBox.ascent * 0.45, fontSize * 0.36)
            let placedSup = supBox.shifted(dx: scriptX, dy: supDy)
            ops.append(contentsOf: placedSup.ops)
            maxAscent = max(maxAscent, placedSup.ascent)
            rightEdge = max(rightEdge, scriptX + supBox.width)
        }

        if let subBox {
            let subDy = -max(baseBox.descent * 0.55 + fontSize * 0.14, fontSize * 0.22)
            let placedSub = subBox.shifted(dx: scriptX, dy: subDy)
            ops.append(contentsOf: placedSub.ops)
            maxDescent = max(maxDescent, placedSub.descent)
            rightEdge = max(rightEdge, scriptX + subBox.width)
        }

        return Box(width: rightEdge + fontSize * 0.04, ascent: maxAscent, descent: maxDescent, ops: ops)
    }

    private static func layoutAccent(
        kind: MathAccentKind,
        body: MathNode,
        fontSize: CGFloat,
        displayStyle: Bool
    ) -> Box {
        let bodyBox = layoutNode(body, fontSize: fontSize, displayStyle: displayStyle, isLeadingAtom: true)
        let gap = max(1.2, fontSize * 0.08)
        let stroke = max(0.85, fontSize * 0.055)
        let accentY = bodyBox.ascent + gap
        var ops = bodyBox.ops
        var ascent = bodyBox.ascent

        switch kind {
        case .bar:
            ops.append(.line(from: CGPoint(x: 0, y: accentY), to: CGPoint(x: bodyBox.width, y: accentY), width: stroke))
            ascent = accentY + stroke

        case .hat:
            let w = max(bodyBox.width * 0.72, fontSize * 0.35)
            let cx = bodyBox.width / 2
            let h = fontSize * 0.16
            let path = CGMutablePath()
            path.move(to: CGPoint(x: cx - w / 2, y: accentY))
            path.addLine(to: CGPoint(x: cx, y: accentY + h))
            path.addLine(to: CGPoint(x: cx + w / 2, y: accentY))
            ops.append(.path(path, strokeWidth: stroke))
            ascent = accentY + h + stroke

        case .vec:
            let w = max(bodyBox.width * 0.85, fontSize * 0.44)
            let startX = (bodyBox.width - w) / 2
            let endX = startX + w
            let y = accentY + fontSize * 0.08
            let head = fontSize * 0.11
            let path = CGMutablePath()
            path.move(to: CGPoint(x: startX, y: y))
            path.addLine(to: CGPoint(x: endX, y: y))
            path.move(to: CGPoint(x: endX - head, y: y + head * 0.65))
            path.addLine(to: CGPoint(x: endX, y: y))
            path.addLine(to: CGPoint(x: endX - head, y: y - head * 0.65))
            ops.append(.path(path, strokeWidth: stroke))
            ascent = y + head

        case .tilde, .dot, .ddot:
            let glyph: String
            switch kind {
            case .tilde: glyph = "˜"
            case .dot: glyph = "˙"
            case .ddot: glyph = "¨"
            default: glyph = ""
            }
            let glyphBox = layoutText(glyph, font: uprightMathFont(size: fontSize * 0.8))
            let placed = glyphBox.shifted(dx: (bodyBox.width - glyphBox.width) / 2, dy: accentY - glyphBox.ascent * 0.4)
            ops.append(contentsOf: placed.ops)
            ascent = max(ascent, placed.ascent)
        }

        return Box(width: bodyBox.width, ascent: ascent, descent: bodyBox.descent, ops: ops)
    }

    private static func layoutDelimited(
        open: String,
        close: String,
        body: MathNode,
        fontSize: CGFloat,
        displayStyle: Bool
    ) -> Box {
        let bodyBox = layoutNode(body, fontSize: fontSize, displayStyle: displayStyle, isLeadingAtom: true)
        let targetHeight = max(fontSize, bodyBox.height)
        let delimSize = max(fontSize, min(targetHeight * 0.92, fontSize * 2.4))

        let openBox = open.isEmpty ? Box(width: 0, ascent: 0, descent: 0, ops: []) : layoutDelimiter(open, size: delimSize, targetBox: bodyBox)
        let closeBox = close.isEmpty ? Box(width: 0, ascent: 0, descent: 0, ops: []) : layoutDelimiter(close, size: delimSize, targetBox: bodyBox)

        let gap = fontSize * 0.06
        var cursorX: CGFloat = 0
        var ops: [MathRenderedLayout.Op] = []
        var maxAscent = bodyBox.ascent
        var maxDescent = bodyBox.descent

        if openBox.width > 0 {
            ops.append(contentsOf: openBox.ops)
            maxAscent = max(maxAscent, openBox.ascent)
            maxDescent = max(maxDescent, openBox.descent)
            cursorX += openBox.width + gap
        }

        let placedBody = bodyBox.shifted(dx: cursorX, dy: 0)
        ops.append(contentsOf: placedBody.ops)
        cursorX += bodyBox.width

        if closeBox.width > 0 {
            cursorX += gap
            let placedClose = closeBox.shifted(dx: cursorX, dy: 0)
            ops.append(contentsOf: placedClose.ops)
            maxAscent = max(maxAscent, placedClose.ascent)
            maxDescent = max(maxDescent, placedClose.descent)
            cursorX += closeBox.width
        }

        return Box(width: cursorX, ascent: maxAscent, descent: maxDescent, ops: ops)
    }

    private static func layoutDelimiter(_ delim: String, size: CGFloat, targetBox: Box) -> Box {
        let box = layoutText(delim, font: uprightMathFont(size: size))
        let targetMid = (targetBox.ascent - targetBox.descent) / 2
        let delimMid = (box.ascent - box.descent) / 2
        return box.shifted(dx: 0, dy: targetMid - delimMid)
    }

    private static func layoutText(_ string: String, font: NSFont) -> Box {
        let line = makeLine(string, font: font)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
        return Box(
            width: max(0, width),
            ascent: max(0, ascent),
            descent: max(0, descent),
            ops: [.text(line: line, x: 0, y: 0, isMuted: false)]
        )
    }

    private static func makeLine(_ string: String, font: NSFont) -> CTLine {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true
        ]
        let attrString = NSAttributedString(string: string, attributes: attributes)
        return CTLineCreateWithAttributedString(attrString)
    }

    private static func paddedBox(_ box: Box, leading: CGFloat, trailing: CGFloat) -> Box {
        let shifted = box.shifted(dx: leading, dy: 0)
        return Box(
            width: leading + box.width + trailing,
            ascent: shifted.ascent,
            descent: shifted.descent,
            ops: shifted.ops
        )
    }

    private static func isOperatorLike(_ node: MathNode) -> Bool {
        switch node {
        case .binaryOperator, .relation:
            return true
        default:
            return false
        }
    }

    private static func uprightMathFont(size: CGFloat) -> NSFont {
        NSFont(name: "TimesNewRomanPSMT", size: size) ?? NSFont.systemFont(ofSize: size)
    }

    private static func italicMathFont(size: CGFloat) -> NSFont {
        if let timesItalic = NSFont(name: "TimesNewRomanPS-ItalicMT", size: size) {
            return timesItalic
        }
        return NSFontManager.shared.convert(NSFont.systemFont(ofSize: size), toHaveTrait: .italicFontMask)
    }
}
