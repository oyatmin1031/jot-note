import AppKit

/// Parsed representation of a GFM pipe table in UTF-16 `NSRange` coordinates matching `NSTextStorage`.
public struct GFMTable: Equatable, Sendable {
    public enum Alignment: Equatable, Sendable {
        case left
        case center
        case right
    }

    public struct Cell: Equatable, Sendable {
        public let rawText: String
        public let trimmedText: String
        public let range: NSRange
        public let trimmedRange: NSRange

        public init(rawText: String, trimmedText: String, range: NSRange, trimmedRange: NSRange) {
            self.rawText = rawText
            self.trimmedText = trimmedText
            self.range = range
            self.trimmedRange = trimmedRange
        }
    }

    public let fullRange: NSRange
    public let lineRanges: [NSRange]
    public let columns: [Alignment]
    public let headerCells: [Cell]
    public let rows: [[Cell]]

    public init(
        fullRange: NSRange,
        lineRanges: [NSRange],
        columns: [Alignment],
        headerCells: [Cell],
        rows: [[Cell]]
    ) {
        self.fullRange = fullRange
        self.lineRanges = lineRanges
        self.columns = columns
        self.headerCells = headerCells
        self.rows = rows
    }
}

/// Parses GFM pipe tables from a `MarkdownParsedDocument` while ignoring fenced code blocks.
public enum GFMTableParser {
    public static func parse(in document: MarkdownParsedDocument) -> [GFMTable] {
        let lines = document.lines
        guard lines.count >= 2 else { return [] }

        let nsText = document.text as NSString
        let utf16 = Array(document.text.utf16)
        let fencedLineStarts = Set(document.fencedCodeBlocks.flatMap { block -> [Int] in
            var starts = [block.openFenceRange.location]
            if let close = block.closeFenceRange {
                starts.append(close.location)
            }
            starts.append(contentsOf: block.contentLineRanges.map(\.location))
            return starts
        })
        let nonTableLineStarts = Set(
            document.headings.map(\.lineRange.location)
                + document.blockquotes.map(\.lineRange.location)
                + document.horizontalRules.map(\.lineRange.location)
        )

        var tables: [GFMTable] = []
        var lineIndex = 0

        while lineIndex + 1 < lines.count {
            let headerLine = lines[lineIndex]
            let separatorLine = lines[lineIndex + 1]

            guard !fencedLineStarts.contains(headerLine.location),
                  !fencedLineStarts.contains(separatorLine.location),
                  !nonTableLineStarts.contains(headerLine.location),
                  !nonTableLineStarts.contains(separatorLine.location),
                  let headerCells = parseRowCells(in: utf16, nsText: nsText, lineRange: headerLine),
                  !headerCells.isEmpty,
                  let alignments = parseDelimiterRow(in: utf16, nsText: nsText, lineRange: separatorLine, expectedCount: headerCells.count) else {
                lineIndex += 1
                continue
            }

            var tableLines = [headerLine, separatorLine]
            var rows: [[GFMTable.Cell]] = []
            var bodyIndex = lineIndex + 2

            while bodyIndex < lines.count {
                let bodyLine = lines[bodyIndex]
                if fencedLineStarts.contains(bodyLine.location) || nonTableLineStarts.contains(bodyLine.location) {
                    break
                }
                guard !isBlankLine(in: utf16, lineRange: bodyLine),
                      let parsedCells = parseRowCells(in: utf16, nsText: nsText, lineRange: bodyLine) else {
                    break
                }
                rows.append(normalizeCells(parsedCells, toCount: alignments.count, lineEnd: NSMaxRange(bodyLine)))
                tableLines.append(bodyLine)
                bodyIndex += 1
            }

            let fullStart = headerLine.location
            let fullEnd = NSMaxRange(tableLines[tableLines.count - 1])
            tables.append(
                GFMTable(
                    fullRange: NSRange(location: fullStart, length: fullEnd - fullStart),
                    lineRanges: tableLines,
                    columns: alignments,
                    headerCells: headerCells,
                    rows: rows
                )
            )
            lineIndex = bodyIndex
        }

        return tables
    }

    private static func parseDelimiterRow(
        in utf16: [UInt16],
        nsText: NSString,
        lineRange: NSRange,
        expectedCount: Int
    ) -> [GFMTable.Alignment]? {
        guard let cells = parseRowCells(in: utf16, nsText: nsText, lineRange: lineRange),
              cells.count == expectedCount else {
            return nil
        }

        var alignments: [GFMTable.Alignment] = []
        alignments.reserveCapacity(cells.count)

        for cell in cells {
            guard let alignment = parseAlignmentToken(cell.trimmedText) else {
                return nil
            }
            alignments.append(alignment)
        }
        return alignments
    }

    private static func parseAlignmentToken(_ token: String) -> GFMTable.Alignment? {
        guard !token.isEmpty else { return nil }
        var chars = Substring(token)
        let hasLeadingColon = chars.first == ":"
        if hasLeadingColon {
            chars = chars.dropFirst()
        }
        let hasTrailingColon = chars.last == ":"
        if hasTrailingColon {
            chars = chars.dropLast()
        }
        guard !chars.isEmpty, chars.allSatisfy({ $0 == "-" }) else {
            return nil
        }

        if hasLeadingColon && hasTrailingColon {
            return .center
        }
        if hasTrailingColon {
            return .right
        }
        return .left
    }

    private static func parseRowCells(
        in utf16: [UInt16],
        nsText: NSString,
        lineRange: NSRange
    ) -> [GFMTable.Cell]? {
        let start = lineRange.location
        let end = NSMaxRange(lineRange)
        guard end > start else { return nil }

        var trimmedStart = start
        while trimmedStart < end, isSpaceOrTab(utf16[trimmedStart]) {
            trimmedStart += 1
        }
        var trimmedEnd = end
        while trimmedEnd > trimmedStart, isSpaceOrTab(utf16[trimmedEnd - 1]) {
            trimmedEnd -= 1
        }
        guard trimmedEnd > trimmedStart else { return nil }

        let pipeLocations = unescapedPipeLocations(in: utf16, start: trimmedStart, end: trimmedEnd)
        guard !pipeLocations.isEmpty else { return nil }

        let hasLeadingPipe = utf16[trimmedStart] == 0x7C
        let hasTrailingPipe = pipeLocations.last == trimmedEnd - 1

        var segments: [NSRange] = []
        if hasLeadingPipe {
            let lastIndex = hasTrailingPipe ? pipeLocations.count - 1 : pipeLocations.count
            for idx in 0..<lastIndex {
                let segStart = pipeLocations[idx] + 1
                let segEnd = (idx + 1 < pipeLocations.count) ? pipeLocations[idx + 1] : trimmedEnd
                segments.append(NSRange(location: segStart, length: max(0, segEnd - segStart)))
            }
        } else {
            var segStart = trimmedStart
            let limit = hasTrailingPipe ? pipeLocations.count - 1 : pipeLocations.count
            for idx in 0..<limit {
                let pipePos = pipeLocations[idx]
                segments.append(NSRange(location: segStart, length: max(0, pipePos - segStart)))
                segStart = pipePos + 1
            }
            if !hasTrailingPipe {
                segments.append(NSRange(location: segStart, length: max(0, trimmedEnd - segStart)))
            }
        }

        guard !segments.isEmpty else { return nil }

        return segments.map { segRange in
            makeCell(in: utf16, nsText: nsText, range: segRange)
        }
    }

    private static func makeCell(in utf16: [UInt16], nsText: NSString, range: NSRange) -> GFMTable.Cell {
        let raw = nsText.substring(with: range)
        var s = range.location
        let e = NSMaxRange(range)
        while s < e, isSpaceOrTab(utf16[s]) {
            s += 1
        }
        var tEnd = e
        while tEnd > s, isSpaceOrTab(utf16[tEnd - 1]) {
            tEnd -= 1
        }
        let trimmedRange = NSRange(location: s, length: tEnd - s)
        let trimmedRaw = nsText.substring(with: trimmedRange)
        let unescaped = trimmedRaw.replacingOccurrences(of: "\\|", with: "|")
        return GFMTable.Cell(
            rawText: raw,
            trimmedText: unescaped,
            range: range,
            trimmedRange: trimmedRange
        )
    }

    private static func normalizeCells(_ cells: [GFMTable.Cell], toCount count: Int, lineEnd: Int) -> [GFMTable.Cell] {
        if cells.count == count {
            return cells
        }
        if cells.count > count {
            return Array(cells.prefix(count))
        }
        var padded = cells
        let emptyRange = NSRange(location: lineEnd, length: 0)
        while padded.count < count {
            padded.append(GFMTable.Cell(rawText: "", trimmedText: "", range: emptyRange, trimmedRange: emptyRange))
        }
        return padded
    }

    private static func unescapedPipeLocations(in utf16: [UInt16], start: Int, end: Int) -> [Int] {
        var locations: [Int] = []
        var i = start
        var inBackticks = false
        var backtickCount = 0

        while i < end {
            let ch = utf16[i]
            if ch == 0x5C { // '\'
                i += 2
                continue
            }
            if ch == 0x60 { // '`'
                var count = 0
                while i < end, utf16[i] == 0x60 {
                    count += 1
                    i += 1
                }
                if !inBackticks {
                    inBackticks = true
                    backtickCount = count
                } else if count == backtickCount {
                    inBackticks = false
                    backtickCount = 0
                }
                continue
            }
            if !inBackticks, ch == 0x7C { // '|'
                locations.append(i)
            }
            i += 1
        }
        return locations
    }

    private static func isBlankLine(in utf16: [UInt16], lineRange: NSRange) -> Bool {
        let start = lineRange.location
        let end = NSMaxRange(lineRange)
        for i in start..<end where !isSpaceOrTab(utf16[i]) {
            return false
        }
        return true
    }

    private static func isSpaceOrTab(_ unit: UInt16) -> Bool {
        unit == 0x20 || unit == 0x09
    }
}

/// Metadata attached to an inactive GFM table range for hit-testing and overlay synchronization.
public struct JotTableMetadata: Hashable, Sendable {
    public let table: GFMTable

    public init(table: GFMTable) {
        self.table = table
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(table.fullRange.location)
        hasher.combine(table.fullRange.length)
        hasher.combine(table.columns.count)
        hasher.combine(table.rows.count)
    }
}

/// Parsed GFM inline footnote reference (`[^id]`) in UTF-16 `NSRange` coordinates.
public struct GFMFootnoteReference: Equatable, Sendable {
    public let id: String
    public let fullRange: NSRange
    public let openMarkerRange: NSRange
    public let idRange: NSRange
    public let closeMarkerRange: NSRange

    public init(
        id: String,
        fullRange: NSRange,
        openMarkerRange: NSRange,
        idRange: NSRange,
        closeMarkerRange: NSRange
    ) {
        self.id = id
        self.fullRange = fullRange
        self.openMarkerRange = openMarkerRange
        self.idRange = idRange
        self.closeMarkerRange = closeMarkerRange
    }
}

/// Parsed GFM footnote definition line (`[^id]: content`) in UTF-16 `NSRange` coordinates.
public struct GFMFootnoteDefinition: Equatable, Sendable {
    public let id: String
    public let lineRange: NSRange
    public let markerRange: NSRange
    public let openBracketRange: NSRange
    public let idRange: NSRange
    public let closeBracketRange: NSRange
    public let colonRange: NSRange
    public let contentRange: NSRange

    public init(
        id: String,
        lineRange: NSRange,
        markerRange: NSRange,
        openBracketRange: NSRange,
        idRange: NSRange,
        closeBracketRange: NSRange,
        colonRange: NSRange,
        contentRange: NSRange
    ) {
        self.id = id
        self.lineRange = lineRange
        self.markerRange = markerRange
        self.openBracketRange = openBracketRange
        self.idRange = idRange
        self.closeBracketRange = closeBracketRange
        self.colonRange = colonRange
        self.contentRange = contentRange
    }
}

/// Metadata attached to an inactive footnote reference (`[^id]`) for superscript rendering and jump navigation.
public struct JotFootnoteReferenceMetadata: Hashable, Sendable {
    public let id: String
    public let fullRange: NSRange
    public let idRange: NSRange

    public init(id: String, fullRange: NSRange, idRange: NSRange) {
        self.id = id
        self.fullRange = fullRange
        self.idRange = idRange
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(fullRange.location)
        hasher.combine(fullRange.length)
    }
}

/// Metadata attached to an inactive footnote definition line (`[^id]: ...`).
public struct JotFootnoteDefinitionMetadata: Hashable, Sendable {
    public let id: String
    public let lineRange: NSRange
    public let contentRange: NSRange

    public init(id: String, lineRange: NSRange, contentRange: NSRange) {
        self.id = id
        self.lineRange = lineRange
        self.contentRange = contentRange
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(lineRange.location)
        hasher.combine(lineRange.length)
    }
}

/// Parses GFM footnote definitions (`[^id]: ...`) and inline references (`[^id]`) while excluding code and links.
public enum GFMFootnoteParser {
    public static func parse(
        in document: MarkdownParsedDocument,
        tables: [GFMTable] = []
    ) -> (references: [GFMFootnoteReference], definitions: [GFMFootnoteDefinition]) {
        let nsText = document.text as NSString
        let utf16 = Array(document.text.utf16)

        var excludedLineStarts = Set<Int>()
        for block in document.fencedCodeBlocks {
            excludedLineStarts.insert(block.openFenceRange.location)
            if let close = block.closeFenceRange {
                excludedLineStarts.insert(close.location)
            }
            for content in block.contentLineRanges {
                excludedLineStarts.insert(content.location)
            }
        }
        for table in tables {
            for line in table.lineRanges {
                excludedLineStarts.insert(line.location)
            }
        }

        var excludedInlineRanges: [NSRange] = document.inlineSpans
            .filter { $0.kind == .inlineCode }
            .map(\.fullRange)
        excludedInlineRanges.append(contentsOf: document.links.map(\.fullRange))

        var definitions: [GFMFootnoteDefinition] = []
        var references: [GFMFootnoteReference] = []

        for lineRange in document.lines {
            guard !excludedLineStarts.contains(lineRange.location), lineRange.length > 0 else {
                continue
            }

            var inlineStart = lineRange.location
            if let def = parseDefinition(in: utf16, nsText: nsText, lineRange: lineRange) {
                definitions.append(def)
                inlineStart = NSMaxRange(def.markerRange)
            }

            let scanLength = NSMaxRange(lineRange) - inlineStart
            if scanLength > 0 {
                let scanRange = NSRange(location: inlineStart, length: scanLength)
                let refs = parseReferences(
                    in: utf16,
                    nsText: nsText,
                    range: scanRange,
                    excluded: excludedInlineRanges
                )
                references.append(contentsOf: refs)
            }
        }

        return (references, definitions)
    }

    private static func parseDefinition(
        in utf16: [UInt16],
        nsText: NSString,
        lineRange: NSRange
    ) -> GFMFootnoteDefinition? {
        let start = lineRange.location
        let end = NSMaxRange(lineRange)
        var i = start
        var spaces = 0
        while i < end, utf16[i] == 0x20, spaces < 3 {
            spaces += 1
            i += 1
        }
        guard i + 4 < end, utf16[i] == 0x5B, utf16[i + 1] == 0x5E else { return nil } // "[^"

        let openBracketRange = NSRange(location: i, length: 2)
        let idStart = i + 2
        var j = idStart
        while j < end {
            let ch = utf16[j]
            if ch == 0x5D { // ']'
                break
            }
            if isWhitespace(ch) || ch == 0x5B {
                return nil
            }
            j += 1
        }
        guard j > idStart, j + 1 < end, utf16[j] == 0x5D, utf16[j + 1] == 0x3A else { // "]:"
            return nil
        }

        let idRange = NSRange(location: idStart, length: j - idStart)
        let id = nsText.substring(with: idRange)
        let closeBracketRange = NSRange(location: j, length: 1)
        let colonRange = NSRange(location: j + 1, length: 1)

        var contentStart = j + 2
        while contentStart < end, utf16[contentStart] == 0x20 || utf16[contentStart] == 0x09 {
            contentStart += 1
        }
        let markerRange = NSRange(location: start, length: contentStart - start)
        let contentRange = NSRange(location: contentStart, length: end - contentStart)

        return GFMFootnoteDefinition(
            id: id,
            lineRange: lineRange,
            markerRange: markerRange,
            openBracketRange: openBracketRange,
            idRange: idRange,
            closeBracketRange: closeBracketRange,
            colonRange: colonRange,
            contentRange: contentRange
        )
    }

    private static func parseReferences(
        in utf16: [UInt16],
        nsText: NSString,
        range: NSRange,
        excluded: [NSRange]
    ) -> [GFMFootnoteReference] {
        var result: [GFMFootnoteReference] = []
        let end = NSMaxRange(range)
        var i = range.location

        while i < end {
            if let skipTo = skipEndIfExcluded(at: i, excluded: excluded) {
                i = skipTo
                continue
            }
            if utf16[i] == 0x5C { // '\'
                i += 2
                continue
            }
            if utf16[i] == 0x5B, i + 1 < end, utf16[i + 1] == 0x5E { // "[^"
                if i > range.location, utf16[i - 1] == 0x21 { // "![^..."
                    i += 1
                    continue
                }
                let idStart = i + 2
                var j = idStart
                var valid = true
                while j < end {
                    let ch = utf16[j]
                    if ch == 0x5D { // ']'
                        break
                    }
                    if isWhitespace(ch) || ch == 0x5B {
                        valid = false
                        break
                    }
                    j += 1
                }
                if valid, j > idStart, j < end, utf16[j] == 0x5D {
                    let nextChar = (j + 1 < end) ? utf16[j + 1] : 0
                    if nextChar != 0x28 { // not a link `[^id](url)`
                        let idRange = NSRange(location: idStart, length: j - idStart)
                        let fullRange = NSRange(location: i, length: j + 1 - i)
                        result.append(
                            GFMFootnoteReference(
                                id: nsText.substring(with: idRange),
                                fullRange: fullRange,
                                openMarkerRange: NSRange(location: i, length: 2),
                                idRange: idRange,
                                closeMarkerRange: NSRange(location: j, length: 1)
                            )
                        )
                        i = j + 1
                        continue
                    }
                }
            }
            i += 1
        }
        return result
    }

    private static func skipEndIfExcluded(at index: Int, excluded: [NSRange]) -> Int? {
        for range in excluded where NSLocationInRange(index, range) {
            return NSMaxRange(range)
        }
        return nil
    }

    private static func isWhitespace(_ unit: UInt16) -> Bool {
        unit == 0x20 || unit == 0x09 || unit == 0x0A || unit == 0x0D
    }
}

/// `LivePreviewExtension` that renders inactive GFM pipe tables via `TableOverlayView` and GFM footnotes
/// while preserving `NSTextStorage.string` as 100% pure Markdown.
@MainActor
public final class GFMTableFootnoteExtension: LivePreviewExtension {
    private static let hiddenFont = NSFont.systemFont(ofSize: 0.01)

    public weak var editorView: NoteEditorView?
    private var inactiveTables: [(table: GFMTable, metrics: TableOverlayView.LayoutMetrics)] = []
    private var overlayViews: [TableOverlayView] = []
    private var lastBaseFontSize: CGFloat = PreferencesDefaults.editorFontSize
    private var lastAppliedWidth: CGFloat = 0

    public init(editorView: NoteEditorView? = nil) {
        self.editorView = editorView
    }

    public func applyAdditionalPreview(
        to textStorage: NSTextStorage,
        document: MarkdownParsedDocument,
        activeRange: NSRange,
        baseFontSize: CGFloat
    ) {
        lastBaseFontSize = baseFontSize
        let tables = GFMTableParser.parse(in: document)
        let availableWidth = effectiveAvailableWidth()

        var nextInactiveTables: [(GFMTable, TableOverlayView.LayoutMetrics)] = []

        for table in tables {
            if isTableActive(table, activeRange: activeRange) {
                let baseFont = NSFont.systemFont(ofSize: baseFontSize)
                textStorage.setAttributes(
                    [
                        .font: baseFont,
                        .foregroundColor: NSColor.textColor,
                        .paragraphStyle: NSParagraphStyle.default
                    ],
                    range: table.fullRange
                )
            } else {
                let metrics = TableOverlayView.layoutMetrics(
                    for: table,
                    availableWidth: availableWidth,
                    baseFontSize: baseFontSize
                )
                applyInactiveTableAttributes(
                    table,
                    metrics: metrics,
                    to: textStorage
                )
                nextInactiveTables.append((table, metrics))
            }
        }

        inactiveTables = nextInactiveTables
        rebuildTableOverlays(baseFontSize: baseFontSize)

        let footnotes = GFMFootnoteParser.parse(in: document, tables: tables)
        for def in footnotes.definitions where !isRangeActive(def.lineRange, activeRange: activeRange) {
            applyInactiveFootnoteDefinition(def, to: textStorage, baseFontSize: baseFontSize)
        }
        for ref in footnotes.references where !isRangeActive(ref.fullRange, activeRange: activeRange) {
            applyInactiveFootnoteReference(ref, to: textStorage, baseFontSize: baseFontSize)
        }
    }

    /// Re-runs table layout if editor width changed while inactive tables exist, then syncs overlay frames.
    public func handleLayoutChange(in editorView: NoteEditorView) {
        let currentWidth = effectiveAvailableWidth()
        if !inactiveTables.isEmpty, abs(currentWidth - lastAppliedWidth) > 1 {
            lastAppliedWidth = currentWidth
            editorView.livePreviewController.applyIfAllowed(to: editorView)
        }
        syncTableOverlayFrames()
    }

    /// Re-synchronizes `TableOverlayView` subview frames with current `NSLayoutManager` geometry.
    public func syncTableOverlayFrames() {
        guard let editorView,
              !editorView.hasMarkedText(),
              let layoutManager = editorView.layoutManager,
              let textContainer = editorView.textContainer,
              let storage = editorView.textStorage else {
            return
        }

        if inactiveTables.isEmpty {
            removeAllOverlays()
            return
        }

        lastAppliedWidth = effectiveAvailableWidth()
        layoutManager.ensureLayout(for: textContainer)
        let origin = editorView.textContainerOrigin
        let padding = textContainer.lineFragmentPadding

        for (index, item) in inactiveTables.enumerated() where index < overlayViews.count {
            let line0 = item.table.lineRanges[0]
            guard NSMaxRange(line0) <= storage.length else { continue }
            let glyphRange = layoutManager.glyphRange(forCharacterRange: line0, actualCharacterRange: nil)
            guard glyphRange.location < layoutManager.numberOfGlyphs else { continue }
            let lineRect = layoutManager.lineFragmentRect(forGlyphAt: glyphRange.location, effectiveRange: nil)
            let overlay = overlayViews[index]
            overlay.frame = NSRect(
                x: origin.x + padding,
                y: origin.y + lineRect.minY,
                width: item.metrics.totalSize.width,
                height: item.metrics.totalSize.height
            )
        }
    }

    private func applyInactiveTableAttributes(
        _ table: GFMTable,
        metrics: TableOverlayView.LayoutMetrics,
        to textStorage: NSTextStorage
    ) {
        let metadata = JotTableMetadata(table: table)
        let lineCount = table.lineRanges.count
        for (idx, lineRange) in table.lineRanges.enumerated() {
            let style = NSMutableParagraphStyle()
            if idx == 0 {
                style.minimumLineHeight = metrics.totalSize.height
                style.maximumLineHeight = metrics.totalSize.height
                style.paragraphSpacingBefore = 0
                style.paragraphSpacing = 0
                style.lineSpacing = 0
            } else {
                style.minimumLineHeight = 0.01
                style.maximumLineHeight = 0.01
                style.paragraphSpacingBefore = 0
                style.paragraphSpacing = (idx == lineCount - 1) ? 6 : 0
                style.lineSpacing = 0
            }
            textStorage.setAttributes(
                [
                    .font: Self.hiddenFont,
                    .foregroundColor: NSColor.clear,
                    .paragraphStyle: style,
                    .jotSyntaxHidden: true,
                    .jotTable: metadata
                ],
                range: lineRange
            )
        }

        // Also hide newline separators inside table.fullRange so intermediate lines collapse cleanly
        if table.fullRange.length > 0 {
            textStorage.addAttributes(
                [
                    .font: Self.hiddenFont,
                    .foregroundColor: NSColor.clear,
                    .jotSyntaxHidden: true,
                    .jotTable: metadata
                ],
                range: table.fullRange
            )
        }
    }

    private func rebuildTableOverlays(baseFontSize: CGFloat) {
        removeAllOverlays()
        guard let editorView, !inactiveTables.isEmpty else { return }

        let availableWidth = effectiveAvailableWidth()
        for (table, _) in inactiveTables {
            let overlay = TableOverlayView(
                table: table,
                availableWidth: availableWidth,
                baseFontSize: baseFontSize
            ) { [weak editorView] _, _, charOffset in
                guard let editorView, !editorView.hasMarkedText() else { return }
                if let window = editorView.window {
                    window.makeFirstResponder(editorView)
                }
                let maxLen = (editorView.string as NSString).length
                let safeOffset = min(max(0, charOffset), maxLen)
                editorView.setSelectedRange(NSRange(location: safeOffset, length: 0))
            }
            editorView.addSubview(overlay)
            overlayViews.append(overlay)
        }
    }

    private func removeAllOverlays() {
        for overlay in overlayViews {
            overlay.removeFromSuperview()
        }
        overlayViews.removeAll()
    }

    private func effectiveAvailableWidth() -> CGFloat {
        guard let editorView else { return 480 }
        let insetWidth = editorView.textContainerInset.width * 2
        let containerPadding = (editorView.textContainer?.lineFragmentPadding ?? 5) * 2
        let viewWidth = editorView.bounds.width - insetWidth - containerPadding
        let containerWidth = (editorView.textContainer?.size.width ?? 0) - containerPadding
        let width = max(viewWidth, containerWidth)
        return max(200, width)
    }

    private func isTableActive(_ table: GFMTable, activeRange: NSRange) -> Bool {
        for lineRange in table.lineRanges {
            if isRangeActive(lineRange, activeRange: activeRange) {
                return true
            }
        }
        return false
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

    private func applyInactiveFootnoteDefinition(
        _ def: GFMFootnoteDefinition,
        to textStorage: NSTextStorage,
        baseFontSize: CGFloat
    ) {
        let style = NSMutableParagraphStyle()
        style.firstLineHeadIndent = 0
        style.headIndent = 16
        style.paragraphSpacingBefore = 2
        style.paragraphSpacing = 2

        let metadata = JotFootnoteDefinitionMetadata(
            id: def.id,
            lineRange: def.lineRange,
            contentRange: def.contentRange
        )

        textStorage.addAttributes(
            [
                .paragraphStyle: style,
                .jotFootnoteDefinition: metadata
            ],
            range: def.lineRange
        )

        hideSyntax(in: def.openBracketRange, of: textStorage)
        hideSyntax(in: def.closeBracketRange, of: textStorage)

        let labelFont = NSFont.systemFont(ofSize: max(10, (baseFontSize * 0.85).rounded()), weight: .semibold)
        textStorage.addAttributes(
            [
                .font: labelFont,
                .foregroundColor: NSColor.linkColor
            ],
            range: def.idRange
        )
        textStorage.addAttributes(
            [
                .font: labelFont,
                .foregroundColor: NSColor.secondaryLabelColor
            ],
            range: def.colonRange
        )

        guard def.contentRange.length > 0 else { return }
        let footnoteSize = max(11, (baseFontSize * 0.88).rounded())
        textStorage.enumerateAttributes(in: def.contentRange, options: []) { attrs, subrange, _ in
            if (attrs[.jotSyntaxHidden] as? Bool) == true {
                return
            }
            if let existingFont = attrs[.font] as? NSFont {
                let scaledFont: NSFont
                if existingFont.isFixedPitch {
                    scaledFont = NSFont.monospacedSystemFont(ofSize: max(10, (footnoteSize * 0.93).rounded()), weight: .regular)
                } else {
                    let traits = NSFontManager.shared.traits(of: existingFont)
                    var converted = NSFont.systemFont(ofSize: footnoteSize)
                    if traits.contains(.boldFontMask) {
                        converted = NSFontManager.shared.convert(converted, toHaveTrait: .boldFontMask)
                    }
                    if traits.contains(.italicFontMask) {
                        converted = NSFontManager.shared.convert(converted, toHaveTrait: .italicFontMask)
                    }
                    scaledFont = converted
                }
                textStorage.addAttribute(.font, value: scaledFont, range: subrange)
            }
            if attrs[.link] == nil {
                textStorage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: subrange)
            }
        }
    }

    private func applyInactiveFootnoteReference(
        _ ref: GFMFootnoteReference,
        to textStorage: NSTextStorage,
        baseFontSize: CGFloat
    ) {
        hideSyntax(in: ref.openMarkerRange, of: textStorage)
        hideSyntax(in: ref.closeMarkerRange, of: textStorage)

        let supSize = max(9, (baseFontSize * 0.72).rounded())
        let supFont = NSFont.systemFont(ofSize: supSize, weight: .semibold)
        let baselineOffset = (baseFontSize * 0.34).rounded()
        let metadata = JotFootnoteReferenceMetadata(
            id: ref.id,
            fullRange: ref.fullRange,
            idRange: ref.idRange
        )

        textStorage.addAttribute(.jotFootnoteReference, value: metadata, range: ref.fullRange)
        textStorage.addAttributes(
            [
                .font: supFont,
                .baselineOffset: baselineOffset,
                .foregroundColor: NSColor.linkColor
            ],
            range: ref.idRange
        )
    }

    private func hideSyntax(in range: NSRange, of textStorage: NSTextStorage) {
        guard range.length > 0 else { return }
        textStorage.addAttributes(
            [
                .font: Self.hiddenFont,
                .foregroundColor: NSColor.clear,
                .jotSyntaxHidden: true
            ],
            range: range
        )
    }
}
