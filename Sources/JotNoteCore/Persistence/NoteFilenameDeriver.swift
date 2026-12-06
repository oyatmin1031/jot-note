import Foundation

/// Derives a sanitized, cross-platform-safe `.md` filename from the first line of a Note.
public enum NoteFilenameDeriver {
    public static let maxBaseFilenameUTF8Bytes = 80

    private static let fallbackTimestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH-mm-ss"
        return formatter
    }()

    /// Derives the `.md` filename (including `.md` extension) for `text`.
    public static func deriveFilename(from text: String, fallbackDate: Date = Date()) -> String {
        "\(deriveBaseName(from: text, fallbackDate: fallbackDate)).md"
    }

    /// Derives the sanitized base filename (without `.md` extension) for `text` from its first meaningful line.
    ///
    /// Leading YAML frontmatter, fenced code blocks, blank lines, image-only lines and lines with no usable
    /// characters are skipped; with no meaningful line the result is `Untitled YYYY-MM-DD HH-mm-ss`.
    public static func deriveBaseName(from text: String, fallbackDate: Date = Date()) -> String {
        for line in candidateTitleLines(in: text) {
            if let name = cleanedName(fromMarkdownLine: line) {
                return name
            }
        }
        return fallbackBaseName(for: fallbackDate)
    }

    /// Sanitizes a user-typed Note Title into a safe base filename, or `nil` if nothing usable remains.
    public static func sanitizeTitle(_ title: String) -> String? {
        let withoutExtension = title.lowercased().hasSuffix(".md") ? String(title.dropLast(3)) : title
        return finalizeName(sanitizeUnsafeCharacters(in: withoutExtension))
    }

    private static func cleanedName(fromMarkdownLine line: String) -> String? {
        let strippedPrefixes = stripMarkdownPrefixes(from: line)
        let strippedInline = stripInlineMarkdown(from: strippedPrefixes)
        return finalizeName(sanitizeUnsafeCharacters(in: strippedInline))
    }

    private static func finalizeName(_ sanitized: String) -> String? {
        let collapsed = normalizeWhitespace(sanitized)
        let withoutLeadingDots = stripLeadingDotsAndWhitespace(from: collapsed)
        guard hasValidFilenameContent(withoutLeadingDots) else { return nil }
        let truncated = truncateUTF8ScalarSafe(withoutLeadingDots, maxBytes: maxBaseFilenameUTF8Bytes)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return hasValidFilenameContent(truncated) ? truncated : nil
    }

    /// Lines eligible to become the title, in order: frontmatter and fenced code blocks are excluded entirely.
    private static func candidateTitleLines(in text: String) -> [String] {
        let lines = text.components(separatedBy: .newlines)
        var index = 0
        var result: [String] = []

        if let first = lines.first, first.trimmingCharacters(in: .whitespaces) == "---" {
            guard let close = lines.indices.dropFirst().first(where: {
                let trimmed = lines[$0].trimmingCharacters(in: .whitespaces)
                return trimmed == "---" || trimmed == "..."
            }) else {
                return [] // Unclosed frontmatter: nothing after it is a title yet.
            }
            index = close + 1
        }

        while index < lines.count {
            let trimmed = lines[index].trimmingCharacters(in: .whitespaces)
            if let fence = fenceMarker(in: trimmed) {
                index += 1
                while index < lines.count, !lines[index].trimmingCharacters(in: .whitespaces).hasPrefix(fence) {
                    index += 1
                }
                index += 1
                continue
            }
            if !trimmed.isEmpty, !isImageOnly(trimmed) {
                result.append(lines[index])
            }
            index += 1
        }
        return result
    }

    private static func fenceMarker(in trimmedLine: String) -> String? {
        if trimmedLine.hasPrefix("```") { return "```" }
        if trimmedLine.hasPrefix("~~~") { return "~~~" }
        return nil
    }

    private static func isImageOnly(_ trimmedLine: String) -> Bool {
        let withoutImages = replacingRegex(#"!\[[^\]]*\]\([^)]*\)"#, in: trimmedLine, with: "")
        return withoutImages.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Returns the fallback base filename `Untitled YYYY-MM-DD HH-mm-ss` for a given creation date.
    public static func fallbackBaseName(for date: Date) -> String {
        "Untitled \(fallbackTimestampFormatter.string(from: date))"
    }

    private static func stripMarkdownPrefixes(from line: String) -> String {
        var current = line.trimmingCharacters(in: .whitespaces)
        let prefixPatterns = [
            #"^>+[ \t]*"#,
            #"^#{1,6}(?:[ \t]+|$)"#,
            #"^(?:[-*+]|\d+[.)])[ \t]+\[[ xX]\](?:[ \t]+|$)"#,
            #"^[-*+][ \t]+"#,
            #"^\d+[.)][ \t]+"#
        ]

        var didStrip = true
        while didStrip {
            didStrip = false
            current = current.trimmingCharacters(in: .whitespaces)
            for pattern in prefixPatterns {
                if let range = current.range(of: pattern, options: .regularExpression) {
                    current.removeSubrange(range)
                    didStrip = true
                    break
                }
            }
        }
        return current
    }

    private static func stripInlineMarkdown(from line: String) -> String {
        var result = line
        // Images first so leading '!' is consumed with the image syntax.
        result = replacingRegex(#"!\[([^\]]*)\]\([^)]*\)"#, in: result, with: "$1")
        result = replacingRegex(#"\[([^\]]*)\]\([^)]*\)"#, in: result, with: "$1")

        for token in ["**", "__", "~~", "`", "*"] {
            result = result.replacingOccurrences(of: token, with: "")
        }

        // Strip emphasis underscores at outer/word boundaries while preserving snake_case identifiers.
        result = replacingRegex(#"(?<![\p{L}\p{N}])_+"#, in: result, with: "")
        result = replacingRegex(#"_+(?![\p{L}\p{N}])"#, in: result, with: "")
        return result
    }

    private static func sanitizeUnsafeCharacters(in text: String) -> String {
        let spaceReplacedScalars = CharacterSet(charactersIn: "\\*?\"<>|\u{0000}")
            .union(.controlCharacters)
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if scalar == "/" || scalar == ":" {
                scalars.append("-")
            } else if spaceReplacedScalars.contains(scalar) {
                scalars.append(" ")
            } else {
                scalars.append(scalar)
            }
        }
        return String(scalars)
    }

    private static func stripLeadingDotsAndWhitespace(from text: String) -> String {
        var index = text.startIndex
        while index < text.endIndex {
            let ch = text[index]
            if ch == "." || ch.isWhitespace {
                index = text.index(after: index)
            } else {
                break
            }
        }
        return String(text[index...])
    }

    private static func truncateUTF8ScalarSafe(_ text: String, maxBytes: Int) -> String {
        var result = ""
        var byteCount = 0
        for character in text {
            let charBytes = character.utf8.count
            if byteCount + charBytes > maxBytes {
                break
            }
            result.append(character)
            byteCount += charBytes
        }
        return result
    }

    private static func normalizeWhitespace(_ text: String) -> String {
        replacingRegex(#"\s+"#, in: text, with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func hasValidFilenameContent(_ text: String) -> Bool {
        !text.isEmpty && text.unicodeScalars.contains { CharacterSet.alphanumerics.contains($0) }
    }

    private static func replacingRegex(_ pattern: String, in text: String, with template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: template)
    }
}
