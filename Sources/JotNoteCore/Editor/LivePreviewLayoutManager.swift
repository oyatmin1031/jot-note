import AppKit

/// Custom `NSLayoutManager` that draws bullets, task checkboxes, horizontal rules, and blockquote bars
/// without mutating `NSTextStorage.string`.
@MainActor
public final class LivePreviewLayoutManager: NSLayoutManager {
    public override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
        guard let storage = textStorage, storage.length > 0 else { return }

        let charRange = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        guard charRange.length > 0 else { return }

        drawBlockquoteBars(in: storage, charRange: charRange, origin: origin)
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
    }

    private func drawBlockquoteBars(in storage: NSTextStorage, charRange: NSRange, origin: NSPoint) {
        storage.enumerateAttribute(.jotBlockquoteDepth, in: charRange, options: []) { value, subrange, _ in
            guard let depth = value as? Int, depth > 0 else { return }
            let glyphRange = self.glyphRange(forCharacterRange: subrange, actualCharacterRange: nil)
            self.enumerateLineFragments(forGlyphRange: glyphRange) { lineRect, _, container, _, _ in
                let padding = container.lineFragmentPadding
                NSColor.tertiaryLabelColor.setFill()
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

            NSColor.separatorColor.setFill()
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
            NSColor.secondaryLabelColor.setFill()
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
                NSColor.controlAccentColor.setFill()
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
                NSColor.secondaryLabelColor.setStroke()
                boxPath.lineWidth = 1.25
                boxPath.stroke()
            }
        }
    }

    private func drawImages(in storage: NSTextStorage, charRange: NSRange, origin: NSPoint) {
        storage.enumerateAttribute(.jotImage, in: charRange, options: []) { value, subrange, _ in
            guard let metadata = value as? JotImageMetadata,
                  let image = metadata.image else {
                return
            }
            let glyphRange = self.glyphRange(forCharacterRange: subrange, actualCharacterRange: nil)
            guard glyphRange.length > 0 else { return }

            let container = self.textContainer(forGlyphAt: glyphRange.location, effectiveRange: nil)
            let lineRect = self.lineFragmentRect(forGlyphAt: glyphRange.location, effectiveRange: nil)
            let padding = container?.lineFragmentPadding ?? 0
            let para = storage.attribute(.paragraphStyle, at: subrange.location, effectiveRange: nil) as? NSParagraphStyle
            let indent = para?.firstLineHeadIndent ?? 0

            let drawRect = NSRect(
                x: (origin.x + padding + indent).rounded(),
                y: (origin.y + lineRect.minY + 4).rounded(),
                width: metadata.displaySize.width,
                height: metadata.displaySize.height
            )
            image.draw(
                in: drawRect,
                from: .zero,
                operation: .sourceOver,
                fraction: 1.0,
                respectFlipped: true,
                hints: nil
            )
        }
    }
}
