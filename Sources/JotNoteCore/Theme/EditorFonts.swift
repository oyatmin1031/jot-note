import AppKit

/// User-selected font families for the editor body and code (inline code + fenced blocks).
/// `nil` means the macOS system font / system monospaced font.
public struct EditorFontSelection: Equatable, Codable, Sendable {
    public var bodyFamily: String?
    public var codeFamily: String?

    public init(bodyFamily: String? = nil, codeFamily: String? = nil) {
        self.bodyFamily = bodyFamily
        self.codeFamily = codeFamily
    }

    public static let system = EditorFontSelection()
}

/// Single source for every font the live-preview editor creates, so a family change in Settings
/// reaches body text, headings, code, tables and footnotes alike.
@MainActor
public enum EditorFonts {
    public static var selection: EditorFontSelection = .system

    public static func body(size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        if let family = selection.bodyFamily, let font = font(family: family, size: size, weight: weight) {
            return font
        }
        return NSFont.systemFont(ofSize: size, weight: weight)
    }

    public static func code(size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        if let family = selection.codeFamily, let font = font(family: family, size: size, weight: weight) {
            return font
        }
        return NSFont.monospacedSystemFont(ofSize: size, weight: weight)
    }

    /// Installed font families, sorted for display.
    public static func availableBodyFamilies() -> [String] {
        NSFontManager.shared.availableFontFamilies
            .filter { !$0.hasPrefix(".") }
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    /// Installed families whose regular face is fixed-pitch.
    public static func availableCodeFamilies() -> [String] {
        availableBodyFamilies().filter { family in
            // Icon fonts (Material Symbols etc.) report fixed pitch but aren't usable for code.
            let lowered = family.lowercased()
            guard !lowered.contains("symbols"), !lowered.contains("icons"), !lowered.contains("emoji") else {
                return false
            }
            guard let font = NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: 12) else {
                return false
            }
            return font.isFixedPitch
                || NSFontManager.shared.traits(of: font).contains(.fixedPitchFontMask)
        }
    }

    private static func font(family: String, size: CGFloat, weight: NSFont.Weight) -> NSFont? {
        let descriptor = NSFontDescriptor(fontAttributes: [
            .family: family,
            .traits: [NSFontDescriptor.TraitKey.weight: weight]
        ])
        guard let font = NSFont(descriptor: descriptor, size: size),
              font.familyName == family else {
            return nil
        }
        return font
    }
}
