import CoreGraphics
import Foundation

public enum MathAccentKind: Equatable, Sendable {
    case hat
    case bar
    case vec
    case tilde
    case dot
    case ddot
}

public indirect enum MathNode: Equatable, Sendable {
    case sequence([MathNode])
    case identifier(String)
    case number(String)
    case symbol(String)
    case largeOperator(String, stackedLimits: Bool)
    case binaryOperator(String)
    case relation(String)
    case punctuation(String)
    case operatorName(String)
    case text(String)
    case group(MathNode)
    case fraction(numerator: MathNode, denominator: MathNode)
    case sqrt(index: MathNode?, radicand: MathNode)
    case script(base: MathNode, sub: MathNode?, sup: MathNode?)
    case accent(kind: MathAccentKind, body: MathNode)
    case delimited(open: String, close: String, body: MathNode)
    case space(CGFloat)
}

public enum MathParseResult: Equatable, Sendable {
    case parsed(MathNode)
    case fallback(rawLatex: String, reason: String)
}

/// Pure-Swift recursive-descent parser for a practical LaTeX mathematical notation subset.
public enum MathExpressionParser {
    private struct ParseError: Error {
        let reason: String
    }

    public static func parse(_ latex: String) -> MathParseResult {
        let trimmed = latex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .fallback(rawLatex: latex, reason: "Empty math expression")
        }

        var parser = Scanner(trimmed)
        do {
            let node = try parser.parseSequence(stopAtRightDelimiter: false, stopAtBrace: false)
            return .parsed(node)
        } catch let error as ParseError {
            return .fallback(rawLatex: latex, reason: error.reason)
        } catch {
            return .fallback(rawLatex: latex, reason: "Invalid LaTeX")
        }
    }

    private struct Scanner {
        private let scalars: [UnicodeScalar]
        private var index: Int = 0

        init(_ source: String) {
            self.scalars = Array(source.unicodeScalars)
        }

        var isAtEnd: Bool {
            index >= scalars.count
        }

        mutating func skipWhitespace() {
            while index < scalars.count, CharacterSet.whitespacesAndNewlines.contains(scalars[index]) {
                index += 1
            }
        }

        mutating func parseSequence(stopAtRightDelimiter: Bool, stopAtBrace: Bool) throws -> MathNode {
            var items: [MathNode] = []
            while true {
                skipWhitespace()
                guard !isAtEnd else {
                    if stopAtBrace {
                        throw ParseError(reason: "Unclosed '{'")
                    }
                    if stopAtRightDelimiter {
                        throw ParseError(reason: "Missing '\\right'")
                    }
                    break
                }

                let ch = scalars[index]
                if ch == "}" {
                    if stopAtBrace {
                        index += 1
                        break
                    }
                    throw ParseError(reason: "Unexpected '}'")
                }

                if peekCommand() == "right" {
                    if stopAtRightDelimiter {
                        break
                    }
                    throw ParseError(reason: "Unexpected '\\right'")
                }

                let atom = try parseAtomWithScripts()
                items.append(atom)
            }

            if items.count == 1 {
                return items[0]
            }
            return .sequence(items)
        }

        private mutating func parseAtomWithScripts() throws -> MathNode {
            skipWhitespace()
            guard !isAtEnd else {
                throw ParseError(reason: "Unexpected end of expression")
            }

            var base: MathNode
            if scalars[index] == "^" || scalars[index] == "_" {
                base = .sequence([])
            } else {
                base = try parseAtom()
            }

            var sub: MathNode?
            var sup: MathNode?

            while true {
                skipWhitespace()
                guard !isAtEnd else { break }
                let ch = scalars[index]
                if ch == "_" {
                    index += 1
                    let scriptNode = try parseRequiredAtom()
                    if sub != nil {
                        base = .script(base: base, sub: sub, sup: sup)
                        sub = scriptNode
                        sup = nil
                    } else {
                        sub = scriptNode
                    }
                } else if ch == "^" {
                    index += 1
                    let scriptNode = try parseRequiredAtom()
                    if sup != nil {
                        base = .script(base: base, sub: sub, sup: sup)
                        sub = nil
                        sup = scriptNode
                    } else {
                        sup = scriptNode
                    }
                } else {
                    break
                }
            }

            if sub != nil || sup != nil {
                return .script(base: base, sub: sub, sup: sup)
            }
            return base
        }

        private mutating func parseRequiredAtom() throws -> MathNode {
            skipWhitespace()
            guard !isAtEnd else {
                throw ParseError(reason: "Missing required argument")
            }
            let ch = scalars[index]
            if ch == "}" || ch == "^" || ch == "_" {
                throw ParseError(reason: "Unexpected token '\(ch)'")
            }
            if peekCommand() == "right" {
                throw ParseError(reason: "Unexpected '\\right'")
            }
            return try parseAtom()
        }

        private mutating func parseAtom() throws -> MathNode {
            skipWhitespace()
            guard !isAtEnd else {
                throw ParseError(reason: "Unexpected end of input")
            }

            let ch = scalars[index]
            if ch == "{" {
                index += 1
                let inner = try parseSequence(stopAtRightDelimiter: false, stopAtBrace: true)
                return .group(inner)
            }
            if ch == "\\" {
                return try parseCommand()
            }
            if isDigit(ch) {
                return .number(readNumber())
            }
            if isAsciiLetter(ch) {
                index += 1
                return .identifier(String(ch))
            }

            index += 1
            return classifyPunctuationOrOperator(ch)
        }

        private mutating func parseCommand() throws -> MathNode {
            index += 1 // consume '\'
            guard !isAtEnd else {
                throw ParseError(reason: "Trailing backslash")
            }

            let first = scalars[index]
            // Single non-letter symbol command: \{, \}, \|, \, , \:, \;, \!, \ , \%, \$, \&, \#, \_
            if !isAsciiLetter(first) {
                index += 1
                switch first {
                case "{": return .symbol("{")
                case "}": return .symbol("}")
                case "|": return .symbol("‖")
                case "%": return .symbol("%")
                case "$": return .symbol("$")
                case "&": return .symbol("&")
                case "#": return .symbol("#")
                case "_": return .symbol("_")
                case ",": return .space(0.18)
                case ":": return .space(0.25)
                case ";": return .space(0.32)
                case "!": return .space(-0.12)
                case " ": return .space(0.30)
                case "\\": return .space(0.40)
                default:
                    throw ParseError(reason: "Unknown command '\\\(first)'")
                }
            }

            let nameStart = index
            while index < scalars.count, isAsciiLetter(scalars[index]) {
                index += 1
            }
            let name = String(String.UnicodeScalarView(scalars[nameStart..<index]))

            switch name {
            case "frac", "dfrac", "tfrac":
                let num = try parseRequiredAtom()
                let den = try parseRequiredAtom()
                return .fraction(numerator: num, denominator: den)

            case "sqrt":
                skipWhitespace()
                var rootIndex: MathNode?
                if !isAtEnd, scalars[index] == "[" {
                    index += 1
                    rootIndex = try parseBracketContent()
                }
                let radicand = try parseRequiredAtom()
                return .sqrt(index: rootIndex, radicand: radicand)

            case "left":
                let openDelim = try parseDelimiterToken()
                let body = try parseSequence(stopAtRightDelimiter: true, stopAtBrace: false)
                guard peekCommand() == "right" else {
                    throw ParseError(reason: "Missing '\\right'")
                }
                index += 6 // consume "\right"
                let closeDelim = try parseDelimiterToken()
                return .delimited(open: openDelim, close: closeDelim, body: body)

            case "right":
                throw ParseError(reason: "Unexpected '\\right'")

            case "text", "mathrm", "mathbf", "mathit", "operatorname":
                let raw = try parseBracedText()
                if name == "operatorname" {
                    return .operatorName(raw)
                }
                return .text(raw)

            case "mathbb":
                let raw = try parseBracedText()
                let mapped = raw.map { Self.blackboardBoldMap[$0] ?? String($0) }.joined()
                return .symbol(mapped)

            case "hat":
                return .accent(kind: .hat, body: try parseRequiredAtom())
            case "bar", "overline":
                return .accent(kind: .bar, body: try parseRequiredAtom())
            case "vec":
                return .accent(kind: .vec, body: try parseRequiredAtom())
            case "tilde":
                return .accent(kind: .tilde, body: try parseRequiredAtom())
            case "dot":
                return .accent(kind: .dot, body: try parseRequiredAtom())
            case "ddot":
                return .accent(kind: .ddot, body: try parseRequiredAtom())

            case "quad":
                return .space(1.0)
            case "qquad":
                return .space(2.0)

            default:
                if let mapped = Self.symbolTable[name] {
                    return mapped
                }
                throw ParseError(reason: "Unknown command '\\\(name)'")
            }
        }

        private mutating func parseBracketContent() throws -> MathNode {
            var items: [MathNode] = []
            while true {
                skipWhitespace()
                guard !isAtEnd else {
                    throw ParseError(reason: "Unclosed '[' in \\sqrt")
                }
                if scalars[index] == "]" {
                    index += 1
                    break
                }
                items.append(try parseAtomWithScripts())
            }
            return items.count == 1 ? items[0] : .sequence(items)
        }

        private mutating func parseBracedText() throws -> String {
            skipWhitespace()
            guard !isAtEnd, scalars[index] == "{" else {
                throw ParseError(reason: "Expected '{'")
            }
            index += 1
            var depth = 1
            var result = ""
            while index < scalars.count {
                let ch = scalars[index]
                index += 1
                if ch == "{" {
                    depth += 1
                    result.unicodeScalars.append(ch)
                } else if ch == "}" {
                    depth -= 1
                    if depth == 0 {
                        return result
                    }
                    result.unicodeScalars.append(ch)
                } else {
                    result.unicodeScalars.append(ch)
                }
            }
            throw ParseError(reason: "Unclosed '{'")
        }

        private mutating func parseDelimiterToken() throws -> String {
            skipWhitespace()
            guard !isAtEnd else {
                throw ParseError(reason: "Missing delimiter after \\left or \\right")
            }
            let ch = scalars[index]
            if ch == "." {
                index += 1
                return ""
            }
            if ch == "(" || ch == ")" || ch == "[" || ch == "]" || ch == "|" {
                index += 1
                return String(ch)
            }
            if ch == "\\" {
                index += 1
                guard !isAtEnd else {
                    throw ParseError(reason: "Missing delimiter command")
                }
                let next = scalars[index]
                if next == "{" || next == "}" {
                    index += 1
                    return String(next)
                }
                if next == "|" {
                    index += 1
                    return "‖"
                }
                let start = index
                while index < scalars.count, isAsciiLetter(scalars[index]) {
                    index += 1
                }
                let cmd = String(String.UnicodeScalarView(scalars[start..<index]))
                switch cmd {
                case "langle": return "⟨"
                case "rangle": return "⟩"
                case "lfloor": return "⌊"
                case "rfloor": return "⌋"
                case "lceil": return "⌈"
                case "rceil": return "⌉"
                default:
                    throw ParseError(reason: "Unknown delimiter '\\\(cmd)'")
                }
            }
            throw ParseError(reason: "Invalid delimiter '\(ch)'")
        }

        private func peekCommand() -> String? {
            guard index < scalars.count, scalars[index] == "\\" else { return nil }
            var cursor = index + 1
            while cursor < scalars.count, isAsciiLetter(scalars[cursor]) {
                cursor += 1
            }
            guard cursor > index + 1 else { return nil }
            return String(String.UnicodeScalarView(scalars[(index + 1)..<cursor]))
        }

        private mutating func readNumber() -> String {
            let start = index
            var sawDot = false
            while index < scalars.count {
                let ch = scalars[index]
                if isDigit(ch) {
                    index += 1
                } else if ch == ".", !sawDot, index + 1 < scalars.count, isDigit(scalars[index + 1]) {
                    sawDot = true
                    index += 1
                } else {
                    break
                }
            }
            return String(String.UnicodeScalarView(scalars[start..<index]))
        }

        private func classifyPunctuationOrOperator(_ ch: UnicodeScalar) -> MathNode {
            switch ch {
            case "+": return .binaryOperator("+")
            case "-": return .binaryOperator("−")
            case "*": return .binaryOperator("∗")
            case "/": return .binaryOperator("/")
            case "=": return .relation("=")
            case "<": return .relation("<")
            case ">": return .relation(">")
            case ",", ";", ":", "!", "'", ".":
                return .punctuation(String(ch))
            case "(", ")", "[", "]", "|":
                return .symbol(String(ch))
            default:
                return .symbol(String(ch))
            }
        }

        private func isDigit(_ ch: UnicodeScalar) -> Bool {
            ch.value >= 0x30 && ch.value <= 0x39
        }

        private func isAsciiLetter(_ ch: UnicodeScalar) -> Bool {
            (ch.value >= 0x41 && ch.value <= 0x5A) || (ch.value >= 0x61 && ch.value <= 0x7A)
        }

        private static let symbolTable: [String: MathNode] = {
            var table: [String: MathNode] = [:]

            // Greek lowercase
            let greekLower: [(String, String)] = [
                ("alpha", "α"), ("beta", "β"), ("gamma", "γ"), ("delta", "δ"),
                ("epsilon", "ϵ"), ("varepsilon", "ε"), ("zeta", "ζ"), ("eta", "η"),
                ("theta", "θ"), ("vartheta", "ϑ"), ("iota", "ι"), ("kappa", "κ"),
                ("lambda", "λ"), ("mu", "μ"), ("nu", "ν"), ("xi", "ξ"),
                ("pi", "π"), ("varpi", "ϖ"), ("rho", "ρ"), ("varrho", "ϱ"),
                ("sigma", "σ"), ("varsigma", "ς"), ("tau", "τ"), ("upsilon", "υ"),
                ("phi", "ϕ"), ("varphi", "φ"), ("chi", "χ"), ("psi", "ψ"),
                ("omega", "ω")
            ]
            for (cmd, glyph) in greekLower {
                table[cmd] = .symbol(glyph)
            }

            // Greek uppercase
            let greekUpper: [(String, String)] = [
                ("Gamma", "Γ"), ("Delta", "Δ"), ("Theta", "Θ"), ("Lambda", "Λ"),
                ("Xi", "Ξ"), ("Pi", "Π"), ("Sigma", "Σ"), ("Upsilon", "Υ"),
                ("Phi", "Φ"), ("Psi", "Ψ"), ("Omega", "Ω")
            ]
            for (cmd, glyph) in greekUpper {
                table[cmd] = .symbol(glyph)
            }

            // Large operators
            table["sum"] = .largeOperator("∑", stackedLimits: true)
            table["prod"] = .largeOperator("∏", stackedLimits: true)
            table["int"] = .largeOperator("∫", stackedLimits: false)
            table["iint"] = .largeOperator("∬", stackedLimits: false)
            table["oint"] = .largeOperator("∮", stackedLimits: false)
            table["lim"] = .largeOperator("lim", stackedLimits: true)

            // Binary & miscellaneous symbols
            let binaryOps: [(String, String)] = [
                ("pm", "±"), ("mp", "∓"), ("times", "×"), ("div", "÷"), ("cdot", "·"),
                ("cup", "∪"), ("cap", "∩"), ("land", "∧"), ("lor", "∨")
            ]
            for (cmd, glyph) in binaryOps {
                table[cmd] = .binaryOperator(glyph)
            }

            // Relations & arrows
            let relations: [(String, String)] = [
                ("le", "≤"), ("leq", "≤"), ("ge", "≥"), ("geq", "≥"),
                ("ne", "≠"), ("neq", "≠"), ("approx", "≈"), ("equiv", "≡"),
                ("sim", "∼"), ("simeq", "≃"), ("cong", "≅"), ("propto", "∝"),
                ("to", "→"), ("rightarrow", "→"), ("leftarrow", "←"), ("leftrightarrow", "↔"),
                ("Rightarrow", "⇒"), ("Leftarrow", "⇐"), ("Leftrightarrow", "⇔"), ("mapsto", "↦"),
                ("in", "∈"), ("notin", "∉"), ("ni", "∋"),
                ("subset", "⊂"), ("subseteq", "⊆"), ("supset", "⊃"), ("supseteq", "⊇"),
                ("perp", "⊥"), ("parallel", "∥")
            ]
            for (cmd, glyph) in relations {
                table[cmd] = .relation(glyph)
            }

            // Functions
            let functions = [
                "sin", "cos", "tan", "cot", "sec", "csc",
                "arcsin", "arccos", "arctan", "sinh", "cosh", "tanh",
                "log", "ln", "exp", "max", "min", "sup", "inf",
                "det", "dim", "gcd", "arg", "deg", "mod", "Pr", "limsup", "liminf"
            ]
            for fn in functions {
                table[fn] = .operatorName(fn)
            }

            // Standalone symbols
            let symbols: [(String, String)] = [
                ("infty", "∞"), ("forall", "∀"), ("exists", "∃"), ("nexists", "∄"),
                ("neg", "¬"), ("partial", "∂"), ("nabla", "∇"),
                ("emptyset", "∅"), ("varnothing", "∅"),
                ("cdots", "⋯"), ("ldots", "…"), ("dots", "…"),
                ("prime", "′"), ("degree", "°"), ("angle", "∠"),
                ("langle", "⟨"), ("rangle", "⟩"),
                ("lfloor", "⌊"), ("rfloor", "⌋"), ("lceil", "⌈"), ("rceil", "⌉"),
                ("ell", "ℓ"), ("hbar", "ℏ"), ("Re", "ℜ"), ("Im", "ℑ"), ("aleph", "ℵ")
            ]
            for (cmd, glyph) in symbols {
                table[cmd] = .symbol(glyph)
            }

            return table
        }()

        private static let blackboardBoldMap: [Character: String] = [
            "C": "ℂ", "H": "ℍ", "N": "ℕ", "P": "ℙ", "Q": "ℚ", "R": "ℝ", "Z": "ℤ"
        ]
    }
}
