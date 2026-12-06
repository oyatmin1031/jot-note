import Foundation

/// A parsed LaTeX math expression range in UTF-16 coordinates matching `NSTextStorage`.
public struct LatexMathSpan: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case inline
        case display(isStandaloneBlock: Bool)
    }

    public let kind: Kind
    public let fullRange: NSRange
    public let openMarkerRange: NSRange
    public let contentRange: NSRange
    public let closeMarkerRange: NSRange
    public let latex: String

    public init(
        kind: Kind,
        fullRange: NSRange,
        openMarkerRange: NSRange,
        contentRange: NSRange,
        closeMarkerRange: NSRange,
        latex: String
    ) {
        self.kind = kind
        self.fullRange = fullRange
        self.openMarkerRange = openMarkerRange
        self.contentRange = contentRange
        self.closeMarkerRange = closeMarkerRange
        self.latex = latex
    }

    public var isDisplay: Bool {
        if case .display = kind { return true }
        return false
    }

    public var isStandaloneBlock: Bool {
        if case let .display(standalone) = kind { return standalone }
        return false
    }
}

/// Scans a `MarkdownParsedDocument` for inline (`$...$`) and display (`$$...$$`) LaTeX math,
/// ignoring fenced code blocks, inline code spans, escaped `\$`, and currency expressions.
public enum LatexMathParser {
    private static let dollar: UInt16 = 0x24
    private static let backslash: UInt16 = 0x5C

    public static func parse(in document: MarkdownParsedDocument) -> [LatexMathSpan] {
        let nsText = document.text as NSString
        let utf16 = Array(document.text.utf16)
        guard !utf16.isEmpty else { return [] }

        let fencedRanges = document.fencedCodeBlocks.map(\.fullRange)
        let inlineCodeRanges = document.inlineSpans
            .filter { $0.kind == .inlineCode }
            .map(\.fullRange)

        var spans: [LatexMathSpan] = []
        var occupiedByDisplay: [NSRange] = []

        var pendingOpenOffset: Int?

        for lineRange in document.lines {
            if overlapsAny(lineRange, in: fencedRanges) {
                pendingOpenOffset = nil
                continue
            }

            if let openOffset = pendingOpenOffset {
                if let closeOffset = findClosingBlockDelimiter(
                    in: utf16,
                    lineRange: lineRange,
                    excluded: inlineCodeRanges
                ) {
                    let span = makeDisplaySpan(
                        nsText: nsText,
                        openStart: openOffset,
                        closeStart: closeOffset,
                        isStandaloneBlock: true
                    )
                    if !span.latex.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        spans.append(span)
                        occupiedByDisplay.append(span.fullRange)
                    }
                    pendingOpenOffset = nil
                }
                continue
            }

            // Check if this line opens a standalone multi-line $$ block
            if let openOffset = findStandaloneOpeningBlockDelimiter(
                in: utf16,
                lineRange: lineRange,
                excluded: inlineCodeRanges
            ) {
                // If it also closes on the same line, handle it via single-line display pass below.
                let afterOpen = NSRange(location: openOffset + 2, length: NSMaxRange(lineRange) - (openOffset + 2))
                let hasSameLineClose = findUnescapedDoubleDollar(
                    in: utf16,
                    range: afterOpen,
                    excluded: inlineCodeRanges
                ) != nil

                if !hasSameLineClose {
                    pendingOpenOffset = openOffset
                    continue
                }
            }

            // Scan single-line $$...$$ spans
            let lineDisplaySpans = parseSingleLineDisplaySpans(
                in: utf16,
                nsText: nsText,
                lineRange: lineRange,
                excluded: inlineCodeRanges
            )
            for span in lineDisplaySpans {
                spans.append(span)
                occupiedByDisplay.append(span.fullRange)
            }
        }

        let inlineExcluded = inlineCodeRanges + occupiedByDisplay
        for lineRange in document.lines where !overlapsAny(lineRange, in: fencedRanges) {
            let lineInline = parseInlineSpans(
                in: utf16,
                nsText: nsText,
                lineRange: lineRange,
                excluded: inlineExcluded
            )
            spans.append(contentsOf: lineInline)
        }

        return spans.sorted { $0.fullRange.location < $1.fullRange.location }
    }

    private static func findStandaloneOpeningBlockDelimiter(
        in utf16: [UInt16],
        lineRange: NSRange,
        excluded: [NSRange]
    ) -> Int? {
        let start = lineRange.location
        let end = NSMaxRange(lineRange)
        var i = start
        while i < end, isHorizontalWhitespace(utf16[i]) {
            i += 1
        }
        guard i + 1 < end,
              utf16[i] == dollar,
              utf16[i + 1] == dollar,
              !isInsideAny(i, ranges: excluded) else {
            return nil
        }
        if i + 2 < end, utf16[i + 2] == dollar {
            return nil
        }
        return i
    }

    private static func findClosingBlockDelimiter(
        in utf16: [UInt16],
        lineRange: NSRange,
        excluded: [NSRange]
    ) -> Int? {
        let start = lineRange.location
        let end = NSMaxRange(lineRange)
        guard let closeStart = findUnescapedDoubleDollar(in: utf16, range: lineRange, excluded: excluded) else {
            return nil
        }
        // Only treat as block close if trailing characters after $$ are whitespace
        var trailing = closeStart + 2
        while trailing < end {
            if !isHorizontalWhitespace(utf16[trailing]) {
                return nil
            }
            trailing += 1
        }
        // Also allow content before $$ on the closing line if needed, or standalone $$
        _ = start
        return closeStart
    }

    private static func parseSingleLineDisplaySpans(
        in utf16: [UInt16],
        nsText: NSString,
        lineRange: NSRange,
        excluded: [NSRange]
    ) -> [LatexMathSpan] {
        var result: [LatexMathSpan] = []
        let lineStart = lineRange.location
        let lineEnd = NSMaxRange(lineRange)
        var cursor = lineStart

        while cursor + 1 < lineEnd {
            if let skipTo = skipEndIfInside(cursor, ranges: excluded) {
                cursor = skipTo
                continue
            }
            if utf16[cursor] == backslash {
                cursor += 2
                continue
            }
            if utf16[cursor] == dollar, utf16[cursor + 1] == dollar {
                if cursor + 2 < lineEnd, utf16[cursor + 2] == dollar {
                    while cursor < lineEnd, utf16[cursor] == dollar {
                        cursor += 1
                    }
                    continue
                }
                let searchRange = NSRange(location: cursor + 2, length: lineEnd - (cursor + 2))
                if let closeStart = findUnescapedDoubleDollar(in: utf16, range: searchRange, excluded: excluded) {
                    let isStandalone = isWhitespaceOnly(in: utf16, range: NSRange(location: lineStart, length: cursor - lineStart))
                        && isWhitespaceOnly(in: utf16, range: NSRange(location: closeStart + 2, length: lineEnd - (closeStart + 2)))
                    let span = makeDisplaySpan(
                        nsText: nsText,
                        openStart: cursor,
                        closeStart: closeStart,
                        isStandaloneBlock: isStandalone
                    )
                    if !span.latex.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        result.append(span)
                    }
                    cursor = closeStart + 2
                    continue
                }
            }
            cursor += 1
        }
        return result
    }

    private static func parseInlineSpans(
        in utf16: [UInt16],
        nsText: NSString,
        lineRange: NSRange,
        excluded: [NSRange]
    ) -> [LatexMathSpan] {
        var result: [LatexMathSpan] = []
        let lineStart = lineRange.location
        let lineEnd = NSMaxRange(lineRange)
        var i = lineStart

        while i < lineEnd {
            if let skipTo = skipEndIfInside(i, ranges: excluded) {
                i = skipTo
                continue
            }
            if utf16[i] == backslash {
                i += 2
                continue
            }
            guard utf16[i] == dollar else {
                i += 1
                continue
            }

            // Reject $$ and adjacent $
            if (i + 1 < lineEnd && utf16[i + 1] == dollar) || (i > lineStart && utf16[i - 1] == dollar) {
                i += 1
                continue
            }

            // Opening $ must NOT be followed by whitespace or EOL
            let contentStart = i + 1
            guard contentStart < lineEnd, !isWhitespace(utf16[contentStart]) else {
                i += 1
                continue
            }

            var j = contentStart
            var matched = false
            while j < lineEnd {
                if let skipTo = skipEndIfInside(j, ranges: excluded) {
                    j = skipTo
                    continue
                }
                if utf16[j] == backslash {
                    j += 2
                    continue
                }
                if utf16[j] == dollar {
                    // If we hit $$ or a $ preceded by whitespace, this opening $ cannot form a valid inline span.
                    if (j + 1 < lineEnd && utf16[j + 1] == dollar) || isWhitespace(utf16[j - 1]) {
                        break
                    }
                    if j > contentStart {
                        let contentRange = NSRange(location: contentStart, length: j - contentStart)
                        let fullRange = NSRange(location: i, length: (j + 1) - i)
                        let latex = nsText.substring(with: contentRange)
                        result.append(
                            LatexMathSpan(
                                kind: .inline,
                                fullRange: fullRange,
                                openMarkerRange: NSRange(location: i, length: 1),
                                contentRange: contentRange,
                                closeMarkerRange: NSRange(location: j, length: 1),
                                latex: latex
                            )
                        )
                        i = j + 1
                        matched = true
                        break
                    }
                }
                j += 1
            }

            if !matched {
                i += 1
            }
        }

        return result
    }

    private static func findUnescapedDoubleDollar(
        in utf16: [UInt16],
        range: NSRange,
        excluded: [NSRange]
    ) -> Int? {
        let end = NSMaxRange(range)
        var i = range.location
        while i + 1 < end {
            if let skipTo = skipEndIfInside(i, ranges: excluded) {
                i = skipTo
                continue
            }
            if utf16[i] == backslash {
                i += 2
                continue
            }
            if utf16[i] == dollar, utf16[i + 1] == dollar {
                if i + 2 < end, utf16[i + 2] == dollar {
                    while i < end, utf16[i] == dollar {
                        i += 1
                    }
                    continue
                }
                return i
            }
            i += 1
        }
        return nil
    }

    private static func makeDisplaySpan(
        nsText: NSString,
        openStart: Int,
        closeStart: Int,
        isStandaloneBlock: Bool
    ) -> LatexMathSpan {
        let contentStart = openStart + 2
        let contentRange = NSRange(location: contentStart, length: max(0, closeStart - contentStart))
        let closeEnd = closeStart + 2
        return LatexMathSpan(
            kind: .display(isStandaloneBlock: isStandaloneBlock),
            fullRange: NSRange(location: openStart, length: closeEnd - openStart),
            openMarkerRange: NSRange(location: openStart, length: 2),
            contentRange: contentRange,
            closeMarkerRange: NSRange(location: closeStart, length: 2),
            latex: nsText.substring(with: contentRange)
        )
    }

    private static func overlapsAny(_ target: NSRange, in ranges: [NSRange]) -> Bool {
        for range in ranges {
            if target.length == 0 {
                if NSLocationInRange(target.location, range) {
                    return true
                }
            } else if NSIntersectionRange(target, range).length > 0 {
                return true
            }
        }
        return false
    }

    private static func isInsideAny(_ index: Int, ranges: [NSRange]) -> Bool {
        for range in ranges where NSLocationInRange(index, range) {
            return true
        }
        return false
    }

    private static func skipEndIfInside(_ index: Int, ranges: [NSRange]) -> Int? {
        for range in ranges where NSLocationInRange(index, range) {
            return NSMaxRange(range)
        }
        return nil
    }

    private static func isWhitespaceOnly(in utf16: [UInt16], range: NSRange) -> Bool {
        let end = NSMaxRange(range)
        for idx in range.location..<end {
            if !isHorizontalWhitespace(utf16[idx]) {
                return false
            }
        }
        return true
    }

    private static func isHorizontalWhitespace(_ unit: UInt16) -> Bool {
        unit == 0x20 || unit == 0x09
    }

    private static func isWhitespace(_ unit: UInt16) -> Bool {
        unit == 0x20 || unit == 0x09 || unit == 0x0A || unit == 0x0D
    }
}
