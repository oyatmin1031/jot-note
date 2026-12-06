import AppKit

/// Selectable visual themes for Jot Note's Capture Panel and live-preview Markdown editor.
public enum AppTheme: String, CaseIterable, Codable, Sendable {
    case system
    case catppuccinMocha
    case flexokiLight

    public var displayName: String {
        switch self {
        case .system:
            return "System"
        case .catppuccinMocha:
            return "Catppuccin Mocha"
        case .flexokiLight:
            return "Flexoki Light"
        }
    }

    public var preferredAppearance: NSAppearance? {
        switch self {
        case .system:
            return nil
        case .catppuccinMocha:
            return NSAppearance(named: .darkAqua)
        case .flexokiLight:
            return NSAppearance(named: .aqua)
        }
    }

    public var palette: ThemePalette {
        switch self {
        case .system:
            return .system
        case .catppuccinMocha:
            return .catppuccinMocha
        case .flexokiLight:
            return .flexokiLight
        }
    }
}

/// Token colors used when syntax-highlighting fenced code blocks.
public struct SyntaxPalette: @unchecked Sendable {
    public let keyword: NSColor
    public let type: NSColor
    public let string: NSColor
    public let comment: NSColor
    public let number: NSColor
    public let function: NSColor
    public let attribute: NSColor
    public let property: NSColor
    public let operatorToken: NSColor
}

/// Complete semantic color palette for Capture Panel chrome, Markdown live preview, and code blocks.
public struct ThemePalette: @unchecked Sendable {
    public let usesVibrancyBackground: Bool
    public let windowBackground: NSColor
    public let headerBackground: NSColor
    public let separator: NSColor
    public let headerTitle: NSColor
    public let headerSecondary: NSColor
    public let accent: NSColor

    public let text: NSColor
    public let secondaryText: NSColor
    public let tertiaryText: NSColor
    public let insertionPoint: NSColor
    public let selectionBackground: NSColor

    public let heading: NSColor
    /// Per-level heading colors (index 0 = H1 ... index 5 = H6).
    public let headingLevels: [NSColor]
    public let bold: NSColor
    public let italic: NSColor
    public let link: NSColor
    /// Dimmed color for fenced-code ``` lines and the code-block language label.
    public let codeFence: NSColor
    public let blockquoteBar: NSColor
    public let inlineCodeBackground: NSColor
    public let inlineCodeText: NSColor
    public let codeBlockBackground: NSColor

    public let tableBackground: NSColor
    public let tableHeaderBackground: NSColor
    public let tableAlternatingRowBackground: NSColor
    public let tableBorder: NSColor

    public let syntax: SyntaxPalette

    /// Color for a heading of `level` (1–6), clamped into range.
    public func headingColor(level: Int) -> NSColor {
        guard !headingLevels.isEmpty else { return heading }
        let index = min(max(level, 1), headingLevels.count) - 1
        return headingLevels[index]
    }

    public static let system = ThemePalette(
        usesVibrancyBackground: true,
        windowBackground: .windowBackgroundColor,
        headerBackground: .clear,
        separator: .separatorColor,
        headerTitle: .labelColor,
        headerSecondary: .secondaryLabelColor,
        accent: .controlAccentColor,
        text: .textColor,
        secondaryText: .secondaryLabelColor,
        tertiaryText: .tertiaryLabelColor,
        insertionPoint: .textColor,
        selectionBackground: .selectedTextBackgroundColor,
        heading: .textColor,
        headingLevels: [.textColor, .textColor, .textColor, .textColor, .textColor, .secondaryLabelColor],
        bold: .textColor,
        italic: .textColor,
        link: .linkColor,
        codeFence: .tertiaryLabelColor,
        blockquoteBar: .tertiaryLabelColor,
        inlineCodeBackground: NSColor.labelColor.withAlphaComponent(0.08),
        inlineCodeText: .textColor,
        codeBlockBackground: NSColor.labelColor.withAlphaComponent(0.06),
        tableBackground: NSColor.textBackgroundColor.withAlphaComponent(0.6),
        tableHeaderBackground: NSColor.labelColor.withAlphaComponent(0.06),
        tableAlternatingRowBackground: NSColor.labelColor.withAlphaComponent(0.025),
        tableBorder: NSColor.labelColor.withAlphaComponent(0.16),
        syntax: SyntaxPalette(
            keyword: NSColor.adaptive(lightHex: 0x9B2393, darkHex: 0xFC5FA3),
            type: NSColor.adaptive(lightHex: 0x1C464A, darkHex: 0x9EF1DD),
            string: NSColor.adaptive(lightHex: 0xC41A16, darkHex: 0xFC6A5D),
            comment: NSColor.adaptive(lightHex: 0x5D6C79, darkHex: 0x6C7986),
            number: NSColor.adaptive(lightHex: 0x1C00CF, darkHex: 0xD0BF69),
            function: NSColor.adaptive(lightHex: 0x326D74, darkHex: 0x67B7A4),
            attribute: NSColor.adaptive(lightHex: 0x643820, darkHex: 0xFD8F3F),
            property: NSColor.adaptive(lightHex: 0x0F68A0, darkHex: 0x41A1C0),
            operatorToken: NSColor.adaptive(lightHex: 0x3A414A, darkHex: 0xB8C2CC)
        )
    )

    public static let catppuccinMocha = ThemePalette(
        usesVibrancyBackground: false,
        windowBackground: NSColor(hex: 0x1E1E2E),
        headerBackground: NSColor(hex: 0x181825),
        separator: NSColor(hex: 0x313244),
        headerTitle: NSColor(hex: 0xCDD6F4),
        headerSecondary: NSColor(hex: 0xA6ADC8),
        accent: NSColor(hex: 0xCBA6F7),
        text: NSColor(hex: 0xCDD6F4),
        secondaryText: NSColor(hex: 0xA6ADC8),
        tertiaryText: NSColor(hex: 0x6C7086),
        insertionPoint: NSColor(hex: 0xF5E0DC),
        selectionBackground: NSColor(hex: 0x45475A),
        heading: NSColor(hex: 0xB4BEFE),
        headingLevels: [
            NSColor(hex: 0xF38BA8), // red
            NSColor(hex: 0xFAB387), // peach
            NSColor(hex: 0xF9E2AF), // yellow
            NSColor(hex: 0xA6E3A1), // green
            NSColor(hex: 0x74C7EC), // sapphire
            NSColor(hex: 0xB4BEFE)  // lavender
        ],
        bold: NSColor(hex: 0xEBA0AC), // maroon
        italic: NSColor(hex: 0x94E2D5), // teal
        link: NSColor(hex: 0x89B4FA),
        codeFence: NSColor(hex: 0x6C7086),
        blockquoteBar: NSColor(hex: 0x585B70),
        inlineCodeBackground: NSColor(hex: 0x313244),
        inlineCodeText: NSColor(hex: 0xF5C2E7),
        codeBlockBackground: NSColor(hex: 0x181825),
        tableBackground: NSColor(hex: 0x1E1E2E),
        tableHeaderBackground: NSColor(hex: 0x181825),
        tableAlternatingRowBackground: NSColor(hex: 0x181825, alpha: 0.45),
        tableBorder: NSColor(hex: 0x45475A),
        syntax: SyntaxPalette(
            keyword: NSColor(hex: 0xCBA6F7),
            type: NSColor(hex: 0xF9E2AF),
            string: NSColor(hex: 0xA6E3A1),
            comment: NSColor(hex: 0x6C7086),
            number: NSColor(hex: 0xFAB387),
            function: NSColor(hex: 0x89B4FA),
            attribute: NSColor(hex: 0xF5C2E7),
            property: NSColor(hex: 0x89DCEB),
            operatorToken: NSColor(hex: 0x94E2D5)
        )
    )

    public static let flexokiLight = ThemePalette(
        usesVibrancyBackground: false,
        windowBackground: NSColor(hex: 0xFFFCF0),
        headerBackground: NSColor(hex: 0xF2F0E5),
        separator: NSColor(hex: 0xCECDC3),
        headerTitle: NSColor(hex: 0x100F0F),
        headerSecondary: NSColor(hex: 0x6F6E69),
        accent: NSColor(hex: 0x205EA6),
        text: NSColor(hex: 0x100F0F),
        secondaryText: NSColor(hex: 0x6F6E69),
        tertiaryText: NSColor(hex: 0x878580),
        insertionPoint: NSColor(hex: 0x100F0F),
        selectionBackground: NSColor(hex: 0xDAD8CE),
        heading: NSColor(hex: 0x100F0F),
        headingLevels: [
            NSColor(hex: 0xAF3029), // red
            NSColor(hex: 0xBC5215), // orange
            NSColor(hex: 0xAD8301), // yellow
            NSColor(hex: 0x66800B), // green
            NSColor(hex: 0x205EA6), // blue
            NSColor(hex: 0x6F6E69)  // base-600
        ],
        bold: NSColor(hex: 0xA02F6F), // magenta
        italic: NSColor(hex: 0x5E409D), // purple
        link: NSColor(hex: 0x24837B),
        codeFence: NSColor(hex: 0xB7B5AC),
        blockquoteBar: NSColor(hex: 0xCECDC3),
        inlineCodeBackground: NSColor(hex: 0xF2F0E5),
        inlineCodeText: NSColor(hex: 0xAF3029),
        codeBlockBackground: NSColor(hex: 0xF2F0E5),
        tableBackground: NSColor(hex: 0xFFFCF0),
        tableHeaderBackground: NSColor(hex: 0xF2F0E5),
        tableAlternatingRowBackground: NSColor(hex: 0xF2F0E5, alpha: 0.5),
        tableBorder: NSColor(hex: 0xCECDC3),
        syntax: SyntaxPalette(
            keyword: NSColor(hex: 0x66800B),
            type: NSColor(hex: 0xBC5215),
            string: NSColor(hex: 0x24837B),
            comment: NSColor(hex: 0x878580),
            number: NSColor(hex: 0x5E409D),
            function: NSColor(hex: 0x205EA6),
            attribute: NSColor(hex: 0xAD8301),
            property: NSColor(hex: 0xA02F6F),
            operatorToken: NSColor(hex: 0x6F6E69)
        )
    )
}

private extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1.0) {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        self.init(srgbRed: r, green: g, blue: b, alpha: alpha)
    }

    static func adaptive(lightHex: UInt32, darkHex: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.darkAqua, .aqua])
            return NSColor(hex: match == .darkAqua ? darkHex : lightHex)
        }
    }
}
