import AppKit

/// Native AppKit overlay rendering an inactive GFM pipe table with borders and column alignment
/// while keeping `NSTextStorage.string` 100% pure Markdown.
@MainActor
public final class TableOverlayView: NSView {
    public struct LayoutMetrics: Sendable {
        public let columnWidths: [CGFloat]
        public let rowHeights: [CGFloat]
        public let totalSize: CGSize

        public func cellRect(row: Int, column: Int) -> NSRect {
            guard row >= 0, row < rowHeights.count,
                  column >= 0, column < columnWidths.count else {
                return .zero
            }
            let x = columnWidths.prefix(column).reduce(0, +)
            let y = rowHeights.prefix(row).reduce(0, +)
            return NSRect(x: x, y: y, width: columnWidths[column], height: rowHeights[row])
        }
    }

    public let table: GFMTable
    public let baseFontSize: CGFloat
    public let theme: AppTheme
    public let metrics: LayoutMetrics
    public var onCellClicked: ((_ row: Int, _ column: Int, _ characterOffset: Int) -> Void)?

    private static let horizontalPadding: CGFloat = 10
    private static let verticalPadding: CGFloat = 6
    private static let cornerRadius: CGFloat = 6

    public init(
        table: GFMTable,
        availableWidth: CGFloat,
        baseFontSize: CGFloat,
        theme: AppTheme = .system,
        onCellClicked: ((_ row: Int, _ column: Int, _ characterOffset: Int) -> Void)? = nil
    ) {
        self.table = table
        self.baseFontSize = baseFontSize
        self.theme = theme
        self.metrics = Self.layoutMetrics(for: table, availableWidth: availableWidth, baseFontSize: baseFontSize)
        self.onCellClicked = onCellClicked
        super.init(frame: NSRect(origin: .zero, size: metrics.totalSize))
        self.wantsLayer = true
    }

    public required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    public override var isFlipped: Bool {
        true
    }

    public static func layoutMetrics(
        for table: GFMTable,
        availableWidth: CGFloat,
        baseFontSize: CGFloat
    ) -> LayoutMetrics {
        let colCount = max(1, table.columns.count)
        let effectiveWidth = max(CGFloat(colCount) * 48, availableWidth)
        let headerFont = NSFont.systemFont(ofSize: baseFontSize, weight: .semibold)
        let bodyFont = NSFont.systemFont(ofSize: baseFontSize, weight: .regular)

        var naturalWidths = Array(repeating: CGFloat(48), count: colCount)
        for col in 0..<colCount {
            if col < table.headerCells.count {
                let attr = styledCellText(table.headerCells[col].trimmedText, font: headerFont, alignment: table.columns[col])
                let width = ceil(attr.size().width) + horizontalPadding * 2
                naturalWidths[col] = max(naturalWidths[col], width)
            }
            for row in table.rows where col < row.count {
                let attr = styledCellText(row[col].trimmedText, font: bodyFont, alignment: table.columns[col])
                let width = ceil(attr.size().width) + horizontalPadding * 2
                naturalWidths[col] = max(naturalWidths[col], width)
            }
        }

        let naturalSum = naturalWidths.reduce(0, +)
        let columnWidths: [CGFloat]
        if naturalSum > effectiveWidth {
            let scale = effectiveWidth / naturalSum
            var scaled = naturalWidths.map { max(32, floor($0 * scale)) }
            let diff = effectiveWidth - scaled.reduce(0, +)
            if !scaled.isEmpty {
                scaled[scaled.count - 1] += diff
            }
            columnWidths = scaled
        } else if naturalSum < effectiveWidth {
            let extra = (effectiveWidth - naturalSum) / CGFloat(colCount)
            columnWidths = naturalWidths.map { floor($0 + extra) }
        } else {
            columnWidths = naturalWidths
        }

        let totalWidth = columnWidths.reduce(0, +)
        let minRowHeight = ceil(baseFontSize * 1.35) + verticalPadding * 2
        var rowHeights: [CGFloat] = []

        // Header row height
        var headerHeight = minRowHeight
        for col in 0..<colCount where col < table.headerCells.count {
            let textWidth = max(16, columnWidths[col] - horizontalPadding * 2)
            let attr = styledCellText(table.headerCells[col].trimmedText, font: headerFont, alignment: table.columns[col])
            let rect = attr.boundingRect(
                with: NSSize(width: textWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading]
            )
            headerHeight = max(headerHeight, ceil(rect.height) + verticalPadding * 2)
        }
        rowHeights.append(headerHeight)

        // Body row heights
        for row in table.rows {
            var rowHeight = minRowHeight
            for col in 0..<colCount where col < row.count {
                let textWidth = max(16, columnWidths[col] - horizontalPadding * 2)
                let attr = styledCellText(row[col].trimmedText, font: bodyFont, alignment: table.columns[col])
                let rect = attr.boundingRect(
                    with: NSSize(width: textWidth, height: .greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading]
                )
                rowHeight = max(rowHeight, ceil(rect.height) + verticalPadding * 2)
            }
            rowHeights.append(rowHeight)
        }

        let totalHeight = rowHeights.reduce(0, +)
        return LayoutMetrics(
            columnWidths: columnWidths,
            rowHeights: rowHeights,
            totalSize: CGSize(width: totalWidth, height: totalHeight)
        )
    }

    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let boundsRect = bounds
        guard boundsRect.width > 1, boundsRect.height > 1 else { return }

        let clipPath = NSBezierPath(roundedRect: boundsRect.insetBy(dx: 0.5, dy: 0.5), xRadius: Self.cornerRadius, yRadius: Self.cornerRadius)
        NSGraphicsContext.saveGraphicsState()
        clipPath.addClip()

        let palette = theme.palette

        // Base table background
        palette.tableBackground.setFill()
        boundsRect.fill()

        // Header background
        if let headerHeight = metrics.rowHeights.first {
            palette.tableHeaderBackground.setFill()
            NSRect(x: 0, y: 0, width: boundsRect.width, height: headerHeight).fill()
        }

        // Subtle alternating row tint
        var currentY: CGFloat = metrics.rowHeights.first ?? 0
        for rowIndex in 1..<metrics.rowHeights.count {
            let h = metrics.rowHeights[rowIndex]
            if rowIndex % 2 == 0 {
                palette.tableAlternatingRowBackground.setFill()
                NSRect(x: 0, y: currentY, width: boundsRect.width, height: h).fill()
            }
            currentY += h
        }

        // Inner horizontal borders
        let borderColor = palette.tableBorder
        borderColor.setStroke()
        var yCursor: CGFloat = 0
        for rowIndex in 0..<(metrics.rowHeights.count - 1) {
            yCursor += metrics.rowHeights[rowIndex]
            let line = NSBezierPath()
            line.lineWidth = rowIndex == 0 ? 1.2 : 0.75
            line.move(to: NSPoint(x: 0, y: yCursor + 0.5))
            line.line(to: NSPoint(x: boundsRect.width, y: yCursor + 0.5))
            line.stroke()
        }

        // Inner vertical borders
        var xCursor: CGFloat = 0
        for colIndex in 0..<(metrics.columnWidths.count - 1) {
            xCursor += metrics.columnWidths[colIndex]
            let line = NSBezierPath()
            line.lineWidth = 0.75
            line.move(to: NSPoint(x: xCursor + 0.5, y: 0))
            line.line(to: NSPoint(x: xCursor + 0.5, y: boundsRect.height))
            line.stroke()
        }

        // Draw header cells and body cells
        let headerFont = NSFont.systemFont(ofSize: baseFontSize, weight: .semibold)
        let bodyFont = NSFont.systemFont(ofSize: baseFontSize, weight: .regular)

        for col in 0..<table.columns.count where col < table.headerCells.count {
            let rect = metrics.cellRect(row: 0, column: col)
            drawCellText(table.headerCells[col].trimmedText, in: rect, font: headerFont, alignment: table.columns[col])
        }

        for (bodyIdx, row) in table.rows.enumerated() {
            let visualRow = bodyIdx + 1
            for col in 0..<table.columns.count where col < row.count {
                let rect = metrics.cellRect(row: visualRow, column: col)
                drawCellText(row[col].trimmedText, in: rect, font: bodyFont, alignment: table.columns[col])
            }
        }

        NSGraphicsContext.restoreGraphicsState()

        // Outer rounded border
        borderColor.setStroke()
        clipPath.lineWidth = 1.0
        clipPath.stroke()
    }

    public override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let (row, col) = cellIndex(at: point) {
            clickCell(row: row, column: col)
            return
        }
        super.mouseDown(with: event)
    }

    /// Triggers click-to-edit on the given visual row (`0` = header, `1...` = body rows) and column.
    public func clickCell(row: Int, column: Int) {
        let clampedCol = min(max(0, column), max(0, table.columns.count - 1))
        let targetCell: GFMTable.Cell?
        if row <= 0 {
            targetCell = clampedCol < table.headerCells.count ? table.headerCells[clampedCol] : nil
        } else {
            let bodyIndex = min(row - 1, max(0, table.rows.count - 1))
            if bodyIndex < table.rows.count, clampedCol < table.rows[bodyIndex].count {
                targetCell = table.rows[bodyIndex][clampedCol]
            } else {
                targetCell = nil
            }
        }
        let offset = targetCell?.trimmedRange.location ?? targetCell?.range.location ?? table.fullRange.location
        onCellClicked?(row, clampedCol, offset)
    }

    private func cellIndex(at point: NSPoint) -> (row: Int, column: Int)? {
        guard bounds.contains(point) else { return nil }
        var y: CGFloat = 0
        var matchedRow = 0
        for (idx, h) in metrics.rowHeights.enumerated() {
            if point.y <= y + h || idx == metrics.rowHeights.count - 1 {
                matchedRow = idx
                break
            }
            y += h
        }

        var x: CGFloat = 0
        var matchedCol = 0
        for (idx, w) in metrics.columnWidths.enumerated() {
            if point.x <= x + w || idx == metrics.columnWidths.count - 1 {
                matchedCol = idx
                break
            }
            x += w
        }
        return (matchedRow, matchedCol)
    }

    private func drawCellText(
        _ text: String,
        in cellRect: NSRect,
        font: NSFont,
        alignment: GFMTable.Alignment
    ) {
        guard !text.isEmpty else { return }
        let attr = Self.styledCellText(text, font: font, alignment: alignment, palette: theme.palette)
        let textBounds = cellRect.insetBy(dx: Self.horizontalPadding, dy: Self.verticalPadding)
        let measured = attr.boundingRect(
            with: NSSize(width: textBounds.width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        let centeredY = textBounds.minY + max(0, (textBounds.height - measured.height) / 2)
        let drawRect = NSRect(x: textBounds.minX, y: centeredY, width: textBounds.width, height: ceil(measured.height))
        attr.draw(with: drawRect, options: [.usesLineFragmentOrigin, .usesFontLeading])
    }

    private static func styledCellText(
        _ text: String,
        font: NSFont,
        alignment: GFMTable.Alignment,
        palette: ThemePalette = .system
    ) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        switch alignment {
        case .left:
            paragraph.alignment = .left
        case .center:
            paragraph.alignment = .center
        case .right:
            paragraph.alignment = .right
        }
        paragraph.lineBreakMode = .byWordWrapping

        let parsed = MarkdownNoteParser.parse(text)
        let mutable = NSMutableAttributedString(
            string: text,
            attributes: [
                .font: font,
                .foregroundColor: palette.text,
                .paragraphStyle: paragraph
            ]
        )

        var hiddenRanges: [NSRange] = []
        for span in parsed.inlineSpans {
            hiddenRanges.append(span.openMarkerRange)
            hiddenRanges.append(span.closeMarkerRange)
            guard span.contentRange.length > 0 else { continue }
            switch span.kind {
            case .bold:
                let boldFont = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
                mutable.addAttribute(.font, value: boldFont, range: span.contentRange)
            case .italic:
                let italicFont = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
                mutable.addAttribute(.font, value: italicFont, range: span.contentRange)
            case .strikethrough:
                mutable.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: span.contentRange)
            case .inlineCode:
                let mono = NSFont.monospacedSystemFont(ofSize: max(10, (font.pointSize * 0.93).rounded()), weight: .regular)
                mutable.addAttributes([
                    .font: mono,
                    .foregroundColor: palette.inlineCodeText,
                    .backgroundColor: palette.inlineCodeBackground
                ], range: span.contentRange)
            }
        }

        for link in parsed.links {
            hiddenRanges.append(link.openBracketRange)
            hiddenRanges.append(link.closeAndURLRange)
            if link.textRange.length > 0 {
                mutable.addAttributes([
                    .foregroundColor: palette.link,
                    .underlineStyle: NSUnderlineStyle.single.rawValue
                ], range: link.textRange)
            }
        }

        // Delete non-overlapping hidden syntax markers in reverse order inside the detached display string
        let sortedHidden = hiddenRanges.sorted {
            if $0.location != $1.location { return $0.location > $1.location }
            return $0.length > $1.length
        }
        var lastDeletedStart = Int.max
        for range in sortedHidden {
            let clampedEnd = min(NSMaxRange(range), min(mutable.length, lastDeletedStart))
            if range.location < clampedEnd {
                let deleteRange = NSRange(location: range.location, length: clampedEnd - range.location)
                mutable.deleteCharacters(in: deleteRange)
                lastDeletedStart = range.location
            }
        }

        return mutable
    }
}
