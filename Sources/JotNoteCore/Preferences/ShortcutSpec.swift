import AppKit
import Carbon.HIToolbox

/// Represents a Carbon-compatible global keyboard shortcut (`keyCode` + Carbon modifier flags).
public struct ShortcutSpec: Equatable, Codable, Sendable {
    public var keyCode: UInt32
    public var modifiers: UInt32

    public static let defaultCaptureShortcut = ShortcutSpec(
        keyCode: UInt32(kVK_ANSI_J),
        modifiers: UInt32(cmdKey)
    )

    public init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    public init(keyCode: UInt16, cocoaModifiers: NSEvent.ModifierFlags) {
        self.keyCode = UInt32(keyCode)
        self.modifiers = Self.carbonModifiers(from: cocoaModifiers)
    }

    public var cocoaModifierFlags: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers & UInt32(controlKey) != 0 { flags.insert(.control) }
        if modifiers & UInt32(optionKey) != 0 { flags.insert(.option) }
        if modifiers & UInt32(shiftKey) != 0 { flags.insert(.shift) }
        if modifiers & UInt32(cmdKey) != 0 { flags.insert(.command) }
        return flags
    }

    public static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var result: UInt32 = 0
        if flags.contains(.control) { result |= UInt32(controlKey) }
        if flags.contains(.option) { result |= UInt32(optionKey) }
        if flags.contains(.shift) { result |= UInt32(shiftKey) }
        if flags.contains(.command) { result |= UInt32(cmdKey) }
        return result
    }

    /// Human-readable macOS shortcut label (for menus and settings).
    public var displayString: String {
        var output = ""
        if modifiers & UInt32(controlKey) != 0 { output += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { output += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { output += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { output += "⌘" }
        output += Self.keyLabel(for: Int(keyCode))
        return output
    }

    /// True if at least one non-Shift primary modifier (`Cmd`, `Ctrl`, or `Opt`) is present.
    public var hasPrimaryModifier: Bool {
        modifiers & UInt32(cmdKey | controlKey | optionKey) != 0
    }

    /// Lowercase key equivalent string suitable for `NSMenuItem.keyEquivalent`.
    public var menuKeyEquivalent: String {
        if let special = Self.menuSpecialKeyEquivalents[Int(keyCode)] {
            return special
        }
        let label = Self.keyLabel(for: Int(keyCode))
        return label.count == 1 ? label.lowercased() : ""
    }

    private static func keyLabel(for keyCode: Int) -> String {
        if let mapped = keyCodeLabels[keyCode] {
            return mapped
        }
        return "Key(\(keyCode))"
    }

    private static let menuSpecialKeyEquivalents: [Int: String] = [
        kVK_Space: " ",
        kVK_Return: "\r",
        kVK_Tab: "\t",
        kVK_Escape: "\u{1b}",
        kVK_Delete: "\u{08}",
        kVK_ForwardDelete: "\u{7f}"
    ]

    private static let keyCodeLabels: [Int: String] = [
        kVK_ANSI_A: "A", kVK_ANSI_B: "B", kVK_ANSI_C: "C", kVK_ANSI_D: "D",
        kVK_ANSI_E: "E", kVK_ANSI_F: "F", kVK_ANSI_G: "G", kVK_ANSI_H: "H",
        kVK_ANSI_I: "I", kVK_ANSI_J: "J", kVK_ANSI_K: "K", kVK_ANSI_L: "L",
        kVK_ANSI_M: "M", kVK_ANSI_N: "N", kVK_ANSI_O: "O", kVK_ANSI_P: "P",
        kVK_ANSI_Q: "Q", kVK_ANSI_R: "R", kVK_ANSI_S: "S", kVK_ANSI_T: "T",
        kVK_ANSI_U: "U", kVK_ANSI_V: "V", kVK_ANSI_W: "W", kVK_ANSI_X: "X",
        kVK_ANSI_Y: "Y", kVK_ANSI_Z: "Z",
        kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3",
        kVK_ANSI_4: "4", kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7",
        kVK_ANSI_8: "8", kVK_ANSI_9: "9",
        kVK_ANSI_Comma: ",", kVK_ANSI_Period: ".", kVK_ANSI_Slash: "/",
        kVK_ANSI_Semicolon: ";", kVK_ANSI_Quote: "'", kVK_ANSI_LeftBracket: "[",
        kVK_ANSI_RightBracket: "]", kVK_ANSI_Backslash: "\\", kVK_ANSI_Minus: "-",
        kVK_ANSI_Equal: "=", kVK_ANSI_Grave: "`",
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Escape: "⎋",
        kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4",
        kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8",
        kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12"
    ]
}
