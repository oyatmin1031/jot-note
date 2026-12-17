import AppKit
import Testing
@testable import JotNoteCore

@MainActor
@Suite("Undo across Notes")
struct UndoTests {
    private func withWindow(_ body: (NoteWindowController, NoteController, URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("jotnote-undo-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let preferences = InMemoryPreferencesStore(noteFolderPath: folder.path)
        let note = NoteController(preferences: preferences, folderManager: NoteFolderManager(preferences: preferences))
        let window = makeNoteWindowController(preferences: preferences, noteController: note)
        defer { window.tearDownForTest() }
        try body(window, note, folder)
    }

    /// Types `text` and lets the run loop close the undo group, as it does between real key presses.
    private func type(_ text: String, in editor: NoteEditorView) {
        editor.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        RunLoop.current.run(until: Date().addingTimeInterval(0.02))
    }

    @Test("New Note forgets the previous Note's undo steps and keeps undo working")
    func newNoteClearsUndoHistory() throws {
        try withWindow { window, note, _ in
            let editor = window.editorView
            let undoManager = try #require(editor.undoManager)
            type("first note", in: editor)
            #expect(undoManager.canUndo)

            note.startNewNote()
            #expect(!undoManager.canUndo)

            type("second", in: editor)
            #expect(undoManager.canUndo)
            undoManager.undo()
            #expect(editor.string == "")
            #expect(!undoManager.canUndo)
        }
    }

    @Test("New Note after emptying a Note cannot bring the old text back")
    func newNoteFromEmptiedNoteClearsUndoHistory() throws {
        try withWindow { window, note, _ in
            let editor = window.editorView
            let undoManager = try #require(editor.undoManager)
            type("secret", in: editor)
            undoManager.undo()
            #expect(undoManager.canRedo)

            note.startNewNote()
            #expect(!undoManager.canUndo)
            #expect(!undoManager.canRedo)
        }
    }

    @Test("Text changed by another app clears undo steps recorded against the old text")
    func externalReloadClearsUndoHistory() throws {
        try withWindow { window, note, _ in
            let editor = window.editorView
            let undoManager = try #require(editor.undoManager)
            type("a long first version", in: editor)
            note.flush()
            let url = try #require(note.noteURL)
            try "x".write(to: url, atomically: true, encoding: .utf8)

            note.checkExternalFileChanges()
            #expect(editor.string == "x")
            #expect(!undoManager.canUndo)
        }
    }
}
