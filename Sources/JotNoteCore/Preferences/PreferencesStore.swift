import CoreGraphics
import Foundation

/// Persists Jot Note user preferences and Capture Panel state.
public protocol PreferencesStore: AnyObject {
    var globalShortcut: ShortcutSpec { get set }
    var noteFolderPath: String? { get set }
    var activeNotePath: String? { get set }
    var isActiveNoteTitleExplicit: Bool { get set }
    var capturePanelFrame: CGRect? { get set }
    var editorFontSize: CGFloat { get set }
    var isPinned: Bool { get set }
    var theme: AppTheme { get set }
    var editorFonts: EditorFontSelection { get set }
    var noteWindowRecords: [NoteWindowRecord] { get set }
}

/// What is needed to restore one Note Window after relaunch.
public struct NoteWindowRecord: Codable, Equatable, Sendable {
    public var notePath: String?
    public var isTitleExplicit: Bool
    public var frame: CGRect
    public var isPinned: Bool

    public init(notePath: String?, isTitleExplicit: Bool, frame: CGRect, isPinned: Bool) {
        self.notePath = notePath
        self.isTitleExplicit = isTitleExplicit
        self.frame = frame
        self.isPinned = isPinned
    }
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
    public var isActiveNoteTitleExplicit: Bool = false
    public var capturePanelFrame: CGRect?
    public var editorFontSize: CGFloat
    public var isPinned: Bool
    public var theme: AppTheme
    public var editorFonts: EditorFontSelection
    public var noteWindowRecords: [NoteWindowRecord] = []

    public init(
        globalShortcut: ShortcutSpec = .defaultCaptureShortcut,
        noteFolderPath: String? = nil,
        activeNotePath: String? = nil,
        capturePanelFrame: CGRect? = nil,
        editorFontSize: CGFloat = PreferencesDefaults.editorFontSize,
        isPinned: Bool = false,
        theme: AppTheme = .system,
        editorFonts: EditorFontSelection = .system
    ) {
        self.globalShortcut = globalShortcut
        self.noteFolderPath = noteFolderPath
        self.activeNotePath = activeNotePath
        self.capturePanelFrame = capturePanelFrame
        self.editorFontSize = editorFontSize
        self.isPinned = isPinned
        self.theme = theme
        self.editorFonts = editorFonts
    }
}

/// `UserDefaults`-backed `PreferencesStore` used by the running macOS app.
public final class UserDefaultsPreferencesStore: PreferencesStore {
    private enum Keys {
        static let globalShortcutKeyCode = "jotnote.globalShortcut.keyCode"
        static let globalShortcutModifiers = "jotnote.globalShortcut.modifiers"
        static let noteFolderPath = "jotnote.noteFolderPath"
        static let activeNotePath = "jotnote.activeNotePath"
        static let isActiveNoteTitleExplicit = "jotnote.activeNote.isTitleExplicit"
        static let capturePanelFrame = "jotnote.capturePanelFrame"
        static let editorFontSize = "jotnote.editorFontSize"
        static let isPinned = "jotnote.isPinned"
        static let theme = "jotnote.theme"
        static let editorBodyFontFamily = "jotnote.editorFont.bodyFamily"
        static let noteWindowRecords = "jotnote.noteWindows"
        static let editorCodeFontFamily = "jotnote.editorFont.codeFamily"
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

    public var theme: AppTheme {
        get {
            guard let raw = defaults.string(forKey: Keys.theme),
                  let parsed = AppTheme(rawValue: raw) else {
                return .system
            }
            return parsed
        }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.theme)
        }
    }

    public var noteWindowRecords: [NoteWindowRecord] {
        get {
            guard let data = defaults.data(forKey: Keys.noteWindowRecords),
                  let records = try? JSONDecoder().decode([NoteWindowRecord].self, from: data) else {
                return []
            }
            return records
        }
        set {
            if newValue.isEmpty {
                defaults.removeObject(forKey: Keys.noteWindowRecords)
            } else if let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: Keys.noteWindowRecords)
            }
        }
    }

    public var isActiveNoteTitleExplicit: Bool {
        get { defaults.bool(forKey: Keys.isActiveNoteTitleExplicit) }
        set { defaults.set(newValue, forKey: Keys.isActiveNoteTitleExplicit) }
    }

    public var editorFonts: EditorFontSelection {
        get {
            EditorFontSelection(
                bodyFamily: defaults.string(forKey: Keys.editorBodyFontFamily),
                codeFamily: defaults.string(forKey: Keys.editorCodeFontFamily)
            )
        }
        set {
            if let body = newValue.bodyFamily {
                defaults.set(body, forKey: Keys.editorBodyFontFamily)
            } else {
                defaults.removeObject(forKey: Keys.editorBodyFontFamily)
            }
            if let code = newValue.codeFamily {
                defaults.set(code, forKey: Keys.editorCodeFontFamily)
            } else {
                defaults.removeObject(forKey: Keys.editorCodeFontFamily)
            }
        }
    }
}
