import Foundation

/// Parsed representation of a Markdown Note in UTF-16 `NSRange` coordinates matching `NSTextStorage`.
public struct ParsedMarkdownNote: Sendable {
    public struct Heading: Equatable, Sendable {
        public let level: Int
        public let lineRange: NSRange
        public let markerRange: NSRange
        public let contentRange: NSRange
    }

    public struct InlineSpan: Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            case bold
            case italic
            case strikethrough
            case inlineCode
        }

        public let kind: Kind
        public let fullRange: NSRange
        public let openMarkerRange: NSRange
        public let contentRange: NSRange
        public let closeMarkerRange: NSRange
    }

    public struct FencedCodeBlock: Equatable, Sendable {
        public let fullRange: NSRange
        public let openFenceRange: NSRange
        public let closeFenceRange: NSRange?
        public let contentLineRanges: [NSRange]
        public let language: String?
    }

    public struct ListItem: Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            case unordered
            case ordered(Int)
            case checkbox(checked: Bool, boxRange: NSRange)
        }

        public let kind: Kind
        public let indentColumns: Int
        public let lineRange: NSRange
        public let markerRange: NSRange
        public let glyphRange: NSRange
        public let contentRange: NSRange
    }

    public struct BlockquoteLine: Equatable, Sendable {
        public let depth: Int
        public let lineRange: NSRange
        public let markerRange: NSRange
        public let contentRange: NSRange
    }

    public struct HorizontalRule: Equatable, Sendable {
        public let lineRange: NSRange
    }

    public struct LinkSpan: Equatable, Sendable {
        public let fullRange: NSRange
        public let openBracketRange: NSRange
        public let textRange: NSRange
        public let closeAndURLRange: NSRange
        public let urlString: String
        public let url: URL?
    }

    public let text: String
    public let lines: [NSRange]
    public let headings: [Heading]
    public let fencedCodeBlocks: [FencedCodeBlock]
    public let listItems: [ListItem]
    public let blockquotes: [BlockquoteLine]
    public let horizontalRules: [HorizontalRule]
    public let inlineSpans: [InlineSpan]
    public let links: [LinkSpan]

    public init(
        text: String,
        lines: [NSRange],
        headings: [Heading],
        fencedCodeBlocks: [FencedCodeBlock] = [],
        listItems: [ListItem] = [],
        blockquotes: [BlockquoteLine] = [],
        horizontalRules: [HorizontalRule] = [],
        inlineSpans: [InlineSpan] = [],
        links: [LinkSpan] = []
    ) {
        self.text = text
        self.lines = lines
        self.headings = headings
        self.fencedCodeBlocks = fencedCodeBlocks
        self.listItems = listItems
        self.blockquotes = blockquotes
        self.horizontalRules = horizontalRules
        self.inlineSpans = inlineSpans
        self.links = links
    }
}

/// Pure Foundation Markdown parser producing UTF-16 `NSRange` tokens for live preview and active-region detection.
public enum MarkdownNoteParser {
    private struct PendingFence {
        let fenceChar: UInt16
        let fenceCount: Int
        let openFenceRange: NSRange
        let language: String?
        var contentLineRanges: [NSRange] = []
    }

    public static func parse(_ text: String) -> ParsedMarkdownNote {
        let nsText = text as NSString
        let utf16 = Array(text.utf16)
        let lines = lineRanges(in: nsText)
        var headings: [ParsedMarkdownNote.Heading] = []
        var fencedCodeBlocks: [ParsedMarkdownNote.FencedCodeBlock] = []
        var listItems: [ParsedMarkdownNote.ListItem] = []
        var blockquotes: [ParsedMarkdownNote.BlockquoteLine] = []
        var horizontalRules: [ParsedMarkdownNote.HorizontalRule] = []
        var inlineSpans: [ParsedMarkdownNote.InlineSpan] = []
        var links: [ParsedMarkdownNote.LinkSpan] = []
        var pendingFence: PendingFence?

        for lineRange in lines {
            if var fence = pendingFence {
                if isClosingFence(in: utf16, lineRange: lineRange, char: fence.fenceChar, minCount: fence.fenceCount) {
                    let fullStart = fence.openFenceRange.location
                    let fullEnd = NSMaxRange(lineRange)
                    fencedCodeBlocks.append(
                        ParsedMarkdownNote.FencedCodeBlock(
                            fullRange: NSRange(location: fullStart, length: fullEnd - fullStart),
                            openFenceRange: fence.openFenceRange,
                            closeFenceRange: lineRange,
                            contentLineRanges: fence.contentLineRanges,
                            language: fence.language
                        )
                    )
                    pendingFence = nil
                } else {
                    fence.contentLineRanges.append(lineRange)
                    pendingFence = fence
                }
                continue
            }

            if let opened = parseOpeningFence(in: utf16, nsText: nsText, lineRange: lineRange) {
                pendingFence = opened
                continue
            }

            if isHorizontalRule(in: utf16, lineRange: lineRange) {
                horizontalRules.append(ParsedMarkdownNote.HorizontalRule(lineRange: lineRange))
                continue
            }

            let contentRangeForInline: NSRange
            if let heading = parseHeading(in: utf16, lineRange: lineRange) {
                headings.append(heading)
                contentRangeForInline = heading.contentRange
            } else if let quote = parseBlockquote(in: utf16, lineRange: lineRange) {
                blockquotes.append(quote)
                contentRangeForInline = quote.contentRange
            } else if let listItem = parseListItem(in: utf16, nsText: nsText, lineRange: lineRange) {
                listItems.append(listItem)
                contentRangeForInline = listItem.contentRange
            } else {
                contentRangeForInline = lineRange
            }

            if contentRangeForInline.length > 0 {
                let parsed = parseInline(in: utf16, nsText: nsText, range: contentRangeForInline)
                inlineSpans.append(contentsOf: parsed.spans)
                links.append(contentsOf: parsed.links)
            }
        }

        if let fence = pendingFence {
            let fullStart = fence.openFenceRange.location
            let fullEnd = fence.contentLineRanges.last.map { NSMaxRange($0) } ?? NSMaxRange(fence.openFenceRange)
            fencedCodeBlocks.append(
                ParsedMarkdownNote.FencedCodeBlock(
                    fullRange: NSRange(location: fullStart, length: fullEnd - fullStart),
                    openFenceRange: fence.openFenceRange,
                    closeFenceRange: nil,
                    contentLineRanges: fence.contentLineRanges,
                    language: fence.language
                )
            )
        }

        return ParsedMarkdownNote(
            text: text,
            lines: lines,
            headings: headings,
            fencedCodeBlocks: fencedCodeBlocks,
            listItems: listItems,
            blockquotes: blockquotes,
            horizontalRules: horizontalRules,
            inlineSpans: inlineSpans,
            links: links
        )
    }

    /// Computes the active UTF-16 range covering all lines (and fenced blocks) intersecting `selectedRange`.
    public static func activeRange(for selectedRange: NSRange, in note: ParsedMarkdownNote) -> NSRange {
        let nsText = note.text as NSString
        let clampedLocation = min(max(0, selectedRange.location), nsText.length)
        let clampedLength = min(max(0, selectedRange.length), nsText.length - clampedLocation)
        let clamped = NSRange(location: clampedLocation, length: clampedLength)

        if nsText.length == 0 {
            return NSRange(location: 0, length: 0)
        }

        var active = nsText.lineRange(for: clamped)
        for block in note.fencedCodeBlocks {
            let blockLineSpan = nsText.lineRange(for: block.fullRange)
            let intersects = clamped.length == 0
                ? (NSLocationInRange(clamped.location, block.fullRange) || clamped.location == NSMaxRange(block.fullRange))
                : NSIntersectionRange(active, blockLineSpan).length > 0
            if intersects {
                active = NSUnionRange(active, blockLineSpan)
            }
        }
        return active
    }

    /// Splits `nsText` into per-line content ranges (excluding trailing `\n` / `\r\n`).
    public static func lineRanges(in nsText: NSString) -> [NSRange] {
        var result: [NSRange] = []
        var location = 0
        let totalLength = nsText.length

        while location < totalLength {
            var lineStart = 0
            var lineEnd = 0
            var contentsEnd = 0
            nsText.getLineStart(&lineStart, end: &lineEnd, contentsEnd: &contentsEnd, for: NSRange(location: location, length: 0))
            result.append(NSRange(location: lineStart, length: contentsEnd - lineStart))
            location = lineEnd
        }

        if totalLength == 0 || endsWithNewline(nsText) {
            result.append(NSRange(location: totalLength, length: 0))
        }
        return result
    }

    private static func endsWithNewline(_ nsText: NSString) -> Bool {
        guard nsText.length > 0 else { return false }
        let last = nsText.character(at: nsText.length - 1)
        return last == 0x0A || last == 0x0D
    }

    private static func parseOpeningFence(
        in utf16: [UInt16],
        nsText: NSString,
        lineRange: NSRange
    ) -> PendingFence? {
        guard lineRange.length >= 3 else { return nil }
        let start = lineRange.location
        let end = NSMaxRange(lineRange)
        var i = start
        var spaces = 0
        while i < end, utf16[i] == 0x20, spaces < 3 {
            spaces += 1
            i += 1
        }
        guard i < end, utf16[i] == 0x60 || utf16[i] == 0x7E else { return nil }
        let fenceChar = utf16[i]
        var count = 0
        while i < end, utf16[i] == fenceChar {
            count += 1
            i += 1
        }
        guard count >= 3 else { return nil }

        let infoRange = NSRange(location: i, length: end - i)
        let rawInfo = infoRange.length > 0 ? nsText.substring(with: infoRange).trimmingCharacters(in: .whitespaces) : ""
        if fenceChar == 0x60, rawInfo.contains("`") {
            return nil
        }
        return PendingFence(
            fenceChar: fenceChar,
            fenceCount: count,
            openFenceRange: lineRange,
            language: rawInfo.isEmpty ? nil : rawInfo
        )
    }

    private static func isClosingFence(
        in utf16: [UInt16],
        lineRange: NSRange,
        char: UInt16,
        minCount: Int
    ) -> Bool {
        guard lineRange.length >= minCount else { return false }
        let start = lineRange.location
        let end = NSMaxRange(lineRange)
        var i = start
        var spaces = 0
        while i < end, utf16[i] == 0x20, spaces < 3 {
            spaces += 1
            i += 1
        }
        var count = 0
        while i < end, utf16[i] == char {
            count += 1
            i += 1
        }
        guard count >= minCount else { return false }
        while i < end {
            if utf16[i] != 0x20 && utf16[i] != 0x09 {
                return false
            }
            i += 1
        }
        return true
    }

    private static func parseHeading(in utf16: [UInt16], lineRange: NSRange) -> ParsedMarkdownNote.Heading? {
        guard lineRange.length > 0 else { return nil }
        let start = lineRange.location
        let end = NSMaxRange(lineRange)

        var index = start
        var leadingSpaces = 0
        while index < end, utf16[index] == 0x20, leadingSpaces < 3 {
            leadingSpaces += 1
            index += 1
        }

        var hashCount = 0
        while index < end, utf16[index] == 0x23 {
            hashCount += 1
            index += 1
        }
        guard (1...6).contains(hashCount) else { return nil }
        guard index < end, utf16[index] == 0x20 || utf16[index] == 0x09 else { return nil }

        while index < end, utf16[index] == 0x20 || utf16[index] == 0x09 {
            index += 1
        }

        let markerRange = NSRange(location: start, length: index - start)
        let contentRange = NSRange(location: index, length: end - index)
        return ParsedMarkdownNote.Heading(
            level: hashCount,
            lineRange: lineRange,
            markerRange: markerRange,
            contentRange: contentRange
        )
    }

    private static func isHorizontalRule(in utf16: [UInt16], lineRange: NSRange) -> Bool {
        guard lineRange.length >= 3 else { return false }
        let start = lineRange.location
        let end = NSMaxRange(lineRange)
        var i = start
        var leadingSpaces = 0
        while i < end, utf16[i] == 0x20, leadingSpaces < 3 {
            leadingSpaces += 1
            i += 1
        }
        guard i < end else { return false }
        let marker = utf16[i]
        guard marker == 0x2D || marker == 0x2A || marker == 0x5F else { return false }

        var count = 0
        while i < end {
            let ch = utf16[i]
            if ch == marker {
                count += 1
            } else if ch != 0x20 && ch != 0x09 {
                return false
            }
            i += 1
        }
        return count >= 3
    }

    private static func parseBlockquote(in utf16: [UInt16], lineRange: NSRange) -> ParsedMarkdownNote.BlockquoteLine? {
        guard lineRange.length > 0 else { return nil }
        let start = lineRange.location
        let end = NSMaxRange(lineRange)
        var i = start
        var spaces = 0
        while i < end, utf16[i] == 0x20, spaces < 3 {
            spaces += 1
            i += 1
        }
        guard i < end, utf16[i] == 0x3E else { return nil } // '>'

        var depth = 0
        while i < end, utf16[i] == 0x3E {
            depth += 1
            i += 1
            if i < end, utf16[i] == 0x20 || utf16[i] == 0x09 {
                i += 1
            }
            while i < end, utf16[i] == 0x20, depth < 6 {
                // Allow optional spaces before nested '>'
                if i + 1 < end, utf16[i + 1] == 0x3E {
                    i += 1
                } else {
                    break
                }
            }
        }

        let markerRange = NSRange(location: start, length: i - start)
        let contentRange = NSRange(location: i, length: end - i)
        return ParsedMarkdownNote.BlockquoteLine(
            depth: depth,
            lineRange: lineRange,
            markerRange: markerRange,
            contentRange: contentRange
        )
    }

    private static func parseListItem(
        in utf16: [UInt16],
        nsText: NSString,
        lineRange: NSRange
    ) -> ParsedMarkdownNote.ListItem? {
        guard lineRange.length >= 2 else { return nil }
        let start = lineRange.location
        let end = NSMaxRange(lineRange)
        var i = start
        var indentColumns = 0
        while i < end {
            if utf16[i] == 0x20 {
                indentColumns += 1
                i += 1
            } else if utf16[i] == 0x09 {
                indentColumns += 2
                i += 1
            } else {
                break
            }
        }
        guard i < end else { return nil }

        let markerStart = i
        // Unordered or Checkbox: '-' or '*' followed by space/tab
        if (utf16[i] == 0x2D || utf16[i] == 0x2A),
           i + 1 < end,
           utf16[i + 1] == 0x20 || utf16[i + 1] == 0x09 {
            // Check for `[ ]` / `[x]` / `[X]` followed by space/tab or end-of-line
            if i + 4 < end,
               utf16[i + 2] == 0x5B, // '['
               (utf16[i + 3] == 0x20 || utf16[i + 3] == 0x78 || utf16[i + 3] == 0x58), // ' ', 'x', 'X'
               utf16[i + 4] == 0x5D, // ']'
               (i + 5 == end || utf16[i + 5] == 0x20 || utf16[i + 5] == 0x09) {
                let checked = (utf16[i + 3] == 0x78 || utf16[i + 3] == 0x58)
                let boxRange = NSRange(location: i + 2, length: 3)
                let glyphRange = NSRange(location: i, length: 5)
                let contentStart = (i + 5 < end) ? (i + 6) : (i + 5)
                let markerRange = NSRange(location: markerStart, length: contentStart - markerStart)
                let contentRange = NSRange(location: contentStart, length: end - contentStart)
                return ParsedMarkdownNote.ListItem(
                    kind: .checkbox(checked: checked, boxRange: boxRange),
                    indentColumns: indentColumns,
                    lineRange: lineRange,
                    markerRange: markerRange,
                    glyphRange: glyphRange,
                    contentRange: contentRange
                )
            }

            let glyphRange = NSRange(location: i, length: 1)
            let contentStart = i + 2
            let markerRange = NSRange(location: markerStart, length: contentStart - markerStart)
            let contentRange = NSRange(location: contentStart, length: end - contentStart)
            return ParsedMarkdownNote.ListItem(
                kind: .unordered,
                indentColumns: indentColumns,
                lineRange: lineRange,
                markerRange: markerRange,
                glyphRange: glyphRange,
                contentRange: contentRange
            )
        }

        // Ordered: 1..9 digits followed by '.' and space/tab
        var digitCount = 0
        while i + digitCount < end, utf16[i + digitCount] >= 0x30 && utf16[i + digitCount] <= 0x39, digitCount < 9 {
            digitCount += 1
        }
        if digitCount > 0,
           i + digitCount + 1 < end,
           utf16[i + digitCount] == 0x2E, // '.'
           utf16[i + digitCount + 1] == 0x20 || utf16[i + digitCount + 1] == 0x09 {
            let numberString = nsText.substring(with: NSRange(location: i, length: digitCount))
            let number = Int(numberString) ?? 1
            let glyphRange = NSRange(location: i, length: digitCount + 1)
            let contentStart = i + digitCount + 2
            let markerRange = NSRange(location: markerStart, length: contentStart - markerStart)
            let contentRange = NSRange(location: contentStart, length: end - contentStart)
            return ParsedMarkdownNote.ListItem(
                kind: .ordered(number),
                indentColumns: indentColumns,
                lineRange: lineRange,
                markerRange: markerRange,
                glyphRange: glyphRange,
                contentRange: contentRange
            )
        }

        return nil
    }

    private static func parseInline(
        in utf16: [UInt16],
        nsText: NSString,
        range: NSRange
    ) -> (spans: [ParsedMarkdownNote.InlineSpan], links: [ParsedMarkdownNote.LinkSpan]) {
        var spans: [ParsedMarkdownNote.InlineSpan] = []
        let codeSpans = parseInlineCodeSpans(in: utf16, range: range)
        spans.append(contentsOf: codeSpans)
        let codeRanges = codeSpans.map(\.fullRange)
        let linkSpans = parseLinks(in: utf16, nsText: nsText, range: range, excluded: codeRanges)
        var excluded = codeRanges
        for link in linkSpans {
            excluded.append(link.openBracketRange)
            excluded.append(link.closeAndURLRange)
        }
        spans.append(contentsOf: parseEmphasisAndStrikeSpans(in: utf16, range: range, excluded: excluded))
        return (spans, linkSpans)
    }

    private static func parseLinks(
        in utf16: [UInt16],
        nsText: NSString,
        range: NSRange,
        excluded: [NSRange]
    ) -> [ParsedMarkdownNote.LinkSpan] {
        var result: [ParsedMarkdownNote.LinkSpan] = []
        let end = NSMaxRange(range)
        var i = range.location

        while i < end {
            if let skipTo = MarkdownCodeExclusion.skipEndIfExcluded(at: i, excluded: excluded) {
                i = skipTo
                continue
            }
            if utf16[i] == 0x5C {
                i += 2
                continue
            }
            if utf16[i] == 0x5B { // '['
                // Skip image syntax ![alt](url)
                if i > range.location && utf16[i - 1] == 0x21 {
                    i += 1
                    continue
                }
                if let link = matchLink(in: utf16, nsText: nsText, openBracket: i, limit: end, excluded: excluded) {
                    result.append(link)
                    i = NSMaxRange(link.fullRange)
                    continue
                }
            }
            i += 1
        }
        return result
    }

    private static func matchLink(
        in utf16: [UInt16],
        nsText: NSString,
        openBracket: Int,
        limit: Int,
        excluded: [NSRange]
    ) -> ParsedMarkdownNote.LinkSpan? {
        var i = openBracket + 1
        var bracketDepth = 1
        var closeBracket: Int?

        while i < limit {
            if let skipTo = MarkdownCodeExclusion.skipEndIfExcluded(at: i, excluded: excluded) {
                i = skipTo
                continue
            }
            if utf16[i] == 0x5C {
                i += 2
                continue
            }
            if utf16[i] == 0x5B {
                bracketDepth += 1
            } else if utf16[i] == 0x5D {
                bracketDepth -= 1
                if bracketDepth == 0 {
                    closeBracket = i
                    break
                }
            }
            i += 1
        }

        guard let closeBracket, closeBracket + 1 < limit, utf16[closeBracket + 1] == 0x28 else {
            return nil
        }

        var j = closeBracket + 2
        var parenDepth = 1
        while j < limit {
            if utf16[j] == 0x5C {
                j += 2
                continue
            }
            if utf16[j] == 0x28 {
                parenDepth += 1
            } else if utf16[j] == 0x29 {
                parenDepth -= 1
                if parenDepth == 0 {
                    let urlStart = closeBracket + 2
                    let rawURL = nsText.substring(with: NSRange(location: urlStart, length: j - urlStart))
                        .trimmingCharacters(in: .whitespaces)
                    guard !rawURL.isEmpty else { return nil }
                    let closeEnd = j + 1
                    return ParsedMarkdownNote.LinkSpan(
                        fullRange: NSRange(location: openBracket, length: closeEnd - openBracket),
                        openBracketRange: NSRange(location: openBracket, length: 1),
                        textRange: NSRange(location: openBracket + 1, length: closeBracket - (openBracket + 1)),
                        closeAndURLRange: NSRange(location: closeBracket, length: closeEnd - closeBracket),
                        urlString: rawURL,
                        url: URL(string: rawURL)
                    )
                }
            } else if isWhitespace(utf16[j]) {
                return nil
            }
            j += 1
        }
        return nil
    }

    private static func parseInlineCodeSpans(in utf16: [UInt16], range: NSRange) -> [ParsedMarkdownNote.InlineSpan] {
        var result: [ParsedMarkdownNote.InlineSpan] = []
        let end = NSMaxRange(range)
        var i = range.location

        while i < end {
            if utf16[i] == 0x5C {
                i += 2
                continue
            }
            if utf16[i] == 0x60 {
                var tickCount = 0
                let openStart = i
                while i < end, utf16[i] == 0x60 {
                    tickCount += 1
                    i += 1
                }
                let contentStart = i
                var j = contentStart
                var matched = false
                while j < end {
                    if utf16[j] == 0x60 {
                        let closeStart = j
                        var closeCount = 0
                        while j < end, utf16[j] == 0x60 {
                            closeCount += 1
                            j += 1
                        }
                        if closeCount == tickCount, closeStart > contentStart {
                            result.append(
                                ParsedMarkdownNote.InlineSpan(
                                    kind: .inlineCode,
                                    fullRange: NSRange(location: openStart, length: j - openStart),
                                    openMarkerRange: NSRange(location: openStart, length: tickCount),
                                    contentRange: NSRange(location: contentStart, length: closeStart - contentStart),
                                    closeMarkerRange: NSRange(location: closeStart, length: closeCount)
                                )
                            )
                            i = j
                            matched = true
                            break
                        }
                    } else {
                        j += 1
                    }
                }
                if !matched {
                    continue
                }
            } else {
                i += 1
            }
        }
        return result
    }

    private static func parseEmphasisAndStrikeSpans(
        in utf16: [UInt16],
        range: NSRange,
        excluded: [NSRange]
    ) -> [ParsedMarkdownNote.InlineSpan] {
        var result: [ParsedMarkdownNote.InlineSpan] = []
        let end = NSMaxRange(range)
        var i = range.location

        while i < end {
            if let skipTo = MarkdownCodeExclusion.skipEndIfExcluded(at: i, excluded: excluded) {
                i = skipTo
                continue
            }
            if utf16[i] == 0x5C {
                i += 2
                continue
            }

            let ch = utf16[i]
            if ch == 0x7E, i + 1 < end, utf16[i + 1] == 0x7E {
                if let span = matchDelimitedSpan(
                    kind: .strikethrough,
                    delimiter: 0x7E,
                    length: 2,
                    requireWordBoundary: false,
                    in: utf16,
                    from: i,
                    limit: end,
                    excluded: excluded
                ) {
                    result.append(span)
                    result.append(contentsOf: parseEmphasisAndStrikeSpans(in: utf16, range: span.contentRange, excluded: excluded))
                    i = NSMaxRange(span.fullRange)
                    continue
                }
            }

            if ch == 0x2A || ch == 0x5F {
                let requireBoundary = (ch == 0x5F)
                if ch == 0x2A, i + 2 < end, utf16[i + 1] == 0x2A, utf16[i + 2] == 0x2A,
                   let span = matchDelimitedSpan(
                       kind: .bold,
                       delimiter: ch,
                       length: 2,
                       requireWordBoundary: false,
                       in: utf16,
                       from: i,
                       limit: end,
                       excluded: excluded
                   ) {
                    result.append(span)
                    result.append(contentsOf: parseEmphasisAndStrikeSpans(in: utf16, range: span.contentRange, excluded: excluded))
                    i = NSMaxRange(span.fullRange)
                    continue
                }

                if i + 1 < end, utf16[i + 1] == ch,
                   let span = matchDelimitedSpan(
                       kind: .bold,
                       delimiter: ch,
                       length: 2,
                       requireWordBoundary: requireBoundary,
                       in: utf16,
                       from: i,
                       limit: end,
                       excluded: excluded
                   ) {
                    result.append(span)
                    result.append(contentsOf: parseEmphasisAndStrikeSpans(in: utf16, range: span.contentRange, excluded: excluded))
                    i = NSMaxRange(span.fullRange)
                    continue
                }

                if let span = matchDelimitedSpan(
                    kind: .italic,
                    delimiter: ch,
                    length: 1,
                    requireWordBoundary: requireBoundary,
                    in: utf16,
                    from: i,
                    limit: end,
                    excluded: excluded
                ) {
                    result.append(span)
                    result.append(contentsOf: parseEmphasisAndStrikeSpans(in: utf16, range: span.contentRange, excluded: excluded))
                    i = NSMaxRange(span.fullRange)
                    continue
                }
            }

            i += 1
        }
        return result
    }

    private static func matchDelimitedSpan(
        kind: ParsedMarkdownNote.InlineSpan.Kind,
        delimiter: UInt16,
        length: Int,
        requireWordBoundary: Bool,
        in utf16: [UInt16],
        from openStart: Int,
        limit: Int,
        excluded: [NSRange]
    ) -> ParsedMarkdownNote.InlineSpan? {
        let contentStart = openStart + length
        guard contentStart < limit else { return nil }
        guard !isWhitespace(utf16[contentStart]) else { return nil }

        if requireWordBoundary, openStart > 0, isIdentifierChar(utf16[openStart - 1]) {
            return nil
        }

        var j = contentStart
        // Bold and italic share `*`/`_`, so a run of three may close both: track whether the other one is open inside.
        var isOtherEmphasisOpen = false
        while j + length <= limit {
            if let skipTo = MarkdownCodeExclusion.skipEndIfExcluded(at: j, excluded: excluded) {
                j = skipTo
                continue
            }
            if utf16[j] == 0x5C {
                j += 2
                continue
            }
            if delimiter != 0x7E, utf16[j] == delimiter {
                var runLength = 1
                while j + runLength < limit, utf16[j + runLength] == delimiter { runLength += 1 }
                let otherLength = 3 - length
                if runLength == otherLength {
                    isOtherEmphasisOpen.toggle()
                    j += runLength
                    continue
                }
                if runLength == 3, isOtherEmphasisOpen {
                    isOtherEmphasisOpen = false
                    j += otherLength
                }
            }
            if matchesDelimiter(utf16, at: j, delimiter: delimiter, length: length),
               j > contentStart,
               !isWhitespace(utf16[j - 1]) {
                let closeEnd = j + length
                if requireWordBoundary, closeEnd < limit, isIdentifierChar(utf16[closeEnd]) {
                    j += 1
                    continue
                }
                return ParsedMarkdownNote.InlineSpan(
                    kind: kind,
                    fullRange: NSRange(location: openStart, length: closeEnd - openStart),
                    openMarkerRange: NSRange(location: openStart, length: length),
                    contentRange: NSRange(location: contentStart, length: j - contentStart),
                    closeMarkerRange: NSRange(location: j, length: length)
                )
            }
            j += 1
        }
        return nil
    }

    private static func matchesDelimiter(_ utf16: [UInt16], at index: Int, delimiter: UInt16, length: Int) -> Bool {
        for offset in 0..<length where utf16[index + offset] != delimiter {
            return false
        }
        return true
    }

    private static func isWhitespace(_ unit: UInt16) -> Bool {
        unit == 0x20 || unit == 0x09 || unit == 0x0A || unit == 0x0D
    }

    private static func isIdentifierChar(_ unit: UInt16) -> Bool {
        (unit >= 0x30 && unit <= 0x39)
            || (unit >= 0x41 && unit <= 0x5A)
            || (unit >= 0x61 && unit <= 0x7A)
            || unit == 0x5F
            || unit >= 0x80
    }
}
