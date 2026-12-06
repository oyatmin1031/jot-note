# Note Windows and Note Titles

Extends v1 (`.scratch/jot-note/spec.md`) with multi-window editing and user-editable Note Titles. Decisions: `docs/adr/0003-single-capture-panel-plus-note-windows.md`, `docs/adr/0004-explicit-or-derived-note-titles.md`. Vocabulary: `GLOSSARY.md` (Note Window, Note Title, Active Note, Pinned State).

## User stories

1. As a note-taker, I want to open an empty Note Window from the menu bar menu or `Cmd+Shift+N` (and `Cmd+N` inside a Note Window), so that I can keep writing a second Note next to the Capture Panel.
2. As a note-taker, I want to detach the Active Note into a Note Window (header button or `Cmd+Shift+D`), so that a capture that grew long becomes a regular window while the Capture Panel starts a fresh Note.
3. As a note-taker, I want `Cmd+O` (Capture Panel, Note Windows, menu bar `Open Note…`) to open a `.md` file from the Note Folder in a Note Window, so that I can reference an older Note without an in-app browser.
4. As a note-taker, I want opening a Note that is already open to focus its existing window, so that one Note is never edited in two places.
5. As a note-taker, I want Note Windows to stay put (no shortcut summon, no focus-loss hide, `Esc` never closes), close with `Cmd+W`, and optionally pin above other apps, so that they behave like ordinary macOS windows.
6. As a note-taker, I want open Note Windows restored with their frames after relaunch, so that interrupting work never loses my layout.
7. As a note-taker, I want the menu bar menu to list open Note Windows by Note Title, so that I can find one hidden behind other apps.
8. As a note-taker, I want to click the header title and type a Note Title, so that I can name a Note independently of its first line.
9. As a note-taker, I want an empty title to fall back to the first meaningful line (skipping frontmatter, code fences and image-only lines), so that quick capture still needs no naming step.
10. As a note-taker, I want files I open to keep their existing names, so that Jot Note never renames files I named in other tools.

## Out of scope

- In-app Note list, browser or search.
- Opening files outside the Note Folder.
- Per-window font size, theme or font.
