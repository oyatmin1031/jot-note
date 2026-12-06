import Foundation

/// Shared fenced-code and inline-code exclusion helpers for Markdown live-preview parsers.
public enum MarkdownCodeExclusion {
    /// Returns all UTF-16 `fullRange` values for inline code spans in `note`.
    public static func inlineCodeRanges(in note: ParsedMarkdownNote) -> [NSRange] {
        note.inlineSpans
            .filter { $0.kind == .inlineCode }
            .map(\.fullRange)
    }

    /// Returns all UTF-16 `fullRange` values for fenced code blocks in `note`.
    public static func fencedCodeRanges(in note: ParsedMarkdownNote) -> [NSRange] {
        note.fencedCodeBlocks.map(\.fullRange)
    }

    /// Returns line-start UTF-16 offsets for every line inside fenced code blocks in `note`.
    public static func fencedLineStarts(in note: ParsedMarkdownNote) -> Set<Int> {
        var starts = Set<Int>()
        for block in note.fencedCodeBlocks {
            starts.insert(block.openFenceRange.location)
            if let close = block.closeFenceRange {
                starts.insert(close.location)
            }
            for content in block.contentLineRanges {
                starts.insert(content.location)
            }
        }
        return starts
    }

    /// If `index` lies inside any range in `excluded`, returns the offset immediately after that range.
    public static func skipEndIfExcluded(at index: Int, excluded: [NSRange]) -> Int? {
        for range in excluded where NSLocationInRange(index, range) {
            return NSMaxRange(range)
        }
        return nil
    }

    /// Returns `true` if `index` lies inside any range in `ranges`.
    public static func isIndex(_ index: Int, insideAny ranges: [NSRange]) -> Bool {
        ranges.contains { NSLocationInRange(index, $0) }
    }

    /// Returns `true` if `target` intersects or starts inside any range in `ranges`.
    public static func overlapsAny(_ target: NSRange, in ranges: [NSRange]) -> Bool {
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
}
