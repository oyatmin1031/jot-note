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
                let leadingLength = item.markerRange.location
                if leadingLength > 0 {
                    let leading = ListIndentation(text: nsText).leading(ofLineAt: lineStart, indent: false)
                        ?? String(lineString.dropFirst(removableIndentCount(in: lineString)).prefix { $0 == " " || $0 == "\t" })
                    return EditAction(
                        replaceRange: NSRange(location: lineStart, length: leadingLength),
                        replacement: leading,
                        newSelection: NSRange(location: contentsEnd - leadingLength + (leading as NSString).length, length: 0)
                    )
                }
                return EditAction(
                    replaceRange: lineRange,
                    replacement: "",
                    newSelection: NSRange(location: lineStart, length: 0)
                )
            }

            let typedIndent = nsLine.substring(with: NSRange(location: 0, length: item.markerRange.location))
            // Items between two levels move to one. Others keep their whitespace, which the items around them share.
            let isBetweenLevels = typedIndent.filter { $0 == " " }.count % 2 == 1
            let indent = isBetweenLevels
                ? ListIndentation(text: nsText).snappedLeading(ofLineAt: lineStart) ?? typedIndent
                : typedIndent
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
            if indent != typedIndent {
                let beforeCaret = nsLine.substring(
                    with: NSRange(location: item.markerRange.location, length: caretInLine - item.markerRange.location)
                )
                let replacement = indent + beforeCaret + insertion
                return EditAction(
                    replaceRange: NSRange(location: lineStart, length: caretInLine),
                    replacement: replacement,
                    newSelection: NSRange(location: lineStart + (replacement as NSString).length, length: 0)
                )
            }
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

    /// Moves a list item whose marker was just completed at `caret` back to the nearest indent level, so typing `- `
    /// after five spaces makes an item at four. `nil` when it already sits on a level.
    public static func snapNewListItemAction(in text: String, caret: Int) -> EditAction? {
        let nsText = text as NSString
        guard caret > 0, caret <= nsText.length else { return nil }
        let line = nsText.lineRange(for: NSRange(location: caret, length: 0))
        guard caret > line.location,
              [0x20, 0x09].contains(nsText.character(at: line.location)),
              let item = MarkdownNoteParser.parse(nsText.substring(with: line)).listItems.first,
              line.location + NSMaxRange(item.markerRange) == caret,
              let leading = ListIndentation(text: nsText).snappedLeading(ofLineAt: line.location) else { return nil }
        let typed = NSRange(location: line.location, length: item.markerRange.location)
        guard nsText.substring(with: typed) != leading else { return nil }
        return EditAction(
            replaceRange: typed,
            replacement: leading,
            newSelection: NSRange(location: caret - typed.length + (leading as NSString).length, length: 0)
        )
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

        var indentation = ListIndentation(text: nsText)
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

            let oldLeading = String(lineStr.prefix { $0 == " " || $0 == "\t" })
            let newLeading: String
            if let leading = indentation.leading(ofLineAt: lineRange.location, indent: indent) {
                newLeading = leading
                indentation.setLeading(leading, ofLineAt: lineRange.location)
            } else {
                // A list-like line the Note doesn't treat as a list item, such as one in a code block.
                newLeading = indent ? "  " + oldLeading : String(oldLeading.dropFirst(removableIndentCount(in: lineStr)))
            }
            rebuilt += newLeading + lineStr.dropFirst(oldLeading.count)

            let delta = newLeading.utf16.count - oldLeading.utf16.count
            if delta >= 0 {
                if selStart >= lineRange.location { selStart += delta }
                if selEnd >= lineRange.location { selEnd += delta }
            } else {
                if selStart > lineRange.location { selStart -= min(-delta, selStart - lineRange.location) }
                if selEnd > lineRange.location { selEnd -= min(-delta, selEnd - lineRange.location) }
            }
        }

        let newSelection = NSRange(location: selStart, length: max(0, selEnd - selStart))
        return EditAction(replaceRange: blockRange, replacement: rebuilt, newSelection: newSelection)
    }

    /// The Markdown in `range` as copied. The editor draws a tab as two columns, other programs as up to four or eight,
    /// so list items that mix tabs and spaces would land at other depths there; their tabs become the two spaces shown.
    /// Lists that use only one of the two are copied as written.
    public static func copiedText(in text: String, range: NSRange) -> String {
        let nsText = text as NSString
        let copied = nsText.substring(with: range)
        guard copied.contains("\t") else { return copied }

        let note = MarkdownNoteParser.parse(text)
        let leadings = note.listItems.map {
            NSRange(location: $0.lineRange.location, length: $0.markerRange.location - $0.lineRange.location)
        }.compactMap { NSIntersectionRange($0, range).length > 0 ? nsText.substring(with: $0) : nil }
        guard leadings.contains(where: { $0.contains("\t") }), leadings.contains(where: { $0.contains(" ") }) else {
            return copied
        }

        let codeLines = Set(note.fencedCodeBlocks.flatMap { $0.contentLineRanges.map(\.location) })
        let result = NSMutableString(string: copied)
        for line in note.lines.reversed() where !codeLines.contains(line.location) {
            var end = line.location
            while end < NSMaxRange(line), [0x20, 0x09].contains(nsText.character(at: end)) { end += 1 }
            let leading = NSIntersectionRange(NSRange(location: line.location, length: end - line.location), range)
            guard leading.length > 0 else { continue }
            result.replaceOccurrences(
                of: "\t",
                with: "  ",
                range: NSRange(location: leading.location - range.location, length: leading.length)
            )
        }
        return result as String
    }

    /// The leading whitespace that moves a list item one level in or out. It is taken from the items around it, because
    /// a tab and two spaces look the same here but reach different depths in other programs.
    private struct ListIndentation {
        private struct Entry {
            let location: Int
            /// Items with no unindented text line between them share a list.
            let list: Int
            /// Columns from the marker to the content, which a nested item must reach in Markdown.
            let contentWidth: Int
            let originalLeading: String
            var leading: String
            var columns: Int { Self.columns(of: leading) }
            var originalColumns: Int { Self.columns(of: originalLeading) }

            static func columns(of leading: String) -> Int {
                leading.reduce(0) { $0 + ($1 == "\t" ? 2 : 1) }
            }
        }

        private var entries: [Entry] = []

        init(text nsText: NSString) {
            let note = MarkdownNoteParser.parse(nsText as String)
            let items = Dictionary(note.listItems.map { ($0.lineRange.location, $0) }, uniquingKeysWith: { first, _ in first })
            var list = 0
            for line in note.lines where line.length > 0 {
                if let item = items[line.location] {
                    let leading = nsText.substring(
                        with: NSRange(location: line.location, length: item.markerRange.location - line.location)
                    )
                    var contentWidth = 2
                    if case .ordered = item.kind { contentWidth = item.glyphRange.length + 1 }
                    entries.append(Entry(
                        location: line.location,
                        list: list,
                        contentWidth: contentWidth,
                        originalLeading: leading,
                        leading: leading
                    ))
                } else if ![0x20, 0x09].contains(nsText.character(at: line.location)) {
                    list += 1
                }
            }
        }

        mutating func setLeading(_ leading: String, ofLineAt location: Int) {
            guard let index = entries.firstIndex(where: { $0.location == location }) else { return }
            entries[index].leading = leading
        }

        /// `nil` when the line is not a list item of the Note.
        func leading(ofLineAt location: Int, indent: Bool) -> String? {
            guard let index = entries.firstIndex(where: { $0.location == location }) else { return nil }
            var entry = entries[index]
            let above = entries[..<index].filter { $0.list == entry.list }

            let parent = above.last { $0.originalColumns < entry.originalColumns }
            // An item whose parent has just moved keeps its place under it.
            if let parent, parent.leading != parent.originalLeading {
                return entry.leading.hasPrefix(parent.originalLeading)
                    ? parent.leading + entry.leading.dropFirst(parent.originalLeading.count)
                    : childLeading(of: parent, at: index)
            }

            guard indent else {
                if let parent { return parent.leading }
                return String(entry.leading.dropFirst(EditorErgonomics.removableIndentCount(in: entry.leading)))
            }

            entry.leading = snappedLeading(of: entry, at: index, above: above)
            guard let newParentIndex = above.lastIndex(where: { $0.columns <= entry.columns }),
                  above[newParentIndex].columns == entry.columns else {
                return entry.leading + unit(after: entry.leading, at: index, minimumWidth: 2)
            }
            // Join the items already nested there, however they are indented.
            let nested = above[(newParentIndex + 1)...]
            if let shallowest = nested.map(\.columns).min(),
               let sibling = nested.last(where: { $0.columns == shallowest }) {
                return sibling.leading
            }
            return childLeading(of: above[newParentIndex], at: index)
        }

        /// The deepest indent level at or above the line's own: one used by the item before it or an item that one is
        /// nested in, the level under that item, or further steps of two columns. `nil` when the line is not a list item.
        func snappedLeading(ofLineAt location: Int) -> String? {
            guard let index = entries.firstIndex(where: { $0.location == location }) else { return nil }
            let entry = entries[index]
            return snappedLeading(of: entry, at: index, above: entries[..<index].filter { $0.list == entry.list })
        }

        private func snappedLeading(of entry: Entry, at index: Int, above: [Entry]) -> String {
            let deepest: String
            if let previous = above.last {
                deepest = childLeading(of: previous, at: index)
                if entry.columns < Entry.columns(of: deepest) {
                    // Two columns nest an item here even where a number is wider than that.
                    if entry.columns >= previous.columns + 2 { return deepest }
                    return above.last { $0.columns <= entry.columns }?.leading ?? ""
                }
            } else {
                deepest = ""
            }
            let usesTabs = deepest.isEmpty ? entry.leading.hasPrefix("\t") : deepest.hasSuffix("\t")
            let steps = (entry.columns - Entry.columns(of: deepest)) / 2
            return deepest + String(repeating: usesTabs ? "\t" : "  ", count: steps)
        }

        private func childLeading(of parent: Entry, at index: Int) -> String {
            parent.leading + unit(after: parent.leading, at: index, minimumWidth: parent.contentWidth)
        }

        /// One level in the style of `leading`, or for a top-level item in the style of the nearest indented item.
        private func unit(after leading: String, at index: Int, minimumWidth: Int) -> String {
            let reference = leading.isEmpty
                ? (entries[..<index].last { !$0.originalLeading.isEmpty }
                    ?? entries[index...].first { !$0.originalLeading.isEmpty })?.originalLeading ?? ""
                : leading
            return reference.hasSuffix("\t") ? "\t" : String(repeating: " ", count: minimumWidth)
        }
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
