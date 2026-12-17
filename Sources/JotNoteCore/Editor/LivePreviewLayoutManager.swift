import AppKit

/// Custom `NSLayoutManager` that draws bullets, task checkboxes, horizontal rules, and blockquote bars
/// without mutating `NSTextStorage.string`.
@MainActor
public final class LivePreviewLayoutManager: NSLayoutManager, NSLayoutManagerDelegate {
    public var theme: AppTheme = .system
    private let opaqueEdges = NSMapTable<NSImage, NSNumber>.weakToStrongObjects()

    public override init() {
        super.init()
        delegate = self
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        delegate = self
    }

    public nonisolated func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
        properties props: UnsafePointer<NSLayoutManager.GlyphProperty>,
        characterIndexes charIndexes: UnsafePointer<Int>,
        font aFont: NSFont,
        forGlyphRange glyphRange: NSRange
    ) -> Int {
        MainActor.assumeIsolated {
            guard let storage = layoutManager.textStorage, storage.length > 0, glyphRange.length > 0 else {
                return 0
            }

            let count = glyphRange.length
            var hasCustomControl = false
            for i in 0..<count {
                let charIdx = charIndexes[i]
                guard charIdx < storage.length else { continue }
                if storage.attribute(.jotMathExpression, at: charIdx, effectiveRange: nil) != nil {
                    hasCustomControl = true
                    break
                }
                if let imageMeta = storage.attribute(.jotImage, at: charIdx, effectiveRange: nil) as? JotImageMetadata,
                   imageMeta.image != nil {
                    hasCustomControl = true
                    break
                }
            }
            guard hasCustomControl else { return 0 }

            var newGlyphs = Array(UnsafeBufferPointer(start: glyphs, count: count))
            var newProps = Array(UnsafeBufferPointer(start: props, count: count))
            let nsText = storage.string as NSString

            for i in 0..<count {
                let charIdx = charIndexes[i]
                guard charIdx < storage.length else { continue }

                if let math = storage.attribute(.jotMathExpression, at: charIdx, effectiveRange: nil) as? JotMathExpressionAttribute {
                    if charIdx == math.span.fullRange.location {
                        newGlyphs[i] = 0
                        newProps[i] = .controlCharacter
                    } else {
                        let codeUnit = nsText.character(at: charIdx)
                        if codeUnit == 0x0A || codeUnit == 0x0D {
                            newGlyphs[i] = 0
                            newProps[i] = .controlCharacter
                        } else {
                            newProps[i] = .null
                        }
                    }
                } else if let imageMeta = storage.attribute(.jotImage, at: charIdx, effectiveRange: nil) as? JotImageMetadata,
                          imageMeta.image != nil {
                    if charIdx == imageMeta.fullRange.location {
                        newGlyphs[i] = 0
                        newProps[i] = .controlCharacter
                    } else {
                        newProps[i] = .null
                    }
                }
            }

            newGlyphs.withUnsafeBufferPointer { glyphBuf in
                newProps.withUnsafeBufferPointer { propBuf in
                    layoutManager.setGlyphs(
                        glyphBuf.baseAddress!,
                        properties: propBuf.baseAddress!,
                        characterIndexes: charIndexes,
                        font: aFont,
                        forGlyphRange: glyphRange
                    )
                }
            }
            return count
        }
    }

    public nonisolated func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldUse action: NSLayoutManager.ControlCharacterAction,
        forControlCharacterAt charIndex: Int
    ) -> NSLayoutManager.ControlCharacterAction {
        MainActor.assumeIsolated {
            guard let storage = layoutManager.textStorage,
                  charIndex >= 0,
                  charIndex < storage.length else {
                return action
            }
            if storage.attribute(.jotMathExpression, at: charIndex, effectiveRange: nil) != nil {
                return .whitespace
            }
            if storage.attribute(.jotFixedTabWidth, at: charIndex, effectiveRange: nil) != nil {
                return .whitespace
            }
            if let imageMeta = storage.attribute(.jotImage, at: charIndex, effectiveRange: nil) as? JotImageMetadata,
               imageMeta.image != nil {
                return .whitespace
            }
            return action
        }
    }

    public nonisolated func layoutManager(
        _ layoutManager: NSLayoutManager,
        boundingBoxForControlGlyphAt glyphIndex: Int,
        for textContainer: NSTextContainer,
        proposedLineFragment proposedRect: NSRect,
        glyphPosition: NSPoint,
        characterIndex charIndex: Int
    ) -> NSRect {
        MainActor.assumeIsolated {
            guard let storage = layoutManager.textStorage,
                  charIndex >= 0,
                  charIndex < storage.length else {
                return .zero
            }
            if let math = storage.attribute(.jotMathExpression, at: charIndex, effectiveRange: nil) as? JotMathExpressionAttribute {
                if charIndex == math.span.fullRange.location {
                    let vPad: CGFloat = math.isCenteredBlock ? 4 : 1
                    return NSRect(
                        x: 0,
                        y: -(math.layout.descent + vPad),
                        width: math.layout.size.width,
                        height: math.layout.size.height + vPad * 2
                    )
                }
                return .zero
            }
            if let width = storage.attribute(.jotFixedTabWidth, at: charIndex, effectiveRange: nil) as? CGFloat {
                return NSRect(x: 0, y: 0, width: width, height: proposedRect.height)
            }
            if let imageMeta = storage.attribute(.jotImage, at: charIndex, effectiveRange: nil) as? JotImageMetadata,
               imageMeta.image != nil,
               charIndex == imageMeta.fullRange.location {
                return NSRect(
                    x: 0,
                    y: -4,
                    width: imageMeta.displaySize.width,
                    height: imageMeta.displaySize.height + 8
                )
            }
            return .zero
        }
    }

    public override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        // Code-block boxes go underneath selection highlights, which `super` paints.
        if let storage = textStorage, storage.length > 0 {
            let charRange = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
            if charRange.length > 0 {
                drawCodeBlockBoxes(in: storage, charRange: charRange, origin: origin)
                drawInlineCodeBackgrounds(in: storage, charRange: charRange, origin: origin)
            }
        }
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
        guard let storage = textStorage, storage.length > 0 else { return }

        let charRange = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        guard charRange.length > 0 else { return }

        drawBlockquoteBars(in: storage, charRange: charRange, origin: origin)
        drawIndentGuides(in: storage, charRange: charRange, origin: origin)
        drawHorizontalRules(in: storage, charRange: charRange, origin: origin)
    }

    public override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin)
        guard let storage = textStorage, storage.length > 0 else { return }

        let charRange = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        guard charRange.length > 0 else { return }

        drawBullets(in: storage, charRange: charRange, origin: origin)
        drawCheckboxes(in: storage, charRange: charRange, origin: origin)
        drawImages(in: storage, charRange: charRange, origin: origin)
        drawMathExpressions(in: storage, charRange: charRange, origin: origin)
    }

    /// Returns the drawn box for a code block in text-container coordinates (full container width, one box per block).
    public func codeBlockContainerRect(for metadata: JotCodeBlockMetadata) -> NSRect? {
        guard let storage = textStorage else { return nil }
        let clamped = NSIntersectionRange(metadata.fullRange, NSRange(location: 0, length: storage.length))
        guard clamped.length > 0 else { return nil }
        let glyphs = glyphRange(forCharacterRange: clamped, actualCharacterRange: nil)
        guard glyphs.length > 0 else { return nil }

        var union = NSRect.null
        var containerWidth: CGFloat = 0
        var padding: CGFloat = 0
        enumerateLineFragments(forGlyphRange: glyphs) { lineRect, _, container, _, _ in
            union = union.union(lineRect)
            containerWidth = container.size.width
            padding = container.lineFragmentPadding
        }
        guard !union.isNull else { return nil }
        return NSRect(
            x: padding,
            y: union.minY,
            width: max(20, containerWidth - padding * 2),
            height: union.height
        )
    }

    private func drawCodeBlockBoxes(in storage: NSTextStorage, charRange: NSRange, origin: NSPoint) {
        var drawn = Set<Int>()
        let palette = theme.palette
        storage.enumerateAttribute(.jotCodeBlock, in: charRange, options: []) { value, _, _ in
            guard let metadata = value as? JotCodeBlockMetadata,
                  drawn.insert(metadata.fullRange.location).inserted,
                  let box = codeBlockContainerRect(for: metadata) else {
                return
            }
            let drawRect = box.offsetBy(dx: origin.x, dy: origin.y)
            let path = NSBezierPath(roundedRect: drawRect, xRadius: 6, yRadius: 6)
            palette.codeBlockBackground.setFill()
            path.fill()
            palette.separator.withAlphaComponent(0.6).setStroke()
            path.lineWidth = 0.5
            path.stroke()

            guard !metadata.isActive,
                  let language = metadata.language,
                  metadata.openFenceRange.location < storage.length else {
                return
            }
            let baseSize = (storage.attribute(.font, at: min(NSMaxRange(metadata.openFenceRange), storage.length - 1), effectiveRange: nil) as? NSFont)?.pointSize
                ?? PreferencesDefaults.editorFontSize
            let fenceGlyph = glyphIndexForCharacter(at: metadata.openFenceRange.location)
            guard fenceGlyph < numberOfGlyphs else { return }
            let fenceLine = lineFragmentRect(forGlyphAt: fenceGlyph, effectiveRange: nil)
            let attributes: [NSAttributedString.Key: Any] = [
                .font: LivePreviewStyler.codeBlockLabelFont(baseFontSize: baseSize),
                .foregroundColor: palette.codeFence
            ]
            let label = language as NSString
            let size = label.size(withAttributes: attributes)
            let point = NSPoint(
                x: drawRect.maxX - LivePreviewStyler.codeBlockHorizontalPadding - size.width,
                y: origin.y + fenceLine.minY + (fenceLine.height - size.height) / 2 + 1
            )
            label.draw(at: point, withAttributes: attributes)
        }
    }

    private func drawInlineCodeBackgrounds(in storage: NSTextStorage, charRange: NSRange, origin: NSPoint) {
        let pad = LivePreviewStyler.inlineCodeHorizontalPadding
        theme.palette.inlineCodeBackground.setFill()
        storage.enumerateAttribute(.jotInlineCode, in: charRange, options: []) { value, subrange, _ in
            guard (value as? Bool) == true,
                  let container = self.textContainer(forGlyphAt: self.glyphIndexForCharacter(at: subrange.location), effectiveRange: nil) else {
                return
            }
            let glyphs = self.glyphRange(forCharacterRange: subrange, actualCharacterRange: nil)
            // One rect per wrapped line; the trailing kern on the last glyph already supplies right padding.
            self.enumerateEnclosingRects(
                forGlyphRange: glyphs,
                withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
                in: container
            ) { rect, _ in
                let font = storage.attribute(.font, at: subrange.location, effectiveRange: nil) as? NSFont
                let textHeight = font.map { $0.ascender - $0.descender } ?? rect.height
                let height = min(rect.height, textHeight + 3)
                let box = NSRect(
                    x: rect.minX - pad,
                    y: rect.midY - height / 2,
                    width: rect.width + pad,
                    height: height
                ).offsetBy(dx: origin.x, dy: origin.y)
                NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4).fill()
            }
        }
    }

    private func drawIndentGuides(in storage: NSTextStorage, charRange: NSRange, origin: NSPoint) {
        theme.palette.separator.setFill()
        storage.enumerateAttribute(.jotIndentGuides, in: charRange, options: []) { value, subrange, _ in
            guard let guides = value as? JotIndentGuides else { return }
            let glyphs = self.glyphRange(forCharacterRange: subrange, actualCharacterRange: nil)
            guard glyphs.length > 0 else { return }

            self.enumerateLineFragments(forGlyphRange: glyphs) { lineRect, _, container, _, _ in
                let padding = container.lineFragmentPadding
                for offset in guides.renderedOffsets {
                    let x = lineRect.minX + padding + offset
                    NSRect(x: (origin.x + x).rounded() - 0.5, y: origin.y + lineRect.minY, width: 1, height: lineRect.height).fill()
                }
            }
        }
    }

    private func drawBlockquoteBars(in storage: NSTextStorage, charRange: NSRange, origin: NSPoint) {
        storage.enumerateAttribute(.jotBlockquoteDepth, in: charRange, options: []) { value, subrange, _ in
            guard let depth = value as? Int, depth > 0 else { return }
            let glyphRange = self.glyphRange(forCharacterRange: subrange, actualCharacterRange: nil)
            self.enumerateLineFragments(forGlyphRange: glyphRange) { lineRect, _, container, _, _ in
                let padding = container.lineFragmentPadding
                self.theme.palette.blockquoteBar.setFill()
                for level in 0..<depth {
                    let x = origin.x + padding + 4 + CGFloat(level) * 14
                    let barRect = NSRect(x: x, y: origin.y + lineRect.minY + 2, width: 2.5, height: max(4, lineRect.height - 4))
                    NSBezierPath(roundedRect: barRect, xRadius: 1.25, yRadius: 1.25).fill()
                }
            }
        }
    }

    private func drawHorizontalRules(in storage: NSTextStorage, charRange: NSRange, origin: NSPoint) {
        storage.enumerateAttribute(.jotHorizontalRule, in: charRange, options: []) { value, subrange, _ in
            guard (value as? Bool) == true else { return }
            let glyphRange = self.glyphRange(forCharacterRange: subrange, actualCharacterRange: nil)
            guard glyphRange.length > 0 else { return }
            let container = self.textContainer(forGlyphAt: glyphRange.location, effectiveRange: nil)
            let lineRect = self.lineFragmentRect(forGlyphAt: glyphRange.location, effectiveRange: nil)
            let padding = container?.lineFragmentPadding ?? 0
            let width = max(20, (container?.size.width ?? 200) - padding * 2)
            let y = (origin.y + lineRect.midY).rounded()

            theme.palette.separator.setFill()
            NSRect(x: origin.x + padding, y: y, width: width, height: 1).fill()
        }
    }

    private func drawBullets(in storage: NSTextStorage, charRange: NSRange, origin: NSPoint) {
        storage.enumerateAttribute(.jotBullet, in: charRange, options: []) { value, subrange, _ in
            guard (value as? Bool) == true else { return }
            let glyphRange = self.glyphRange(forCharacterRange: subrange, actualCharacterRange: nil)
            guard glyphRange.length > 0 else { return }
            let container = self.textContainer(forGlyphAt: glyphRange.location, effectiveRange: nil)
            let lineRect = self.lineFragmentRect(forGlyphAt: glyphRange.location, effectiveRange: nil)
            let padding = container?.lineFragmentPadding ?? 0
            let para = storage.attribute(.paragraphStyle, at: subrange.location, effectiveRange: nil) as? NSParagraphStyle
            let indent = para?.firstLineHeadIndent ?? 4

            let diameter: CGFloat = 5
            let x = origin.x + padding + indent + 5
            let y = origin.y + lineRect.midY - diameter / 2
            theme.palette.secondaryText.setFill()
            NSBezierPath(ovalIn: NSRect(x: x, y: y, width: diameter, height: diameter)).fill()
        }
    }

    private func drawCheckboxes(in storage: NSTextStorage, charRange: NSRange, origin: NSPoint) {
        storage.enumerateAttribute(.jotCheckbox, in: charRange, options: []) { value, subrange, _ in
            guard let metadata = value as? JotCheckboxMetadata else { return }
            let glyphRange = self.glyphRange(forCharacterRange: subrange, actualCharacterRange: nil)
            guard glyphRange.length > 0 else { return }
            let container = self.textContainer(forGlyphAt: glyphRange.location, effectiveRange: nil)
            let lineRect = self.lineFragmentRect(forGlyphAt: glyphRange.location, effectiveRange: nil)
            let padding = container?.lineFragmentPadding ?? 0
            let para = storage.attribute(.paragraphStyle, at: subrange.location, effectiveRange: nil) as? NSParagraphStyle
            let indent = para?.firstLineHeadIndent ?? 4

            let boxSize: CGFloat = 13
            let x = (origin.x + padding + indent + 1).rounded()
            let y = (origin.y + lineRect.midY - boxSize / 2).rounded()
            let rect = NSRect(x: x, y: y, width: boxSize, height: boxSize)
            let boxPath = NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3)

            if metadata.isChecked {
                theme.palette.accent.setFill()
                boxPath.fill()

                let check = NSBezierPath()
                check.lineWidth = 1.6
                check.lineCapStyle = .round
                check.lineJoinStyle = .round
                check.move(to: NSPoint(x: rect.minX + 3.0, y: rect.midY + 0.2))
                check.line(to: NSPoint(x: rect.minX + 5.4, y: rect.maxY - 3.2))
                check.line(to: NSPoint(x: rect.maxX - 2.8, y: rect.minY + 3.4))
                NSColor.white.setStroke()
                check.stroke()
            } else {
                theme.palette.secondaryText.setStroke()
                boxPath.lineWidth = 1.25
                boxPath.stroke()
            }
        }
    }

    /// Returns the rendered image rect in text-container coordinates for shared drawing and hit-testing.
    public func imageContainerRect(for metadata: JotImageMetadata) -> NSRect? {
        guard metadata.image != nil,
              let storage = textStorage,
              NSMaxRange(metadata.fullRange) <= storage.length else {
            return nil
        }
        let glyphIndex = glyphIndexForCharacter(at: metadata.fullRange.location)
        guard glyphIndex < numberOfGlyphs else { return nil }
        let lineRect = lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: nil)
        let glyphLocation = location(forGlyphAt: glyphIndex)
        return NSRect(
            x: (lineRect.minX + glyphLocation.x).rounded(),
            y: (lineRect.minY + glyphLocation.y - metadata.displaySize.height).rounded(),
            width: metadata.displaySize.width,
            height: metadata.displaySize.height
        )
    }

    private func drawImages(in storage: NSTextStorage, charRange: NSRange, origin: NSPoint) {
        storage.enumerateAttribute(.jotImage, in: charRange, options: []) { value, subrange, _ in
            guard let metadata = value as? JotImageMetadata,
                  let image = metadata.image,
                  subrange.location == metadata.fullRange.location,
                  let containerRect = imageContainerRect(for: metadata) else {
                return
            }
            let drawRect = containerRect.offsetBy(dx: origin.x, dy: origin.y)
            // Cut-out artwork such as logos has no visible edge to round or outline.
            let hasFrame = hasOpaqueEdges(image)
            let radius = min(6, min(drawRect.width, drawRect.height) / 4)
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            if hasFrame {
                NSBezierPath(roundedRect: drawRect, xRadius: radius, yRadius: radius).addClip()
            }
            image.draw(
                in: drawRect,
                from: .zero,
                operation: .sourceOver,
                fraction: 1.0,
                respectFlipped: true,
                hints: nil
            )
            if hasFrame {
                let isDark = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                NSColor(white: isDark ? 1 : 0, alpha: 0.1).setStroke()
                let outline = NSBezierPath(
                    roundedRect: drawRect.insetBy(dx: 0.5, dy: 0.5),
                    xRadius: radius - 0.5,
                    yRadius: radius - 0.5
                )
                outline.lineWidth = 1
                outline.stroke()
            }
        }
    }

    /// Whether the image is opaque all along its border, judged from a small thumbnail and remembered per image.
    private func hasOpaqueEdges(_ image: NSImage) -> Bool {
        if let known = opaqueEdges.object(forKey: image) {
            return known.boolValue
        }
        let side = 16
        guard let thumbnail = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: thumbnail) else {
            return false
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        image.draw(in: NSRect(x: 0, y: 0, width: side, height: side), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()

        let isOpaque = (0..<side).allSatisfy { i in
            [(i, 0), (i, side - 1), (0, i), (side - 1, i)].allSatisfy { x, y in
                (thumbnail.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.98
            }
        }
        opaqueEdges.setObject(NSNumber(value: isOpaque), forKey: image)
        return isOpaque
    }

    private func drawMathExpressions(in storage: NSTextStorage, charRange: NSRange, origin: NSPoint) {
        guard let cgContext = NSGraphicsContext.current?.cgContext else { return }
        storage.enumerateAttribute(.jotMathExpression, in: charRange, options: []) { value, subrange, _ in
            guard let math = value as? JotMathExpressionAttribute else { return }
            let headChar = math.span.fullRange.location
            guard NSLocationInRange(headChar, subrange) || subrange.location == headChar else { return }
            let glyphIndex = self.glyphIndexForCharacter(at: headChar)
            guard glyphIndex < self.numberOfGlyphs else { return }

            let lineRect = self.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: nil)
            let glyphLocation = self.location(forGlyphAt: glyphIndex)
            let drawX = origin.x + lineRect.minX + glyphLocation.x
            let drawY = origin.y + lineRect.minY + glyphLocation.y - math.layout.ascent
            let drawRect = NSRect(
                x: drawX,
                y: drawY,
                width: math.layout.size.width,
                height: math.layout.size.height
            )
            MathExpressionRenderer.draw(
                math.layout,
                in: drawRect,
                textColor: theme.palette.text,
                context: cgContext,
                isFlipped: true
            )
        }
    }
}
