import AppKit

/// Pure Markdown editing ergonomics (list/checkbox/blockquote `Enter` continuation & exit, `Tab`/`Shift+Tab` indentation).
public enum EditorErgonomics {
    public struct EditAction: Equatable, Sendable {
        public let replaceRange: NSRange
        public let replacement: String
        public let newSelection: NSRange

        public init(replaceRange: NSRange, replacement: String, newSelection: NSRange) {
            self.replaceRange = replaceRange
            self.replacement = replacement
            self.newSelection = newSelection
        }
    }

    public static func newlineAction(in text: String, selectedRange: NSRange) -> EditAction? {
        guard selectedRange.length == 0 else { return nil }
        let nsText = text as NSString
        let caret = min(max(0, selectedRange.location), nsText.length)

        var lineStart = 0
        var lineEnd = 0
        var contentsEnd = 0
        nsText.getLineStart(&lineStart, end: &lineEnd, contentsEnd: &contentsEnd, for: NSRange(location: caret, length: 0))
        let lineRange = NSRange(location: lineStart, length: contentsEnd - lineStart)
        guard lineRange.length > 0 else { return nil }

        let lineString = nsText.substring(with: lineRange)
        let nsLine = lineString as NSString
        let caretInLine = caret - lineStart
        let parsed = MarkdownNoteParser.parse(lineString)

        if let item = parsed.listItems.first {
            guard caretInLine >= NSMaxRange(item.markerRange) else { return nil }
            let content = nsLine.substring(with: item.contentRange).trimmingCharacters(in: .whitespaces)
            if content.isEmpty {
                // A nested empty item moves up one level, as Shift+Tab does; a top-level one leaves the list.
                let removedCount = removableIndentCount(in: lineString)
                if removedCount > 0 {
                    return EditAction(
                        replaceRange: NSRange(location: lineStart, length: removedCount),
                        replacement: "",
                        newSelection: NSRange(location: contentsEnd - removedCount, length: 0)
                    )
                }
                return EditAction(
                    replaceRange: lineRange,
                    replacement: "",
                    newSelection: NSRange(location: lineStart, length: 0)
                )
            }

            let indent = nsLine.substring(with: NSRange(location: 0, length: item.markerRange.location))
            let nextPrefix: String
            switch item.kind {
            case .unordered:
                let bullet = nsLine.substring(with: item.glyphRange)
                nextPrefix = "\(indent)\(bullet) "
            case let .ordered(number):
                nextPrefix = "\(indent)\(number + 1). "
            case .checkbox:
                let bullet = nsLine.substring(with: NSRange(location: item.glyphRange.location, length: 1))
                nextPrefix = "\(indent)\(bullet) [ ] "
            }
            let insertion = "\n" + nextPrefix
            return EditAction(
                replaceRange: NSRange(location: caret, length: 0),
                replacement: insertion,
                newSelection: NSRange(location: caret + (insertion as NSString).length, length: 0)
            )
        }

        if let quote = parsed.blockquotes.first {
            guard caretInLine >= NSMaxRange(quote.markerRange) else { return nil }
            let content = nsLine.substring(with: quote.contentRange).trimmingCharacters(in: .whitespaces)
            if content.isEmpty {
                return EditAction(
                    replaceRange: lineRange,
                    replacement: "",
                    newSelection: NSRange(location: lineStart, length: 0)
                )
            }

            var prefix = nsLine.substring(with: quote.markerRange)
            if !prefix.hasSuffix(" ") && !prefix.hasSuffix("\t") {
                prefix += " "
            }
            let insertion = "\n" + prefix
            return EditAction(
                replaceRange: NSRange(location: caret, length: 0),
                replacement: insertion,
                newSelection: NSRange(location: caret + (insertion as NSString).length, length: 0)
            )
        }

        return nil
    }

    public static func indentAction(in text: String, selectedRange: NSRange, indent: Bool) -> EditAction? {
        let nsText = text as NSString
        let targetLines = intersectingLineRanges(in: nsText, selectedRange: selectedRange)
        guard !targetLines.isEmpty else { return nil }

        let listLineIndices = targetLines.indices.filter { idx in
            let lineStr = nsText.substring(with: targetLines[idx])
            return !MarkdownNoteParser.parse(lineStr).listItems.isEmpty
        }
        guard !listLineIndices.isEmpty else { return nil }

        let firstLineStart = targetLines[0].location
        let lastLineEnd = NSMaxRange(targetLines[targetLines.count - 1])
        let blockRange = NSRange(location: firstLineStart, length: lastLineEnd - firstLineStart)

        let unit = indentUnit(in: nsText)
        let unitLength = (unit as NSString).length
        var rebuilt = ""
        var selStart = selectedRange.location
        var selEnd = NSMaxRange(selectedRange)
        let listIndexSet = Set(listLineIndices)

        for (idx, lineRange) in targetLines.enumerated() {
            if idx > 0 {
                rebuilt += "\n"
            }
            let lineStr = nsText.substring(with: lineRange)
            guard listIndexSet.contains(idx) else {
                rebuilt += lineStr
                continue
            }

            if indent {
                rebuilt += unit + lineStr
                if selStart >= lineRange.location {
                    selStart += unitLength
                }
                if selEnd >= lineRange.location {
                    selEnd += unitLength
                }
            } else {
                let removedCount = removableIndentCount(in: lineStr)
                if removedCount > 0 {
                    let dropIndex = lineStr.index(lineStr.startIndex, offsetBy: removedCount)
                    rebuilt += String(lineStr[dropIndex...])
                    if selStart > lineRange.location {
                        selStart -= min(removedCount, selStart - lineRange.location)
                    }
                    if selEnd > lineRange.location {
                        selEnd -= min(removedCount, selEnd - lineRange.location)
                    }
                } else {
                    rebuilt += lineStr
                }
            }
        }

        let newSelection = NSRange(location: selStart, length: max(0, selEnd - selStart))
        return EditAction(replaceRange: blockRange, replacement: rebuilt, newSelection: newSelection)
    }

    /// Indents with a tab when the Note already indents a list item with one (Obsidian's default), else with two spaces,
    /// so one Note never mixes the two: Obsidian counts `"  \t"` as one tab stop, not a deeper level.
    private static func indentUnit(in nsText: NSString) -> String {
        let usesTabs = MarkdownNoteParser.parse(nsText as String).listItems.contains { item in
            item.markerRange.location > item.lineRange.location && nsText.character(at: item.lineRange.location) == 0x09
        }
        return usesTabs ? "\t" : "  "
    }

    private static func intersectingLineRanges(in nsText: NSString, selectedRange: NSRange) -> [NSRange] {
        let allLines = MarkdownNoteParser.lineRanges(in: nsText)
        if selectedRange.length == 0 {
            let loc = min(max(0, selectedRange.location), nsText.length)
            return allLines.filter { line in
                NSLocationInRange(loc, line) || loc == NSMaxRange(line)
            }.prefix(1).map { $0 }
        }

        let selStart = selectedRange.location
        let selEnd = NSMaxRange(selectedRange)
        return allLines.filter { line in
            let lineEnd = NSMaxRange(line)
            if line.length == 0 {
                return selStart <= line.location && selEnd > line.location
            }
            return line.location < selEnd && lineEnd > selStart
        }
    }

    private static func removableIndentCount(in line: String) -> Int {
        if line.hasPrefix("\t") {
            return 1
        }
        var spaces = 0
        for ch in line {
            if ch == " " && spaces < 2 {
                spaces += 1
            } else {
                break
            }
        }
        return spaces
    }
}
