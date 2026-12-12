import Foundation

/// A Note's headings in order, for jumping between them.
public struct HeadingOutline: Equatable, Sendable {
    public struct Item: Equatable, Sendable {
        public let level: Int
        /// Heading text without Markdown syntax.
        public let title: String
        /// UTF-16 range of the heading's line, without its line break.
        public let lineRange: NSRange
    }

    public let items: [Item]

    public init(text: String) {
        let nsText = text as NSString
        items = MarkdownNoteParser.parse(text).headings.compactMap { heading in
            let title = NoteFilenameDeriver.stripInlineMarkdown(from: nsText.substring(with: heading.contentRange))
                .trimmingCharacters(in: .whitespaces)
            guard !title.isEmpty else { return nil }
            return Item(level: heading.level, title: title, lineRange: heading.lineRange)
        }
    }

    /// The heading whose section holds `location`, or `nil` above the first heading.
    public func item(at location: Int) -> Item? {
        items.last { $0.lineRange.location <= location }
    }

    /// Items whose title contains `query`, ignoring case; all of them for a blank query.
    public func items(matching query: String) -> [Item] {
        let needle = Self.searchKey(query.trimmingCharacters(in: .whitespaces))
        guard !needle.isEmpty else { return items }
        return items.filter { Self.searchKey($0.title).contains(needle) }
    }

    /// Spells Hangul syllables out letter by letter, so a half-typed syllable still matches: while typing "헤더" the
    /// input passes through "헫", which holds the same letters.
    private static func searchKey(_ text: String) -> String {
        var key = ""
        for scalar in text.lowercased().precomposedStringWithCanonicalMapping.unicodeScalars {
            guard (0xAC00...0xD7A3).contains(scalar.value) else {
                key.unicodeScalars.append(scalar)
                continue
            }
            let index = Int(scalar.value - 0xAC00)
            key += initials[index / 588] + vowels[index % 588 / 28] + finals[index % 28]
        }
        return key
    }

    private static let initials = "ㄱ ㄲ ㄴ ㄷ ㄸ ㄹ ㅁ ㅂ ㅃ ㅅ ㅆ ㅇ ㅈ ㅉ ㅊ ㅋ ㅌ ㅍ ㅎ".components(separatedBy: " ")
    private static let vowels = "ㅏ ㅐ ㅑ ㅒ ㅓ ㅔ ㅕ ㅖ ㅗ ㅗㅏ ㅗㅐ ㅗㅣ ㅛ ㅜ ㅜㅓ ㅜㅔ ㅜㅣ ㅠ ㅡ ㅡㅣ ㅣ".components(separatedBy: " ")
    private static let finals = [""] + "ㄱ ㄲ ㄱㅅ ㄴ ㄴㅈ ㄴㅎ ㄷ ㄹ ㄹㄱ ㄹㅁ ㄹㅂ ㄹㅅ ㄹㅌ ㄹㅍ ㄹㅎ ㅁ ㅂ ㅂㅅ ㅅ ㅆ ㅇ ㅈ ㅊ ㅋ ㅌ ㅍ ㅎ"
        .components(separatedBy: " ")
}
