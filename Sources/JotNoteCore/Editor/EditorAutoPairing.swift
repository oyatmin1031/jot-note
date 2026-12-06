import Foundation

/// Tracks auto-inserted closing delimiters so typing a matching closing character skips over it instead of duplicating.
public struct AutoCloseEntry: Equatable, Sendable {
    public var offset: Int
    public let closing: Character

    public init(offset: Int, closing: Character) {
        self.offset = offset
        self.closing = closing
    }
}

/// Pure, stateful tracker for auto-inserted closing delimiters in UTF-16 `NSTextStorage` coordinates.
public struct AutoPairingTracker: Equatable, Sendable {
    public private(set) var entries: [AutoCloseEntry] = []

    public init(entries: [AutoCloseEntry] = []) {
        self.entries = entries
    }

    public mutating func reset() {
        entries.removeAll()
    }

    /// Removes tracked closing entries that the cursor has moved past.
    public mutating func pruneForCaret(location: Int) {
        entries.removeAll { $0.offset < location }
    }

    public mutating func recordAutoInserted(closing: Character, at offset: Int) {
        entries.append(AutoCloseEntry(offset: offset, closing: closing))
    }

    public mutating func hasTrackedClosing(_ closing: Character, at offset: Int) -> Bool {
        entries.contains { $0.offset == offset && $0.closing == closing }
    }

    @discardableResult
    public mutating func popTrackedClosing(_ closing: Character, at offset: Int) -> Bool {
        guard let idx = entries.lastIndex(where: { $0.offset == offset && $0.closing == closing }) else {
            return false
        }
        entries.remove(at: idx)
        return true
    }

    public mutating func applyEditShift(at location: Int, deltaUTF16: Int) {
        guard deltaUTF16 != 0 else { return }
        for index in entries.indices.reversed() {
            if deltaUTF16 < 0 {
                let deleteEnd = location - deltaUTF16
                if entries[index].offset >= location && entries[index].offset < deleteEnd {
                    entries.remove(at: index)
                } else if entries[index].offset >= deleteEnd {
                    entries[index].offset += deltaUTF16
                }
            } else if entries[index].offset >= location {
                entries[index].offset += deltaUTF16
            }
        }
    }
}

/// Action returned by `EditorAutoPairing` to be applied to `NSTextView`.
public enum AutoPairingDecision: Equatable, Sendable {
    case replaceText(range: NSRange, replacement: String, newSelection: NSRange)
    case skipOver(newSelection: NSRange)
}

/// Pure Markdown/code auto-pairing engine supporting quotes, backticks, brackets, fenced code blocks, and closing skip-over.
public enum EditorAutoPairing {
    private static let pairMap: [Character: Character] = [
        "`": "`",
        "'": "'",
        "\"": "\"",
        "(": ")",
        "[": "]",
        "{": "}"
    ]

    private static let quoteLikeCharacters: Set<Character> = ["`", "'", "\""]
    private static let closingCharacters: Set<Character> = [")", "]", "}", "`", "'", "\""]

    /// Evaluates a single typed `character` at `selectedRange` in `text`, updating `tracker` when intercepted.
    public static func decisionForInsert(
        character: Character,
        in text: String,
        selectedRange: NSRange,
        tracker: inout AutoPairingTracker
    ) -> AutoPairingDecision? {
        let nsText = text as NSString
        let safeLoc = min(max(0, selectedRange.location), nsText.length)
        let safeLen = min(max(0, selectedRange.length), nsText.length - safeLoc)
        let clampedSelection = NSRange(location: safeLoc, length: safeLen)

        // 1. Wrap non-empty selection with an opening delimiter
        if clampedSelection.length > 0, let closing = pairMap[character] {
            let selectedText = nsText.substring(with: clampedSelection)
            let wrapped = "\(character)\(selectedText)\(closing)"
            let selectedLength = (selectedText as NSString).length
            let nextSelection = NSRange(location: clampedSelection.location + 1, length: selectedLength)
            tracker.applyEditShift(at: NSMaxRange(clampedSelection), deltaUTF16: 2)
            tracker.recordAutoInserted(closing: closing, at: clampedSelection.location + 1 + selectedLength)
            return .replaceText(range: clampedSelection, replacement: wrapped, newSelection: nextSelection)
        }

        guard clampedSelection.length == 0 else {
            return nil
        }

        let caret = clampedSelection.location

        // 2. Skip-over a tracked auto-inserted closing delimiter when typing it right before that delimiter
        if closingCharacters.contains(character),
           caret < nsText.length,
           let nextChar = characterAtUTF16Offset(caret, in: nsText),
           nextChar == character,
           tracker.popTrackedClosing(character, at: caret) {
            return .skipOver(newSelection: NSRange(location: caret + 1, length: 0))
        }

        // 3. 3-backtick fenced code block expansion when typing the 3rd backtick at line start (and not closing an open fence)
        if character == "`",
           let fenceIndent = pendingThirdBacktickIndent(in: nsText, caret: caret) {
            if hasUnclosedBacktickFenceAbove(lineAtCaret: caret, in: nsText) {
                return nil
            }
            let expansion = "`\n\(fenceIndent)```"
            tracker.applyEditShift(at: caret, deltaUTF16: (expansion as NSString).length)
            return .replaceText(
                range: NSRange(location: caret, length: 0),
                replacement: expansion,
                newSelection: NSRange(location: caret + 1, length: 0)
            )
        }

        // 4. Auto-pair opening delimiters
        guard let closing = pairMap[character] else {
            return nil
        }

        let prevChar = caret > 0 ? characterBeforeUTF16Offset(caret, in: nsText) : nil
        let nextChar = caret < nsText.length ? characterAtUTF16Offset(caret, in: nsText) : nil

        if quoteLikeCharacters.contains(character) {
            if let prevChar, isWordCharacter(prevChar) || prevChar == character {
                return nil
            }
            if let nextChar, isWordCharacter(nextChar) || nextChar == character {
                return nil
            }
        } else {
            // Brackets `(`, `[`, `{`: avoid auto-pairing right before a word character (e.g. inserting `(` before `foo`)
            if let nextChar, isWordCharacter(nextChar) {
                return nil
            }
        }

        let pairString = "\(character)\(closing)"
        tracker.applyEditShift(at: caret, deltaUTF16: 2)
        tracker.recordAutoInserted(closing: closing, at: caret + 1)
        return .replaceText(
            range: NSRange(location: caret, length: 0),
            replacement: pairString,
            newSelection: NSRange(location: caret + 1, length: 0)
        )
    }

    /// Evaluates `deleteBackward` inside an empty auto-paired delimiter pair, deleting both characters together.
    public static func decisionForDeleteBackward(
        in text: String,
        selectedRange: NSRange,
        tracker: inout AutoPairingTracker
    ) -> AutoPairingDecision? {
        guard selectedRange.length == 0, selectedRange.location > 0 else {
            return nil
        }
        let nsText = text as NSString
        let caret = selectedRange.location
        guard caret < nsText.length,
              let opening = characterBeforeUTF16Offset(caret, in: nsText),
              let closing = characterAtUTF16Offset(caret, in: nsText),
              pairMap[opening] == closing,
              tracker.popTrackedClosing(closing, at: caret) else {
            return nil
        }

        let deleteRange = NSRange(location: caret - 1, length: 2)
        tracker.applyEditShift(at: caret + 1, deltaUTF16: -2)
        return .replaceText(
            range: deleteRange,
            replacement: "",
            newSelection: NSRange(location: caret - 1, length: 0)
        )
    }

    private static func pendingThirdBacktickIndent(in nsText: NSString, caret: Int) -> String? {
        var lineStart = 0
        var lineEnd = 0
        var contentsEnd = 0
        nsText.getLineStart(&lineStart, end: &lineEnd, contentsEnd: &contentsEnd, for: NSRange(location: caret, length: 0))
        guard caret >= lineStart, caret <= contentsEnd else { return nil }

        let prefix = nsText.substring(with: NSRange(location: lineStart, length: caret - lineStart))
        let suffix = nsText.substring(with: NSRange(location: caret, length: contentsEnd - caret))
        guard suffix.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }

        var indent = ""
        var rest = Substring(prefix)
        while let first = rest.first, first == " " || first == "\t" {
            indent.append(first)
            rest = rest.dropFirst()
        }
        guard rest == "``" else { return nil }
        return indent
    }

    private static func hasUnclosedBacktickFenceAbove(lineAtCaret caret: Int, in nsText: NSString) -> Bool {
        var lineStart = 0
        nsText.getLineStart(&lineStart, end: nil, contentsEnd: nil, for: NSRange(location: caret, length: 0))
        guard lineStart > 0 else { return false }

        let textAbove = nsText.substring(to: lineStart)
        let parsed = MarkdownNoteParser.parse(textAbove)
        guard let lastBlock = parsed.fencedCodeBlocks.last else { return false }
        return lastBlock.closeFenceRange == nil
    }

    private static func characterAtUTF16Offset(_ offset: Int, in nsText: NSString) -> Character? {
        guard offset >= 0, offset < nsText.length else { return nil }
        let range = nsText.rangeOfComposedCharacterSequence(at: offset)
        guard range.location == offset, NSMaxRange(range) <= nsText.length else { return nil }
        let substr = nsText.substring(with: range)
        return substr.count == 1 ? substr.first : nil
    }

    private static func characterBeforeUTF16Offset(_ offset: Int, in nsText: NSString) -> Character? {
        guard offset > 0, offset <= nsText.length else { return nil }
        let range = nsText.rangeOfComposedCharacterSequence(at: offset - 1)
        guard NSMaxRange(range) == offset else { return nil }
        let substr = nsText.substring(with: range)
        return substr.count == 1 ? substr.first : nil
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.unicodeScalars.contains { scalar in
            CharacterSet.alphanumerics.contains(scalar) || scalar == "_"
        }
    }
}
