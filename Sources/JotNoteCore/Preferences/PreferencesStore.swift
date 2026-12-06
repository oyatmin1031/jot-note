import CoreGraphics
import Foundation

/// Persists Jot Note user preferences and Capture Panel state.
public protocol PreferencesStore: AnyObject {
    var globalShortcut: ShortcutSpec { get set }
    var noteFolderPath: String? { get set }
    var activeNotePath: String? { get set }
    var capturePanelFrame: CGRect? { get set }
    var editorFontSize: CGFloat { get set }
    var isPinned: Bool { get set }
}

public enum PreferencesDefaults {
    public static let editorFontSize: CGFloat = 15
    public static let minEditorFontSize: CGFloat = 10
    public static let maxEditorFontSize: CGFloat = 36
    public static let editorFontZoomStep: CGFloat = 1
}

/// Deterministic in-memory `PreferencesStore` for unit tests and previews.
public final class InMemoryPreferencesStore: PreferencesStore {
    public var globalShortcut: ShortcutSpec
    public var noteFolderPath: String?
    public var activeNotePath: String?
    public var capturePanelFrame: CGRect?
    public var editorFontSize: CGFloat
    public var isPinned: Bool

    public init(
        globalShortcut: ShortcutSpec = .defaultCaptureShortcut,
        noteFolderPath: String? = nil,
        activeNotePath: String? = nil,
        capturePanelFrame: CGRect? = nil,
        editorFontSize: CGFloat = PreferencesDefaults.editorFontSize,
        isPinned: Bool = false
    ) {
        self.globalShortcut = globalShortcut
        self.noteFolderPath = noteFolderPath
        self.activeNotePath = activeNotePath
        self.capturePanelFrame = capturePanelFrame
        self.editorFontSize = editorFontSize
        self.isPinned = isPinned
    }
}

/// `UserDefaults`-backed `PreferencesStore` used by the running macOS app.
public final class UserDefaultsPreferencesStore: PreferencesStore {
    private enum Keys {
        static let globalShortcutKeyCode = "jotnote.globalShortcut.keyCode"
        static let globalShortcutModifiers = "jotnote.globalShortcut.modifiers"
        static let noteFolderPath = "jotnote.noteFolderPath"
        static let activeNotePath = "jotnote.activeNotePath"
        static let capturePanelFrame = "jotnote.capturePanelFrame"
        static let editorFontSize = "jotnote.editorFontSize"
        static let isPinned = "jotnote.isPinned"
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var globalShortcut: ShortcutSpec {
        get {
            guard
                defaults.object(forKey: Keys.globalShortcutKeyCode) != nil,
                defaults.object(forKey: Keys.globalShortcutModifiers) != nil
            else {
                return .defaultCaptureShortcut
            }
            let keyCode = UInt32(defaults.integer(forKey: Keys.globalShortcutKeyCode))
            let modifiers = UInt32(defaults.integer(forKey: Keys.globalShortcutModifiers))
            return ShortcutSpec(keyCode: keyCode, modifiers: modifiers)
        }
        set {
            defaults.set(Int(newValue.keyCode), forKey: Keys.globalShortcutKeyCode)
            defaults.set(Int(newValue.modifiers), forKey: Keys.globalShortcutModifiers)
        }
    }

    public var noteFolderPath: String? {
        get { defaults.string(forKey: Keys.noteFolderPath) }
        set {
            if let newValue {
                defaults.set(newValue, forKey: Keys.noteFolderPath)
            } else {
                defaults.removeObject(forKey: Keys.noteFolderPath)
            }
        }
    }

    public var activeNotePath: String? {
        get { defaults.string(forKey: Keys.activeNotePath) }
        set {
            if let newValue {
                defaults.set(newValue, forKey: Keys.activeNotePath)
            } else {
                defaults.removeObject(forKey: Keys.activeNotePath)
            }
        }
    }

    public var capturePanelFrame: CGRect? {
        get {
            guard let raw = defaults.string(forKey: Keys.capturePanelFrame) else {
                return nil
            }
            let rect = NSRectFromString(raw)
            return rect.isEmpty ? nil : rect
        }
        set {
            if let newValue {
                defaults.set(NSStringFromRect(newValue), forKey: Keys.capturePanelFrame)
            } else {
                defaults.removeObject(forKey: Keys.capturePanelFrame)
            }
        }
    }

    public var editorFontSize: CGFloat {
        get {
            guard defaults.object(forKey: Keys.editorFontSize) != nil else {
                return PreferencesDefaults.editorFontSize
            }
            let value = defaults.double(forKey: Keys.editorFontSize)
            return value > 0 ? CGFloat(value) : PreferencesDefaults.editorFontSize
        }
        set {
            defaults.set(Double(newValue), forKey: Keys.editorFontSize)
        }
    }

    public var isPinned: Bool {
        get { defaults.bool(forKey: Keys.isPinned) }
        set { defaults.set(newValue, forKey: Keys.isPinned) }
    }
}
