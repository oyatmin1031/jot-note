import Foundation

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

/// Parses GFM pipe tables from a `ParsedMarkdownNote` while ignoring fenced code blocks.
public enum GFMTableParser {
    public static func parse(in note: ParsedMarkdownNote) -> [GFMTable] {
        let lines = note.lines
        guard lines.count >= 2 else { return [] }

        let nsText = note.text as NSString
        let utf16 = Array(note.text.utf16)
        let fencedLineStarts = MarkdownCodeExclusion.fencedLineStarts(in: note)
        let nonTableLineStarts = Set(
            note.headings.map(\.lineRange.location)
                + note.blockquotes.map(\.lineRange.location)
                + note.horizontalRules.map(\.lineRange.location)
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
