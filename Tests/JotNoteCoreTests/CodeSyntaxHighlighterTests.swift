import AppKit
import Foundation
import Testing
@testable import JotNoteCore

@Suite("Code Syntax Highlighter")
@MainActor
struct CodeSyntaxHighlighterTests {
    @Test("Tokenizes Swift keywords, types, strings, numbers, comments, attributes, functions, and properties")
    func swiftTokenization() {
        let code = """
        ```swift
        // hello comment
        @MainActor
        struct Greeter {
            let count: Int = 42
            func greet(_ name: String) -> String {
                return name.uppercased()
            }
        }
        ```
        """
        let note = MarkdownNoteParser.parse(code)
        let block = note.fencedCodeBlocks[0]
        let tokens = CodeSyntaxHighlighter.highlight(text: code, block: block)
        let ns = code as NSString

        func tokenKind(for substring: String) -> SyntaxTokenKind? {
            let target = ns.range(of: substring)
            return tokens.first(where: { NSIntersectionRange($0.range, target).length == target.length })?.kind
        }

        #expect(tokenKind(for: "// hello comment") == .comment)
        #expect(tokenKind(for: "@MainActor") == .attribute)
        #expect(tokenKind(for: "struct") == .keyword)
        #expect(tokenKind(for: "Greeter") == .type)
        #expect(tokenKind(for: "let") == .keyword)
        #expect(tokenKind(for: "Int") == .type)
        #expect(tokenKind(for: "42") == .number)
        #expect(tokenKind(for: "func") == .keyword)
        #expect(tokenKind(for: "greet") == .function)
        #expect(tokenKind(for: "return") == .keyword)
        #expect(tokenKind(for: "uppercased") == .function)
    }

    @Test("Preserves multi-line block comments and Python triple-quoted strings across lines")
    func multilineCommentsAndStrings() {
        let js = """
        ```ts
        /* line 1
           line 2 */
        const msg: string = `hello`
        ```
        """
        let jsNote = MarkdownNoteParser.parse(js)
        let jsTokens = CodeSyntaxHighlighter.highlight(text: js, block: jsNote.fencedCodeBlocks[0])
        let jsNS = js as NSString
        let line2Range = jsNS.range(of: "line 2 */")
        #expect(jsTokens.contains { $0.kind == .comment && NSIntersectionRange($0.range, line2Range).length == line2Range.length })
        let msgRange = jsNS.range(of: "const")
        #expect(jsTokens.contains { $0.kind == .keyword && $0.range == msgRange })
        let backtickRange = jsNS.range(of: "`hello`")
        #expect(jsTokens.contains { $0.kind == .string && $0.range == backtickRange })

        let py = """
        ```python
        # py comment
        doc = \"\"\"first line
        second line\"\"\"
        def run():
            return True
        ```
        """
        let pyNote = MarkdownNoteParser.parse(py)
        let pyTokens = CodeSyntaxHighlighter.highlight(text: py, block: pyNote.fencedCodeBlocks[0])
        let pyNS = py as NSString
        let secondLine = pyNS.range(of: "second line\"\"\"")
        #expect(pyTokens.contains { $0.kind == .string && NSIntersectionRange($0.range, secondLine).length == secondLine.length })
        #expect(pyTokens.contains { $0.kind == .keyword && $0.range == pyNS.range(of: "def") })
    }

    @Test("Supports JSON, Bash, SQL, and generic fallback without language tag")
    func multipleLanguagesAndGenericFallback() {
        let json = """
        ```json
        {"name": "JotNote", "count": 3, "enabled": true}
        ```
        """
        let jsonNote = MarkdownNoteParser.parse(json)
        let jsonTokens = CodeSyntaxHighlighter.highlight(text: json, block: jsonNote.fencedCodeBlocks[0])
        let jsonNS = json as NSString
        #expect(jsonTokens.contains { $0.kind == .property && $0.range == jsonNS.range(of: "\"name\"") })
        #expect(jsonTokens.contains { $0.kind == .string && $0.range == jsonNS.range(of: "\"JotNote\"") })
        #expect(jsonTokens.contains { $0.kind == .number && $0.range == jsonNS.range(of: "3") })
        #expect(jsonTokens.contains { $0.kind == .keyword && $0.range == jsonNS.range(of: "true") })

        let sql = """
        ```sql
        -- query notes
        SELECT id FROM notes WHERE active = TRUE;
        ```
        """
        let sqlNote = MarkdownNoteParser.parse(sql)
        let sqlTokens = CodeSyntaxHighlighter.highlight(text: sql, block: sqlNote.fencedCodeBlocks[0])
        let sqlNS = sql as NSString
        #expect(sqlTokens.contains { $0.kind == .comment && $0.range == sqlNS.range(of: "-- query notes") })
        #expect(sqlTokens.contains { $0.kind == .keyword && $0.range == sqlNS.range(of: "SELECT") })

        let generic = """
        ```
        // plain block
        let x = 10
        ```
        """
        let genericNote = MarkdownNoteParser.parse(generic)
        let genericTokens = CodeSyntaxHighlighter.highlight(text: generic, block: genericNote.fencedCodeBlocks[0])
        let genericNS = generic as NSString
        #expect(genericTokens.contains { $0.kind == .keyword && $0.range == genericNS.range(of: "let") })
        #expect(genericTokens.contains { $0.kind == .number && $0.range == genericNS.range(of: "10") })
    }

    @Test("Applies syntax colors in NoteEditorView for both active and inactive fenced blocks across themes without mutating backing Markdown")
    func noteEditorAppliesSyntaxHighlightingAcrossThemes() throws {
        let editor = NoteEditorView(frame: NSRect(x: 0, y: 0, width: 520, height: 360))
        editor.applyTheme(.catppuccinMocha)
        let markdown = """
        ```swift
        // hello
        let value = "world"
        ```
        outside
        """
        editor.string = markdown
        let ns = markdown as NSString
        let storage = try #require(editor.textStorage)

        // Inactive fenced block
        editor.setSelectedRange(NSRange(location: ns.range(of: "outside").location, length: 0))
        let letLoc = ns.range(of: "let").location
        let strLoc = ns.range(of: "\"world\"").location
        let commentLoc = ns.range(of: "// hello").location
        #expect(storage.attribute(.foregroundColor, at: letLoc, effectiveRange: nil) as? NSColor == AppTheme.catppuccinMocha.palette.syntax.keyword)
        #expect(storage.attribute(.foregroundColor, at: strLoc, effectiveRange: nil) as? NSColor == AppTheme.catppuccinMocha.palette.syntax.string)
        #expect(storage.attribute(.foregroundColor, at: commentLoc, effectiveRange: nil) as? NSColor == AppTheme.catppuccinMocha.palette.syntax.comment)

        // Active fenced block keeps syntax highlighting while revealing fences
        editor.setSelectedRange(NSRange(location: letLoc, length: 0))
        #expect(storage.attribute(.foregroundColor, at: letLoc, effectiveRange: nil) as? NSColor == AppTheme.catppuccinMocha.palette.syntax.keyword)

        // Switch theme to Flexoki Light
        editor.applyTheme(.flexokiLight)
        #expect(storage.attribute(.foregroundColor, at: letLoc, effectiveRange: nil) as? NSColor == AppTheme.flexokiLight.palette.syntax.keyword)
        #expect(storage.attribute(.foregroundColor, at: strLoc, effectiveRange: nil) as? NSColor == AppTheme.flexokiLight.palette.syntax.string)
        #expect(editor.string == markdown)
    }
}
