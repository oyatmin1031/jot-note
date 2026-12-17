import Foundation

/// Remembers which file a `NoteController` is editing and whether its Note Title is explicit,
/// so the Note can be restored after relaunch (ADR 0004: the mode lives in preferences, not in the file).
@MainActor
public protocol NoteLocationStore: AnyObject {
    var notePath: String? { get set }
    var isTitleExplicit: Bool { get set }
}

/// Location kept in `PreferencesStore` (the former Capture Panel's keys); the default for a standalone `NoteController`.
@MainActor
public final class ActiveNoteLocationStore: NoteLocationStore {
    private let preferences: PreferencesStore

    public init(preferences: PreferencesStore) {
        self.preferences = preferences
    }

    public var notePath: String? {
        get { preferences.activeNotePath }
        set { preferences.activeNotePath = newValue }
    }

    public var isTitleExplicit: Bool {
        get { preferences.isActiveNoteTitleExplicit }
        set { preferences.isActiveNoteTitleExplicit = newValue }
    }
}

/// In-memory location that reports every change, used by Note Windows whose records the window manager persists.
@MainActor
public final class ObservableNoteLocationStore: NoteLocationStore {
    public var onChange: (() -> Void)?

    public var notePath: String? {
        didSet { if notePath != oldValue { onChange?() } }
    }

    public var isTitleExplicit: Bool {
        didSet { if isTitleExplicit != oldValue { onChange?() } }
    }

    public init(notePath: String? = nil, isTitleExplicit: Bool = false) {
        self.notePath = notePath
        self.isTitleExplicit = isTitleExplicit
    }
}
