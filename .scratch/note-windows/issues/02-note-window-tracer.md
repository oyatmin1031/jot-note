# 02: Note Window tracer — new empty Note Window with its own autosaving Note

**What to build:** A Note Window kind managed by a window manager: create an empty Note Window from the menu bar menu (`New Note Window`) and `Cmd+Shift+N` / in-window `Cmd+N`. Each Note Window has its own editor, autosave/rename lifecycle and editable title (explicit/derived as in 01), shares theme, fonts and font size with the Capture Panel, never auto-hides, ignores `Esc`, closes with `Cmd+W` after flushing, and supports Pinned State.

**Blocked by:** 01

**Status:** resolved

- [x] The file is created on first input; closing an untouched or emptied Note Window leaves no file.
- [x] Theme, font and font-size changes apply to all open windows.
- [x] Automated tests cover window creation, independent autosave, close-flush and empty-close cleanup.

## Comments

- Implemented on `feat/jot-note-v1` (uncommitted at time of writing). Covered by `Tests/JotNoteCoreTests/NoteWindowsTests.swift`; manual smoke test in the packaged app pending.
