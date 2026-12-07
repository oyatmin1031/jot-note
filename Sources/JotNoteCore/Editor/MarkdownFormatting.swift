import Foundation

/// Pure text edits behind the formatting shortcuts (`Cmd+B`, `Cmd+I`, `Cmd+Shift+X`, `Cmd+E`, `Cmd+K`).
public enum MarkdownFormatting {
    public typealias Kind = ParsedMarkdownNote.InlineSpan.Kind
    public typealias EditAction = EditorErgonomics.EditAction

    private struct Edit {
        let range: NSRange
        let replacement: String
    }

    // MARK: Inline styles

    /// Adds or removes `kind` on the selection, or on the word or span around the caret. Between words it inserts an
    /// empty marker pair to type into; at the end of a styled span it steps out of it. Returns `nil` in code and URLs.
    public static func toggle(_ kind: Kind, in text: String, selectedRange: NSRange) -> EditAction? {
        let note = MarkdownNoteParser.parse(text)
        let nsText = text as NSString
        guard NSMaxRange(selectedRange) <= nsText.length, !touchesFencedCode(selectedRange, in: note) else { return nil }
        return selectedRange.length == 0
            ? toggleAtCaret(kind, caret: selectedRange.location, note: note, nsText: nsText)
            : toggleSelection(kind, selection: selectedRange, note: note, nsText: nsText)
    }

    private static func toggleAtCaret(
        _ kind: Kind,
        caret: Int,
        note: ParsedMarkdownNote,
        nsText: NSString
    ) -> EditAction? {
        let marker = marker(for: kind)
        let length = marker.utf16.count

        if isInsideEmptyPair(kind, caret: caret, note: note, nsText: nsText) {
            return EditAction(
                replaceRange: NSRange(location: caret - length, length: length * 2),
                replacement: "",
                newSelection: NSRange(location: caret - length, length: 0)
            )
        }

        if let span = note.inlineSpans.last(where: { $0.kind == kind && isStrictlyInside(caret, $0.fullRange) }) {
            if caret >= NSMaxRange(span.contentRange) {
                return moveCaret(to: NSMaxRange(span.fullRange))
            }
            return apply(removing(span, nsText: nsText), selecting: NSRange(location: caret, length: 0), in: nsText)
        }

        if let stepOut = stepOutPastTrailingSpaces(kind, caret: caret, nsText: nsText) {
            return stepOut
        }

        let position = NSRange(location: caret, length: 0)
        guard !isLiteral(position, for: kind, in: note) else { return nil }

        if let word = wordRange(around: caret, in: nsText) {
            let wrapped = marker + nsText.substring(with: word) + marker
            return EditAction(
                replaceRange: word,
                replacement: wrapped,
                newSelection: NSRange(location: caret + length, length: 0)
            )
        }
        return EditAction(
            replaceRange: position,
            replacement: marker + marker,
            newSelection: NSRange(location: caret + length, length: 0)
        )
    }

    private static func toggleSelection(
        _ kind: Kind,
        selection: NSRange,
        note: ParsedMarkdownNote,
        nsText: NSString
    ) -> EditAction? {
        // Inline styles cannot cross lines, so each selected line is styled on its own.
        let segments = lineSegments(of: selection, note: note, nsText: nsText)
            .filter { !isLiteral($0, for: kind, in: note) }
        guard let first = segments.first, let last = segments.last else { return nil }

        let enclosing = segments.map { segment in
            let core = trimmingMarkers(segment, in: nsText)
            return note.inlineSpans.last { $0.kind == kind && contains($0.contentRange, core) }
        }

        var edits: [Edit] = []
        if enclosing.allSatisfy({ $0 != nil }) {
            var removed: [NSRange] = []
            for case let span? in enclosing where !removed.contains(span.fullRange) {
                removed.append(span.fullRange)
                edits += removing(span, nsText: nsText)
            }
            return apply(edits, selecting: NSUnionRange(first, last), in: nsText)
        }

        var styled: NSRange?
        for (segment, span) in zip(segments, enclosing) {
            let target = span == nil ? expandingOverSpans(segment, note: note) : segment
            styled = styled.map { NSUnionRange($0, target) } ?? target
            guard span == nil else { continue }

            let inner = note.inlineSpans
                .filter { $0.kind == kind && contains(target, $0.fullRange) }
                .flatMap { removing($0, nsText: nsText) }
            let (open, close) = markers(for: kind, around: nsText.substring(with: target), removesInnerSpans: !inner.isEmpty)
            edits.append(Edit(range: NSRange(location: target.location, length: 0), replacement: open))
            edits += inner.sorted { $0.range.location < $1.range.location }
            edits.append(Edit(range: NSRange(location: NSMaxRange(target), length: 0), replacement: close))
        }
        return apply(edits, selecting: styled ?? selection, in: nsText)
    }

    // MARK: Links

    /// Turns the selection (or the word at the caret) into a link, filling in `clipboardURL` when there is one.
    /// Inside an existing link it selects the address instead.
    public static func link(
        in text: String,
        selectedRange: NSRange,
        clipboardURL: () -> String?
    ) -> EditAction? {
        let note = MarkdownNoteParser.parse(text)
        let nsText = text as NSString
        guard NSMaxRange(selectedRange) <= nsText.length, !touchesFencedCode(selectedRange, in: note) else { return nil }

        let existing = note.links.first {
            selectedRange.length == 0
                ? isStrictlyInside(selectedRange.location, $0.fullRange)
                : contains($0.fullRange, selectedRange)
        }
        if let existing {
            let address = NSRange(
                location: existing.closeAndURLRange.location + 2,
                length: existing.closeAndURLRange.length - 3
            )
            return EditAction(replaceRange: NSRange(location: address.location, length: 0), replacement: "", newSelection: address)
        }

        let target: NSRange
        if selectedRange.length == 0 {
            target = wordRange(around: selectedRange.location, in: nsText) ?? selectedRange
        } else {
            let segments = lineSegments(of: selectedRange, note: note, nsText: nsText)
            guard segments.count == 1 else { return nil }
            target = segments[0]
        }
        guard !isLiteral(target, for: .bold, in: note) else { return nil }

        let label = nsText.substring(with: target)
        let start = target.location
        if let address = webAddress(from: label) {
            return EditAction(
                replaceRange: target,
                replacement: "[](\(address))",
                newSelection: NSRange(location: start + 1, length: 0)
            )
        }

        let address = clipboardURL().flatMap(webAddress(from:)) ?? ""
        let replacement = "[\(label)](\(address))"
        let caret: Int
        if label.isEmpty {
            caret = start + 1
        } else {
            let end = start + replacement.utf16.count
            caret = address.isEmpty ? end - 1 : end
        }
        return EditAction(replaceRange: target, replacement: replacement, newSelection: NSRange(location: caret, length: 0))
    }

    /// Returns `string` as a link address if it is a single web or mail address. Parentheses are percent-encoded
    /// because they would end the Markdown link early.
    public static func webAddress(from string: String) -> String? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased() else {
            return nil
        }
        let isWeb = (scheme == "http" || scheme == "https") && url.host?.isEmpty == false
        let isMail = scheme == "mailto" && trimmed.contains("@")
        guard isWeb || isMail else { return nil }
        return trimmed
            .replacingOccurrences(of: "(", with: "%28")
            .replacingOccurrences(of: ")", with: "%29")
    }

    // MARK: Markers

    private static func marker(for kind: Kind) -> String {
        switch kind {
        case .bold: "**"
        case .italic: "*"
        case .strikethrough: "~~"
        case .inlineCode: "`"
        }
    }

    /// Code that itself contains backticks needs a longer fence, padded with spaces.
    private static func markers(for kind: Kind, around content: String, removesInnerSpans: Bool) -> (String, String) {
        guard kind == .inlineCode, !removesInnerSpans, content.contains("`") else {
            return (marker(for: kind), marker(for: kind))
        }
        var longest = 0
        var current = 0
        for character in content {
            current = character == "`" ? current + 1 : 0
            longest = max(longest, current)
        }
        let fence = String(repeating: "`", count: longest + 1)
        return (fence + " ", " " + fence)
    }

    private static func removing(_ span: ParsedMarkdownNote.InlineSpan, nsText: NSString) -> [Edit] {
        var open = span.openMarkerRange
        var close = span.closeMarkerRange
        if span.kind == .inlineCode, open.length > 1, span.contentRange.length > 2 {
            let content = nsText.substring(with: span.contentRange)
            if content.hasPrefix(" "), content.hasSuffix(" ") {
                open.length += 1
                close = NSRange(location: close.location - 1, length: close.length + 1)
            }
        }
        return [Edit(range: open, replacement: ""), Edit(range: close, replacement: "")]
    }

    private static func isInsideEmptyPair(_ kind: Kind, caret: Int, note: ParsedMarkdownNote, nsText: NSString) -> Bool {
        let unit = marker(for: kind).utf16.first!
        var left = 0
        while caret - left > 0, nsText.character(at: caret - left - 1) == unit { left += 1 }
        var right = 0
        while caret + right < nsText.length, nsText.character(at: caret + right) == unit { right += 1 }
        guard left == right else { return false }
        // Between two styled spans (`**a**|**b**`), or inside one, the markers belong to those spans.
        guard !note.inlineSpans.contains(where: { $0.fullRange.location <= caret && caret <= NSMaxRange($0.fullRange) }) else {
            return false
        }
        switch kind {
        case .bold: return left == 2 || left == 3
        case .italic: return left == 1 || left == 3
        case .strikethrough: return left == 2
        case .inlineCode: return left == 1
        }
    }

    /// `**word |**` is not bold in Markdown because of the space, so stepping out also moves the space: `**word** |`.
    private static func stepOutPastTrailingSpaces(_ kind: Kind, caret: Int, nsText: NSString) -> EditAction? {
        let marker = marker(for: kind)
        let length = marker.utf16.count
        guard caret + length <= nsText.length,
              nsText.substring(with: NSRange(location: caret, length: length)) == marker else {
            return nil
        }
        var contentEnd = caret
        while contentEnd > 0, isBlank(nsText.character(at: contentEnd - 1)) { contentEnd -= 1 }
        guard contentEnd < caret else { return nil }

        let spaces = NSRange(location: contentEnd, length: caret - contentEnd)
        let closed = MarkdownNoteParser.parse(nsText.replacingCharacters(in: spaces, with: ""))
        guard closed.inlineSpans.contains(where: { $0.kind == kind && NSMaxRange($0.contentRange) == contentEnd }) else {
            return nil
        }
        return EditAction(
            replaceRange: NSRange(location: contentEnd, length: spaces.length + length),
            replacement: marker + nsText.substring(with: spaces),
            newSelection: NSRange(location: caret + length, length: 0)
        )
    }

    // MARK: Ranges

    private static func touchesFencedCode(_ range: NSRange, in note: ParsedMarkdownNote) -> Bool {
        note.fencedCodeBlocks.contains {
            range.location <= NSMaxRange($0.fullRange) && NSMaxRange(range) >= $0.fullRange.location
        }
    }

    /// True where new markers would show up as plain text or break an address.
    private static func isLiteral(_ range: NSRange, for kind: Kind, in note: ParsedMarkdownNote) -> Bool {
        let inCode = kind != .inlineCode && note.inlineSpans.contains {
            $0.kind == .inlineCode && contains($0.fullRange, range)
                && range.location > $0.fullRange.location && NSMaxRange(range) < NSMaxRange($0.fullRange)
        }
        let inAddress = note.links.contains {
            range.location > $0.closeAndURLRange.location && NSMaxRange(range) < NSMaxRange($0.closeAndURLRange)
        }
        return inCode || inAddress
    }

    /// The selected part of each line, without list, quote, or heading markers and surrounding blanks.
    private static func lineSegments(of selection: NSRange, note: ParsedMarkdownNote, nsText: NSString) -> [NSRange] {
        var contentStarts: [Int: Int] = [:]
        for heading in note.headings { contentStarts[heading.lineRange.location] = heading.contentRange.location }
        for quote in note.blockquotes { contentStarts[quote.lineRange.location] = quote.contentRange.location }
        for item in note.listItems { contentStarts[item.lineRange.location] = item.contentRange.location }
        let rules = Set(note.horizontalRules.map(\.lineRange.location))

        return note.lines.compactMap { line in
            guard !rules.contains(line.location) else { return nil }
            var start = max(selection.location, contentStarts[line.location] ?? line.location)
            var end = min(NSMaxRange(selection), NSMaxRange(line))
            while start < end, isBlank(nsText.character(at: start)) { start += 1 }
            while end > start, isBlank(nsText.character(at: end - 1)) { end -= 1 }
            return start < end ? NSRange(location: start, length: end - start) : nil
        }
    }

    /// Grows `range` over spans and links it only partly covers, so new markers never interleave with theirs.
    private static func expandingOverSpans(_ range: NSRange, note: ParsedMarkdownNote) -> NSRange {
        let spans = note.inlineSpans.map { (full: $0.fullRange, content: $0.contentRange) }
            + note.links.map { (full: $0.fullRange, content: $0.textRange) }
        var result = range
        var didGrow = true
        while didGrow {
            didGrow = false
            for span in spans where NSIntersectionRange(result, span.full).length > 0
                && !contains(result, span.full)
                && !contains(span.content, result) {
                result = NSUnionRange(result, span.full)
                didGrow = true
            }
        }
        return result
    }

    private static func trimmingMarkers(_ range: NSRange, in nsText: NSString) -> NSRange {
        let markerUnits = Set("*_~`".utf16)
        var start = range.location
        var end = NSMaxRange(range)
        while start < end, markerUnits.contains(nsText.character(at: start)) { start += 1 }
        while end > start, markerUnits.contains(nsText.character(at: end - 1)) { end -= 1 }
        return start < end ? NSRange(location: start, length: end - start) : range
    }

    /// The word the caret is inside of; `nil` at a word's edge, where the user is about to type something new.
    private static func wordRange(around caret: Int, in nsText: NSString) -> NSRange? {
        func wordCharacter(at index: Int) -> NSRange? {
            guard index >= 0, index < nsText.length else { return nil }
            let range = nsText.rangeOfComposedCharacterSequence(at: index)
            let scalars = nsText.substring(with: range).unicodeScalars
            guard let first = scalars.first, CharacterSet.alphanumerics.contains(first) else { return nil }
            return range
        }
        guard var start = wordCharacter(at: caret - 1)?.location,
              var end = wordCharacter(at: caret).map(NSMaxRange) else {
            return nil
        }
        while let previous = wordCharacter(at: start - 1) { start = previous.location }
        while let next = wordCharacter(at: end) { end = NSMaxRange(next) }
        return NSRange(location: start, length: end - start)
    }

    private static func isStrictlyInside(_ location: Int, _ range: NSRange) -> Bool {
        location > range.location && location < NSMaxRange(range)
    }

    private static func contains(_ outer: NSRange, _ inner: NSRange) -> Bool {
        outer.location <= inner.location && NSMaxRange(inner) <= NSMaxRange(outer)
    }

    private static func isBlank(_ unit: unichar) -> Bool {
        unit == 0x20 || unit == 0x09
    }

    // MARK: Applying

    private static func moveCaret(to location: Int) -> EditAction {
        let caret = NSRange(location: location, length: 0)
        return EditAction(replaceRange: caret, replacement: "", newSelection: caret)
    }

    /// Merges `edits` into one replacement (one undo step) and carries `selection` over to the edited text,
    /// leaving markers inserted at its ends outside.
    private static func apply(_ edits: [Edit], selecting selection: NSRange, in nsText: NSString) -> EditAction? {
        let sorted = edits.enumerated()
            .sorted { ($0.element.range.location, $0.offset) < ($1.element.range.location, $1.offset) }
            .map(\.element)
        guard let first = sorted.first, let last = sorted.last else { return nil }

        let replaceRange = NSRange(location: first.range.location, length: NSMaxRange(last.range) - first.range.location)
        let replacement = NSMutableString(string: nsText.substring(with: replaceRange))
        for edit in sorted.reversed() {
            replacement.replaceCharacters(
                in: NSRange(location: edit.range.location - replaceRange.location, length: edit.range.length),
                with: edit.replacement
            )
        }

        func moved(_ position: Int, isEnd: Bool) -> Int {
            var shift = 0
            for edit in sorted {
                if edit.range.location > position { break }
                if edit.range.location == position, isEnd { continue }
                let removed = min(NSMaxRange(edit.range), position) - edit.range.location
                shift += edit.replacement.utf16.count - removed
            }
            return position + shift
        }
        let start = moved(selection.location, isEnd: false)
        let end = selection.length == 0 ? start : max(start, moved(NSMaxRange(selection), isEnd: true))
        return EditAction(
            replaceRange: replaceRange,
            replacement: replacement as String,
            newSelection: NSRange(location: start, length: end - start)
        )
    }
}
