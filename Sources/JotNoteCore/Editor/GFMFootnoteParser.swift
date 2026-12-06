import Foundation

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
        in note: ParsedMarkdownNote,
        tables: [GFMTable] = []
    ) -> (references: [GFMFootnoteReference], definitions: [GFMFootnoteDefinition]) {
        let nsText = note.text as NSString
        let utf16 = Array(note.text.utf16)

        var excludedLineStarts = MarkdownCodeExclusion.fencedLineStarts(in: note)
        for table in tables {
            for line in table.lineRanges {
                excludedLineStarts.insert(line.location)
            }
        }

        var excludedInlineRanges = MarkdownCodeExclusion.inlineCodeRanges(in: note)
        excludedInlineRanges.append(contentsOf: note.links.map(\.fullRange))

        var definitions: [GFMFootnoteDefinition] = []
        var references: [GFMFootnoteReference] = []

        for lineRange in note.lines {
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
            if let skipTo = MarkdownCodeExclusion.skipEndIfExcluded(at: i, excluded: excluded) {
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

    private static func isWhitespace(_ unit: UInt16) -> Bool {
        unit == 0x20 || unit == 0x09 || unit == 0x0A || unit == 0x0D
    }
}
