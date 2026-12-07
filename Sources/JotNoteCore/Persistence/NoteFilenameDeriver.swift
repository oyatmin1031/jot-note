import Foundation

/// A Note Title taken from a Note's opening H1.
public struct NoteHeadingTitle: Equatable {
    /// Sanitized base filename, without `.md`.
    public let baseName: String
    /// UTF-16 range of the H1 line in the Note text, without its line break.
    public let lineRange: NSRange
}

/// Turns an opening H1 or a typed Note Title into a sanitized, cross-platform-safe base filename.
public enum NoteFilenameDeriver {
    /// Leaves room for a collision number and `.md` within the 255-byte filename limit.
    public static let maxBaseFilenameUTF8Bytes = 200

    private static let fallbackTimestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH-mm-ss"
        return formatter
    }()

    /// The title given by the Note's opening H1, or `nil` if the Note does not open with a usable one.
    ///
    /// Leading YAML frontmatter, fenced code blocks, blank lines and image-only lines are skipped.
    public static func headingTitle(in text: String) -> NoteHeadingTitle? {
        guard let (line, range) = firstMeaningfulLine(in: text),
              let marker = line.range(of: #"^ {0,3}#[ \t]+"#, options: .regularExpression) else { return nil }
        let heading = stripInlineMarkdown(from: String(line[marker.upperBound...]))
        return finalizeName(sanitizeUnsafeCharacters(in: heading))
            .map { NoteHeadingTitle(baseName: $0, lineRange: range) }
    }

    /// Sanitizes a user-typed Note Title into a safe base filename, or `nil` if nothing usable remains.
    public static func sanitizeTitle(_ title: String) -> String? {
        let withoutExtension = title.lowercased().hasSuffix(".md") ? String(title.dropLast(3)) : title
        return finalizeName(sanitizeUnsafeCharacters(in: withoutExtension))
    }

    private static func finalizeName(_ sanitized: String) -> String? {
        // Filenames read from disk can hold decomposed Hangul, which takes 2-3 times the bytes.
        let collapsed = normalizeWhitespace(sanitized.precomposedStringWithCanonicalMapping)
        let withoutLeadingDots = stripLeadingDotsAndWhitespace(from: collapsed)
        guard hasValidFilenameContent(withoutLeadingDots) else { return nil }
        let truncated = truncateUTF8ScalarSafe(withoutLeadingDots, maxBytes: maxBaseFilenameUTF8Bytes)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return hasValidFilenameContent(truncated) ? truncated : nil
    }

    private static func firstMeaningfulLine(in text: String) -> (line: String, range: NSRange)? {
        let lines = text.components(separatedBy: .newlines)
        var index = 0

        if let first = lines.first, first.trimmingCharacters(in: .whitespaces) == "---" {
            guard let close = lines.indices.dropFirst().first(where: {
                let trimmed = lines[$0].trimmingCharacters(in: .whitespaces)
                return trimmed == "---" || trimmed == "..."
            }) else {
                return nil // Unclosed frontmatter: nothing after it is a title yet.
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
            } else if !trimmed.isEmpty, !isImageOnly(trimmed) {
                // Every newline character is one UTF-16 unit.
                let location = lines[..<index].reduce(0) { $0 + $1.utf16.count + 1 }
                return (lines[index], NSRange(location: location, length: lines[index].utf16.count))
            }
            index += 1
        }
        return nil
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

    /// Whether `baseName` is a fallback name (possibly numbered), meaning the Note has no title yet.
    public static func isFallbackBaseName(_ baseName: String) -> Bool {
        baseName.range(
            of: #"^Untitled \d{4}-\d{2}-\d{2} \d{2}-\d{2}-\d{2}( \d+)?$"#,
            options: .regularExpression
        ) != nil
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
