import AppKit

/// Italic styling that stays visible in Korean text: Hangul and other CJK glyphs, and fonts without an italic face
/// (such as IBM Plex Sans KR), are slanted instead.
enum ItalicStyle {
    static let slant: CGFloat = 0.2
    private static let cjk = try! NSRegularExpression(
        pattern: "[\\p{Hangul}\\p{Han}\\p{Hiragana}\\p{Katakana}]+"
    )

    static func apply(to text: NSMutableAttributedString, in range: NSRange) {
        text.enumerateAttribute(.font, in: range, options: []) { value, subrange, _ in
            guard let font = value as? NSFont else { return }
            let italic = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
            text.addAttribute(.font, value: italic, range: subrange)
            guard italic.fontDescriptor.symbolicTraits.contains(.italic) else {
                text.addAttribute(.obliqueness, value: slant, range: subrange)
                return
            }
            for match in cjk.matches(in: text.string, range: subrange) {
                text.addAttribute(.obliqueness, value: slant, range: match.range)
            }
        }
    }
}
