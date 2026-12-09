import AppKit

/// Owns one Note Window: its window, its `NoteController`, editor binding, Pinned State and close handling.
@MainActor
public final class NoteWindowController: NSObject, NSWindowDelegate {
    public let window: NoteWindow
    public let noteController: NoteController
    public let binding: NoteEditorBinding
    public let locationStore: ObservableNoteLocationStore
    public private(set) var isPinned: Bool

    /// Record-worthy change (file, title mode, frame, pin).
    public var onRecordChanged: ((NoteWindowController) -> Void)?
    /// Note Title or save status changed (for the menu bar window list).
    public var onStateChanged: ((NoteWindowController) -> Void)?
    public var onDidClose: ((NoteWindowController) -> Void)?
    public var onDidBecomeKey: ((NoteWindowController) -> Void)?
    public var onNewNoteWindowRequested: (() -> Void)?
    public var onOpenNoteRequested: ((NoteWindowController) -> Void)?
    public var onZoomIn: (() -> Void)?
    public var onZoomOut: (() -> Void)?
    public var onResetZoom: (() -> Void)?
    public var onOpenNoteFolderRequested: (() -> Void)?
    public var onOpenSettingsRequested: (() -> Void)?

    public init(
        frame: NSRect,
        fontSize: CGFloat,
        isPinned: Bool,
        isTranslucentWhenInactive: Bool = false,
        inactiveOpacity: CGFloat = PreferencesDefaults.inactiveWindowOpacity,
        theme: AppTheme,
        locationStore: ObservableNoteLocationStore,
        noteController: NoteController
    ) {
        self.window = NoteWindow(contentRect: frame, fontSize: fontSize)
        self.locationStore = locationStore
        self.noteController = noteController
        self.binding = NoteEditorBinding(editorView: window.editorView, headerView: window.headerView)
        self.isPinned = isPinned
        super.init()

        window.delegate = self
        window.inactiveOpacity = inactiveOpacity
        window.isTranslucentWhenInactive = isTranslucentWhenInactive
        window.editorView.applyEditorFonts(EditorFonts.selection)
        window.applyTheme(theme)
        binding.bind(noteController)
        binding.onStateDidChange = { [weak self] _ in
            guard let self else { return }
            self.onStateChanged?(self)
        }
        locationStore.onChange = { [weak self] in
            guard let self else { return }
            self.onRecordChanged?(self)
        }
        applyPinnedState()
        wireCallbacks()
    }

    public var record: NoteWindowRecord {
        NoteWindowRecord(
            notePath: noteController.noteURL?.path,
            isTitleExplicit: noteController.isTitleExplicit,
            frame: window.frame,
            isPinned: isPinned,
            isTranslucentWhenInactive: window.isTranslucentWhenInactive
        )
    }

    /// The Note Title as shown in the header (and the menu bar window list).
    public var displayTitle: String {
        noteController.currentState.titleBaseName
    }

    /// True for a window that never received any content and has no file.
    public var isUntouched: Bool {
        noteController.noteURL == nil && noteController.text.isEmpty
    }

    public func show() {
        NSApplication.shared.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(window.editorView)
    }

    public var isTranslucentWhenInactive: Bool {
        window.isTranslucentWhenInactive
    }

    public func setTranslucentWhenInactive(_ isOn: Bool) {
        window.isTranslucentWhenInactive = isOn
        onRecordChanged?(self)
    }

    public func applyInactiveOpacity(_ opacity: CGFloat) {
        window.inactiveOpacity = opacity
    }

    public func setPinned(_ pinned: Bool) {
        isPinned = pinned
        applyPinnedState()
        onRecordChanged?(self)
    }

    /// Commits IME composition and writes pending edits/renames (or removes an emptied file).
    public func flush() {
        window.editorView.commitMarkedTextIfNeeded()
        noteController.flush()
    }

    /// Flushes and closes the window (as `Cmd+W` does).
    public func close() {
        window.headerView.commitTitleEditing()
        flush()
        window.close()
    }

    public func applyTheme(_ theme: AppTheme) {
        window.applyTheme(theme)
    }

    public func applyEditorFonts(_ fonts: EditorFontSelection) {
        window.editorView.applyEditorFonts(fonts)
    }

    public func applyEditorFontSize(_ size: CGFloat) {
        window.editorView.applyEditorFontSize(size)
    }

    // MARK: NSWindowDelegate

    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        window.headerView.commitTitleEditing()
        flush()
        return true
    }

    public func windowWillClose(_ notification: Notification) {
        onDidClose?(self)
    }

    public func windowDidBecomeKey(_ notification: Notification) {
        onDidBecomeKey?(self)
    }

    public func windowDidMove(_ notification: Notification) {
        onRecordChanged?(self)
    }

    public func windowDidResize(_ notification: Notification) {
        onRecordChanged?(self)
    }

    private func applyPinnedState() {
        window.level = isPinned ? .floating : .normal
        window.headerView.setPinned(isPinned)
    }

    private func wireCallbacks() {
        // Note Windows never close or hide on Esc; Esc only cancels IME composition.
        window.editorView.onEscapeWithoutMarkedText = nil
        window.headerView.onTogglePin = { [weak self] in
            guard let self else { return }
            self.setPinned(!self.isPinned)
        }
        window.headerView.onToggleTranslucency = { [weak self] in
            guard let self else { return }
            self.setTranslucentWhenInactive(!self.isTranslucentWhenInactive)
        }
        window.headerView.onNewNote = { [weak self] in
            self?.onNewNoteWindowRequested?()
        }
        window.onTogglePinShortcut = { [weak self] in
            guard let self else { return }
            self.setPinned(!self.isPinned)
        }
        window.onNewNoteShortcut = { [weak self] in
            self?.onNewNoteWindowRequested?()
        }
        window.onNewNoteWindowShortcut = { [weak self] in
            self?.onNewNoteWindowRequested?()
        }
        window.onOpenNoteShortcut = { [weak self] in
            guard let self else { return }
            self.onOpenNoteRequested?(self)
        }
        window.onCloseShortcut = { [weak self] in
            self?.close()
        }
        window.onZoomInShortcut = { [weak self] in self?.onZoomIn?() }
        window.onZoomOutShortcut = { [weak self] in self?.onZoomOut?() }
        window.onResetZoomShortcut = { [weak self] in self?.onResetZoom?() }
        window.onOpenNoteFolderShortcut = { [weak self] in self?.onOpenNoteFolderRequested?() }
        window.onOpenSettingsShortcut = { [weak self] in self?.onOpenSettingsRequested?() }
    }
}
