import AppKit
import Foundation

/// Token categories highlighted inside fenced code blocks.
public enum SyntaxTokenKind: Equatable, Sendable {
    case keyword
    case type
    case string
    case comment
    case number
    case function
    case attribute
    case property
    case operatorToken
}

/// A highlighted token in UTF-16 `NSTextStorage` coordinates.
public struct SyntaxToken: Equatable, Sendable {
    public let kind: SyntaxTokenKind
    public let range: NSRange

    public init(kind: SyntaxTokenKind, range: NSRange) {
        self.kind = kind
        self.range = range
    }
}

/// Normalized language identifier derived from a fenced code block's info string.
public enum CodeSyntaxLanguage: Equatable, Sendable {
    case swift
    case javascript
    case typescript
    case python
    case json
    case bash
    case rust
    case go
    case cFamily
    case java
    case kotlin
    case html
    case css
    case sql
    case yaml
    case ruby
    case generic

    public static func from(infoString: String?) -> CodeSyntaxLanguage {
        guard let raw = infoString?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return .generic
        }
        let token = raw.split(whereSeparator: \.isWhitespace).first?.lowercased() ?? ""
        switch token {
        case "swift":
            return .swift
        case "js", "jsx", "javascript", "mjs", "cjs":
            return .javascript
        case "ts", "tsx", "typescript":
            return .typescript
        case "py", "python", "python3":
            return .python
        case "json", "jsonc", "json5":
            return .json
        case "sh", "bash", "zsh", "shell":
            return .bash
        case "rs", "rust":
            return .rust
        case "go", "golang":
            return .go
        case "c", "h", "cpp", "cc", "cxx", "c++", "hpp", "m", "mm", "objc":
            return .cFamily
        case "java":
            return .java
        case "kt", "kts", "kotlin":
            return .kotlin
        case "html", "htm", "xml", "svg":
            return .html
        case "css", "scss", "less":
            return .css
        case "sql", "sqlite", "postgres", "postgresql", "mysql":
            return .sql
        case "yaml", "yml":
            return .yaml
        case "rb", "ruby":
            return .ruby
        default:
            return .generic
        }
    }
}

/// Pure-Swift syntax tokenizer for fenced code blocks (UTF-16 coordinates, zero external dependencies).
public enum CodeSyntaxHighlighter {
    private struct ScanState {
        var blockCommentDepth = 0
        var isHTMLComment = false
        var tripleQuoteChar: UInt16?
    }

    /// Tokenizes every content line of `block` in `text`, preserving multi-line string/comment state across lines.
    public static func highlight(text: String, block: ParsedMarkdownNote.FencedCodeBlock) -> [SyntaxToken] {
        guard !block.contentLineRanges.isEmpty else { return [] }
        let language = CodeSyntaxLanguage.from(infoString: block.language)
        let utf16 = Array(text.utf16)
        let nsText = text as NSString

        var state = ScanState()
        var tokens: [SyntaxToken] = []
        for lineRange in block.contentLineRanges {
            let lineTokens = tokenizeLine(
                in: utf16,
                nsText: nsText,
                lineRange: lineRange,
                language: language,
                state: &state
            )
            tokens.append(contentsOf: lineTokens)
        }
        return tokens
    }

    public static func color(for kind: SyntaxTokenKind, in palette: ThemePalette) -> NSColor {
        switch kind {
        case .keyword:
            return palette.syntax.keyword
        case .type:
            return palette.syntax.type
        case .string:
            return palette.syntax.string
        case .comment:
            return palette.syntax.comment
        case .number:
            return palette.syntax.number
        case .function:
            return palette.syntax.function
        case .attribute:
            return palette.syntax.attribute
        case .property:
            return palette.syntax.property
        case .operatorToken:
            return palette.syntax.operatorToken
        }
    }

    private static func tokenizeLine(
        in utf16: [UInt16],
        nsText: NSString,
        lineRange: NSRange,
        language: CodeSyntaxLanguage,
        state: inout ScanState
    ) -> [SyntaxToken] {
        let start = lineRange.location
        let end = NSMaxRange(lineRange)
        guard start < end, end <= utf16.count else { return [] }

        let profile = LanguageProfile.forLanguage(language)
        var tokens: [SyntaxToken] = []
        var idx = start
        var previousNonSpaceChar: UInt16 = 0

        while idx < end {
            // Continue active multi-line block comment
            if state.blockCommentDepth > 0 {
                let tokenStart = idx
                while idx < end {
                    if state.isHTMLComment {
                        if matches(utf16, at: idx, end: end, sequence: [0x2D, 0x2D, 0x3E]) { // -->
                            idx += 3
                            state.blockCommentDepth = 0
                            state.isHTMLComment = false
                            break
                        }
                        idx += 1
                    } else {
                        if profile.nestedBlockComments && matches(utf16, at: idx, end: end, sequence: [0x2F, 0x2A]) { // /*
                            state.blockCommentDepth += 1
                            idx += 2
                        } else if matches(utf16, at: idx, end: end, sequence: [0x2A, 0x2F]) { // */
                            state.blockCommentDepth -= 1
                            idx += 2
                            if state.blockCommentDepth == 0 {
                                break
                            }
                        } else {
                            idx += 1
                        }
                    }
                }
                tokens.append(SyntaxToken(kind: .comment, range: NSRange(location: tokenStart, length: idx - tokenStart)))
                continue
            }

            // Continue active multi-line triple-quoted string
            if let quote = state.tripleQuoteChar {
                let tokenStart = idx
                var escaped = false
                while idx < end {
                    let ch = utf16[idx]
                    if escaped {
                        escaped = false
                        idx += 1
                        continue
                    }
                    if ch == 0x5C { // \
                        escaped = true
                        idx += 1
                        continue
                    }
                    if ch == quote, idx + 2 < end, utf16[idx + 1] == quote, utf16[idx + 2] == quote {
                        idx += 3
                        state.tripleQuoteChar = nil
                        break
                    }
                    idx += 1
                }
                tokens.append(SyntaxToken(kind: .string, range: NSRange(location: tokenStart, length: idx - tokenStart)))
                continue
            }

            let ch = utf16[idx]
            if isWhitespace(ch) {
                idx += 1
                continue
            }

            // HTML / XML tag & comment handling
            if language == .html, matches(utf16, at: idx, end: end, sequence: [0x3C, 0x21, 0x2D, 0x2D]) { // <!--
                let tokenStart = idx
                idx += 4
                state.blockCommentDepth = 1
                state.isHTMLComment = true
                while idx < end {
                    if matches(utf16, at: idx, end: end, sequence: [0x2D, 0x2D, 0x3E]) {
                        idx += 3
                        state.blockCommentDepth = 0
                        state.isHTMLComment = false
                        break
                    }
                    idx += 1
                }
                tokens.append(SyntaxToken(kind: .comment, range: NSRange(location: tokenStart, length: idx - tokenStart)))
                continue
            }

            // Line comments
            if profile.hasSlashSlashComment && matches(utf16, at: idx, end: end, sequence: [0x2F, 0x2F]) {
                tokens.append(SyntaxToken(kind: .comment, range: NSRange(location: idx, length: end - idx)))
                break
            }
            if profile.hasHashComment && ch == 0x23 {
                tokens.append(SyntaxToken(kind: .comment, range: NSRange(location: idx, length: end - idx)))
                break
            }
            if profile.hasDoubleDashComment && matches(utf16, at: idx, end: end, sequence: [0x2D, 0x2D]) {
                tokens.append(SyntaxToken(kind: .comment, range: NSRange(location: idx, length: end - idx)))
                break
            }

            // Block comment start /*
            if profile.hasSlashStarComment && matches(utf16, at: idx, end: end, sequence: [0x2F, 0x2A]) {
                let tokenStart = idx
                idx += 2
                state.blockCommentDepth = 1
                state.isHTMLComment = false
                while idx < end {
                    if profile.nestedBlockComments && matches(utf16, at: idx, end: end, sequence: [0x2F, 0x2A]) {
                        state.blockCommentDepth += 1
                        idx += 2
                    } else if matches(utf16, at: idx, end: end, sequence: [0x2A, 0x2F]) {
                        state.blockCommentDepth -= 1
                        idx += 2
                        if state.blockCommentDepth == 0 {
                            break
                        }
                    } else {
                        idx += 1
                    }
                }
                tokens.append(SyntaxToken(kind: .comment, range: NSRange(location: tokenStart, length: idx - tokenStart)))
                continue
            }

            // Attributes / Decorators / Preprocessor directives
            if ch == 0x40, idx + 1 < end, isIdentifierStart(utf16[idx + 1]) { // @attr
                let tokenStart = idx
                idx += 2
                while idx < end, isIdentifierContinue(utf16[idx]) {
                    idx += 1
                }
                tokens.append(SyntaxToken(kind: .attribute, range: NSRange(location: tokenStart, length: idx - tokenStart)))
                previousNonSpaceChar = 0
                continue
            }
            if profile.hasHashDirective && ch == 0x23, idx + 1 < end, isIdentifierStart(utf16[idx + 1]) { // #if, #include
                let tokenStart = idx
                idx += 2
                while idx < end, isIdentifierContinue(utf16[idx]) {
                    idx += 1
                }
                tokens.append(SyntaxToken(kind: .attribute, range: NSRange(location: tokenStart, length: idx - tokenStart)))
                previousNonSpaceChar = 0
                continue
            }

            // Triple-quoted strings (""" or ''')
            if profile.supportsTripleQuotes,
               (ch == 0x22 || ch == 0x27),
               idx + 2 < end,
               utf16[idx + 1] == ch,
               utf16[idx + 2] == ch {
                let tokenStart = idx
                idx += 3
                var escaped = false
                var closed = false
                while idx < end {
                    let cur = utf16[idx]
                    if escaped {
                        escaped = false
                        idx += 1
                        continue
                    }
                    if cur == 0x5C {
                        escaped = true
                        idx += 1
                        continue
                    }
                    if cur == ch, idx + 2 < end, utf16[idx + 1] == ch, utf16[idx + 2] == ch {
                        idx += 3
                        closed = true
                        break
                    }
                    idx += 1
                }
                if !closed {
                    state.tripleQuoteChar = ch
                }
                tokens.append(SyntaxToken(kind: .string, range: NSRange(location: tokenStart, length: idx - tokenStart)))
                previousNonSpaceChar = ch
                continue
            }

            // Single-line strings: ", ', or ` (template literal)
            if ch == 0x22 || ch == 0x27 || (profile.supportsBacktickStrings && ch == 0x60) {
                let tokenStart = idx
                idx += 1
                var escaped = false
                while idx < end {
                    let cur = utf16[idx]
                    if escaped {
                        escaped = false
                        idx += 1
                        continue
                    }
                    if cur == 0x5C {
                        escaped = true
                        idx += 1
                        continue
                    }
                    if cur == ch {
                        idx += 1
                        break
                    }
                    idx += 1
                }
                let range = NSRange(location: tokenStart, length: idx - tokenStart)
                // JSON / JS object keys: "key": ...
                let isKey = (language == .json || language == .javascript || language == .typescript)
                    && nextNonWhitespaceChar(in: utf16, from: idx, end: end) == 0x3A // :
                tokens.append(SyntaxToken(kind: isKey ? .property : .string, range: range))
                previousNonSpaceChar = ch
                continue
            }

            // Numeric literals
            if isDigit(ch) && !isIdentifierContinue(previousNonSpaceChar) {
                let tokenStart = idx
                idx += 1
                while idx < end, isNumberPart(utf16[idx]) {
                    idx += 1
                }
                tokens.append(SyntaxToken(kind: .number, range: NSRange(location: tokenStart, length: idx - tokenStart)))
                previousNonSpaceChar = 0x30
                continue
            }

            // YAML key: value
            if language == .yaml,
               isIdentifierStart(ch),
               previousNonSpaceChar == 0 || previousNonSpaceChar == 0x2D { // start of line or after `-`
                let tokenStart = idx
                var probe = idx + 1
                while probe < end, isIdentifierContinue(utf16[probe]) || utf16[probe] == 0x2D {
                    probe += 1
                }
                if probe < end, utf16[probe] == 0x3A { // :
                    tokens.append(SyntaxToken(kind: .property, range: NSRange(location: tokenStart, length: probe - tokenStart)))
                    idx = probe
                    previousNonSpaceChar = 0x3A
                    continue
                }
            }

            // Identifiers, keywords, types, functions, properties
            if isIdentifierStart(ch) {
                let tokenStart = idx
                idx += 1
                while idx < end, isIdentifierContinue(utf16[idx]) {
                    idx += 1
                }
                let range = NSRange(location: tokenStart, length: idx - tokenStart)
                let word = nsText.substring(with: range)
                let lookupWord = profile.caseInsensitiveKeywords ? word.uppercased() : word

                if profile.keywords.contains(lookupWord) {
                    tokens.append(SyntaxToken(kind: .keyword, range: range))
                } else if profile.builtinTypes.contains(word) || (profile.pascalCaseAsType && isPascalCase(word)) {
                    tokens.append(SyntaxToken(kind: .type, range: range))
                } else if nextNonWhitespaceChar(in: utf16, from: idx, end: end) == 0x28 { // (
                    tokens.append(SyntaxToken(kind: .function, range: range))
                } else if previousNonSpaceChar == 0x2E { // after '.'
                    tokens.append(SyntaxToken(kind: .property, range: range))
                } else if (language == .javascript || language == .typescript || language == .css),
                          nextNonWhitespaceChar(in: utf16, from: idx, end: end) == 0x3A { // key:
                    tokens.append(SyntaxToken(kind: .property, range: range))
                } else if language == .html, previousNonSpaceChar == 0x3C || previousNonSpaceChar == 0x2F { // <tag or </tag
                    tokens.append(SyntaxToken(kind: .keyword, range: range))
                }

                previousNonSpaceChar = utf16[idx - 1]
                continue
            }

            // Operators
            if isOperatorChar(ch) {
                let tokenStart = idx
                idx += 1
                while idx < end, isOperatorChar(utf16[idx]), idx - tokenStart < 3 {
                    idx += 1
                }
                tokens.append(SyntaxToken(kind: .operatorToken, range: NSRange(location: tokenStart, length: idx - tokenStart)))
                previousNonSpaceChar = utf16[idx - 1]
                continue
            }

            previousNonSpaceChar = ch
            idx += 1
        }

        return tokens
    }

    private static func matches(_ utf16: [UInt16], at index: Int, end: Int, sequence: [UInt16]) -> Bool {
        guard index + sequence.count <= end else { return false }
        for offset in 0..<sequence.count where utf16[index + offset] != sequence[offset] {
            return false
        }
        return true
    }

    private static func nextNonWhitespaceChar(in utf16: [UInt16], from index: Int, end: Int) -> UInt16? {
        var i = index
        while i < end {
            if !isWhitespace(utf16[i]) {
                return utf16[i]
            }
            i += 1
        }
        return nil
    }

    private static func isWhitespace(_ ch: UInt16) -> Bool {
        ch == 0x20 || ch == 0x09 || ch == 0x0D || ch == 0x0A
    }

    private static func isDigit(_ ch: UInt16) -> Bool {
        ch >= 0x30 && ch <= 0x39
    }

    private static func isNumberPart(_ ch: UInt16) -> Bool {
        isDigit(ch)
            || (ch >= 0x61 && ch <= 0x66) // a-f
            || (ch >= 0x41 && ch <= 0x46) // A-F
            || ch == 0x78 || ch == 0x58 // x/X
            || ch == 0x62 || ch == 0x42 // b/B
            || ch == 0x6F || ch == 0x4F // o/O
            || ch == 0x2E || ch == 0x5F // . or _
    }

    private static func isIdentifierStart(_ ch: UInt16) -> Bool {
        (ch >= 0x41 && ch <= 0x5A)
            || (ch >= 0x61 && ch <= 0x7A)
            || ch == 0x5F
            || ch == 0x24 // $
    }

    private static func isIdentifierContinue(_ ch: UInt16) -> Bool {
        isIdentifierStart(ch) || isDigit(ch)
    }

    private static func isPascalCase(_ word: String) -> Bool {
        guard let first = word.first, first.isUppercase else { return false }
        return word.contains { $0.isLowercase }
    }

    private static func isOperatorChar(_ ch: UInt16) -> Bool {
        switch ch {
        case 0x3D, 0x2B, 0x2D, 0x2A, 0x2F, 0x25, 0x21, 0x3C, 0x3E, 0x26, 0x7C, 0x5E, 0x7E, 0x3F:
            // = + - * / % ! < > & | ^ ~ ?
            return true
        default:
            return false
        }
    }
}

private struct LanguageProfile {
    let keywords: Set<String>
    let builtinTypes: Set<String>
    let hasSlashSlashComment: Bool
    let hasSlashStarComment: Bool
    let nestedBlockComments: Bool
    let hasHashComment: Bool
    let hasDoubleDashComment: Bool
    let hasHashDirective: Bool
    let supportsTripleQuotes: Bool
    let supportsBacktickStrings: Bool
    let pascalCaseAsType: Bool
    let caseInsensitiveKeywords: Bool

    static func forLanguage(_ language: CodeSyntaxLanguage) -> LanguageProfile {
        switch language {
        case .swift:
            return LanguageProfile(
                keywords: [
                    "actor", "as", "associatedtype", "async", "await", "break", "case", "catch", "class",
                    "continue", "default", "defer", "deinit", "do", "else", "enum", "extension", "fallthrough",
                    "false", "fileprivate", "for", "func", "guard", "if", "import", "in", "init", "inout",
                    "internal", "is", "isolated", "let", "mutating", "nil", "nonisolated", "open", "operator",
                    "override", "private", "protocol", "public", "repeat", "required", "rethrows", "return",
                    "self", "Self", "some", "any", "static", "struct", "subscript", "super", "switch",
                    "throw", "throws", "true", "try", "typealias", "var", "where", "while", "weak", "unowned"
                ],
                builtinTypes: [
                    "Bool", "Character", "Data", "Date", "Dictionary", "Double", "Float", "Int", "Int8", "Int16",
                    "Int32", "Int64", "NSAttributedString", "NSColor", "NSFont", "NSImage", "NSObject", "NSRange",
                    "NSString", "NSTextStorage", "NSTextView", "NSView", "Optional", "Result", "Set", "String",
                    "Task", "UInt", "UInt8", "UInt16", "UInt32", "UInt64", "URL", "UUID", "Void", "CGFloat", "CGRect"
                ],
                hasSlashSlashComment: true,
                hasSlashStarComment: true,
                nestedBlockComments: true,
                hasHashComment: false,
                hasDoubleDashComment: false,
                hasHashDirective: true,
                supportsTripleQuotes: true,
                supportsBacktickStrings: false,
                pascalCaseAsType: true,
                caseInsensitiveKeywords: false
            )
        case .javascript, .typescript:
            return LanguageProfile(
                keywords: [
                    "as", "async", "await", "break", "case", "catch", "class", "const", "continue", "debugger",
                    "default", "delete", "do", "else", "enum", "export", "extends", "false", "finally", "for",
                    "from", "function", "if", "implements", "import", "in", "instanceof", "interface", "let",
                    "new", "null", "of", "package", "private", "protected", "public", "readonly", "return",
                    "static", "super", "switch", "this", "throw", "true", "try", "type", "typeof", "undefined",
                    "var", "void", "while", "with", "yield", "keyof", "infer", "satisfies"
                ],
                builtinTypes: [
                    "Array", "boolean", "Boolean", "Date", "Error", "Map", "never", "number", "Number", "Object",
                    "Promise", "Record", "RegExp", "Set", "string", "String", "Symbol", "unknown", "any", "void"
                ],
                hasSlashSlashComment: true,
                hasSlashStarComment: true,
                nestedBlockComments: false,
                hasHashComment: false,
                hasDoubleDashComment: false,
                hasHashDirective: false,
                supportsTripleQuotes: false,
                supportsBacktickStrings: true,
                pascalCaseAsType: true,
                caseInsensitiveKeywords: false
            )
        case .python:
            return LanguageProfile(
                keywords: [
                    "and", "as", "assert", "async", "await", "break", "class", "continue", "def", "del", "elif",
                    "else", "except", "False", "finally", "for", "from", "global", "if", "import", "in", "is",
                    "lambda", "match", "case", "None", "nonlocal", "not", "or", "pass", "raise", "return",
                    "True", "try", "while", "with", "yield", "self"
                ],
                builtinTypes: ["bool", "bytes", "dict", "float", "frozenset", "int", "list", "object", "set", "str", "tuple"],
                hasSlashSlashComment: false,
                hasSlashStarComment: false,
                nestedBlockComments: false,
                hasHashComment: true,
                hasDoubleDashComment: false,
                hasHashDirective: false,
                supportsTripleQuotes: true,
                supportsBacktickStrings: false,
                pascalCaseAsType: true,
                caseInsensitiveKeywords: false
            )
        case .json:
            return LanguageProfile(
                keywords: ["true", "false", "null"],
                builtinTypes: [],
                hasSlashSlashComment: true,
                hasSlashStarComment: true,
                nestedBlockComments: false,
                hasHashComment: false,
                hasDoubleDashComment: false,
                hasHashDirective: false,
                supportsTripleQuotes: false,
                supportsBacktickStrings: false,
                pascalCaseAsType: false,
                caseInsensitiveKeywords: false
            )
        case .bash:
            return LanguageProfile(
                keywords: [
                    "case", "do", "done", "elif", "else", "esac", "export", "fi", "for", "function",
                    "if", "in", "local", "readonly", "return", "select", "then", "until", "while",
                    "true", "false", "echo", "exit", "source"
                ],
                builtinTypes: [],
                hasSlashSlashComment: false,
                hasSlashStarComment: false,
                nestedBlockComments: false,
                hasHashComment: true,
                hasDoubleDashComment: false,
                hasHashDirective: false,
                supportsTripleQuotes: false,
                supportsBacktickStrings: true,
                pascalCaseAsType: false,
                caseInsensitiveKeywords: false
            )
        case .rust:
            return LanguageProfile(
                keywords: [
                    "as", "async", "await", "break", "const", "continue", "crate", "dyn", "else", "enum",
                    "extern", "false", "fn", "for", "if", "impl", "in", "let", "loop", "match", "mod",
                    "move", "mut", "pub", "ref", "return", "self", "Self", "static", "struct", "super",
                    "trait", "true", "type", "unsafe", "use", "where", "while"
                ],
                builtinTypes: [
                    "bool", "char", "f32", "f64", "i8", "i16", "i32", "i64", "i128", "isize",
                    "Option", "Result", "String", "str", "u8", "u16", "u32", "u64", "u128", "usize", "Vec"
                ],
                hasSlashSlashComment: true,
                hasSlashStarComment: true,
                nestedBlockComments: true,
                hasHashComment: false,
                hasDoubleDashComment: false,
                hasHashDirective: false,
                supportsTripleQuotes: false,
                supportsBacktickStrings: false,
                pascalCaseAsType: true,
                caseInsensitiveKeywords: false
            )
        case .go:
            return LanguageProfile(
                keywords: [
                    "break", "case", "chan", "const", "continue", "default", "defer", "else", "fallthrough",
                    "false", "for", "func", "go", "goto", "if", "import", "interface", "map", "nil",
                    "package", "range", "return", "select", "struct", "switch", "true", "type", "var"
                ],
                builtinTypes: [
                    "any", "bool", "byte", "comparable", "error", "float32", "float64",
                    "int", "int8", "int16", "int32", "int64", "rune", "string", "uint", "uint8", "uint16", "uint32", "uint64"
                ],
                hasSlashSlashComment: true,
                hasSlashStarComment: true,
                nestedBlockComments: false,
                hasHashComment: false,
                hasDoubleDashComment: false,
                hasHashDirective: false,
                supportsTripleQuotes: false,
                supportsBacktickStrings: true,
                pascalCaseAsType: true,
                caseInsensitiveKeywords: false
            )
        case .cFamily, .java, .kotlin:
            return LanguageProfile(
                keywords: [
                    "abstract", "auto", "break", "case", "catch", "class", "const", "continue", "data",
                    "default", "do", "else", "enum", "extends", "false", "final", "finally", "for", "fun",
                    "if", "implements", "import", "in", "interface", "is", "new", "nil", "null", "object",
                    "override", "package", "private", "protected", "public", "return", "sealed", "sizeof",
                    "static", "struct", "super", "switch", "this", "throw", "throws", "true", "try",
                    "typedef", "val", "var", "void", "volatile", "when", "while"
                ],
                builtinTypes: [
                    "bool", "boolean", "byte", "char", "double", "float", "int", "Int", "long", "Long",
                    "NSString", "NSObject", "Object", "short", "size_t", "String", "uint32_t", "uint64_t"
                ],
                hasSlashSlashComment: true,
                hasSlashStarComment: true,
                nestedBlockComments: false,
                hasHashComment: false,
                hasDoubleDashComment: false,
                hasHashDirective: language == .cFamily,
                supportsTripleQuotes: language == .kotlin || language == .java,
                supportsBacktickStrings: false,
                pascalCaseAsType: true,
                caseInsensitiveKeywords: false
            )
        case .sql:
            return LanguageProfile(
                keywords: [
                    "ADD", "ALL", "ALTER", "AND", "AS", "ASC", "BETWEEN", "BY", "CASE", "CREATE", "DELETE",
                    "DESC", "DISTINCT", "DROP", "ELSE", "END", "EXISTS", "FALSE", "FROM", "GROUP", "HAVING",
                    "IN", "INDEX", "INNER", "INSERT", "INTO", "IS", "JOIN", "KEY", "LEFT", "LIKE", "LIMIT",
                    "NOT", "NULL", "ON", "OR", "ORDER", "OUTER", "PRIMARY", "RIGHT", "SELECT", "SET",
                    "TABLE", "THEN", "TRUE", "UNION", "UPDATE", "VALUES", "WHEN", "WHERE"
                ],
                builtinTypes: ["BIGINT", "BOOLEAN", "DATE", "INTEGER", "INT", "JSONB", "TEXT", "TIMESTAMP", "VARCHAR"],
                hasSlashSlashComment: false,
                hasSlashStarComment: true,
                nestedBlockComments: false,
                hasHashComment: false,
                hasDoubleDashComment: true,
                hasHashDirective: false,
                supportsTripleQuotes: false,
                supportsBacktickStrings: true,
                pascalCaseAsType: false,
                caseInsensitiveKeywords: true
            )
        case .yaml:
            return LanguageProfile(
                keywords: ["true", "false", "null", "yes", "no"],
                builtinTypes: [],
                hasSlashSlashComment: false,
                hasSlashStarComment: false,
                nestedBlockComments: false,
                hasHashComment: true,
                hasDoubleDashComment: false,
                hasHashDirective: false,
                supportsTripleQuotes: false,
                supportsBacktickStrings: false,
                pascalCaseAsType: false,
                caseInsensitiveKeywords: false
            )
        case .ruby:
            return LanguageProfile(
                keywords: [
                    "alias", "and", "begin", "break", "case", "class", "def", "do", "else", "elsif",
                    "end", "ensure", "false", "for", "if", "in", "module", "next", "nil", "not", "or",
                    "redo", "rescue", "retry", "return", "self", "super", "then", "true", "undef",
                    "unless", "until", "when", "while", "yield"
                ],
                builtinTypes: [],
                hasSlashSlashComment: false,
                hasSlashStarComment: false,
                nestedBlockComments: false,
                hasHashComment: true,
                hasDoubleDashComment: false,
                hasHashDirective: false,
                supportsTripleQuotes: false,
                supportsBacktickStrings: true,
                pascalCaseAsType: true,
                caseInsensitiveKeywords: false
            )
        case .html:
            return LanguageProfile(
                keywords: [],
                builtinTypes: [],
                hasSlashSlashComment: false,
                hasSlashStarComment: false,
                nestedBlockComments: false,
                hasHashComment: false,
                hasDoubleDashComment: false,
                hasHashDirective: false,
                supportsTripleQuotes: false,
                supportsBacktickStrings: false,
                pascalCaseAsType: false,
                caseInsensitiveKeywords: false
            )
        case .css:
            return LanguageProfile(
                keywords: ["important", "from", "to", "and", "or", "not"],
                builtinTypes: [],
                hasSlashSlashComment: true,
                hasSlashStarComment: true,
                nestedBlockComments: false,
                hasHashComment: false,
                hasDoubleDashComment: false,
                hasHashDirective: false,
                supportsTripleQuotes: false,
                supportsBacktickStrings: false,
                pascalCaseAsType: false,
                caseInsensitiveKeywords: false
            )
        case .generic:
            return LanguageProfile(
                keywords: [
                    "break", "case", "catch", "class", "const", "continue", "default", "do", "else",
                    "enum", "export", "false", "fn", "for", "func", "function", "if", "import", "in",
                    "let", "match", "nil", "null", "private", "public", "return", "struct", "switch",
                    "throw", "true", "try", "type", "var", "while"
                ],
                builtinTypes: ["Bool", "Int", "String", "Array", "Map", "Set", "Result", "Option"],
                hasSlashSlashComment: true,
                hasSlashStarComment: true,
                nestedBlockComments: false,
                hasHashComment: true,
                hasDoubleDashComment: false,
                hasHashDirective: false,
                supportsTripleQuotes: false,
                supportsBacktickStrings: true,
                pascalCaseAsType: true,
                caseInsensitiveKeywords: false
            )
        }
    }
}
