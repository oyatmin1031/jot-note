import AppKit
@testable import JotNoteCore

/// Builds a Note Window bound to `noteController`, using the font size and theme saved in `preferences`.
@MainActor
func makeNoteWindowController(
    preferences: PreferencesStore,
    noteController: NoteController,
    frame: NSRect = NSRect(x: 100, y: 100, width: 520, height: 560)
) -> NoteWindowController {
    NoteWindowController(
        frame: frame,
        fontSize: preferences.editorFontSize,
        isPinned: false,
        theme: preferences.theme,
        locationStore: ObservableNoteLocationStore(),
        noteController: noteController
    )
}

extension NoteWindowController {
    var editorView: NoteEditorView { window.editorView }
    var headerView: CapturePanelHeaderView { window.headerView }

    /// Closes the window without running the close handlers, for test cleanup.
    func tearDownForTest() {
        window.delegate = nil
        window.close()
    }
}
