# 01: Explicit and derived Note Titles with an editable header title

**What to build:** Make the Capture Panel header title an editable field. A typed title (committed on `Enter` or focus loss, `Esc` cancels) makes the Note Title explicit and renames the file; an empty field means a derived title, shown as a placeholder and following the first meaningful line. The explicit/derived mode is stored in preferences with the Active Note path.

**Blocked by:** none

**Status:** resolved

- [x] Derived titles skip YAML frontmatter, code fence lines and image-only lines; with no meaningful line they fall back to `Untitled YYYY-MM-DD HH-mm-ss`.
- [x] Committing a non-empty title renames the Note using the same sanitization and collision numbering as derived titles, and the field then shows the actual filename.
- [x] Clearing the field returns the Note to a derived title and renames it from the first meaningful line.
- [x] While explicit, editing the first line never renames the file.
- [x] The mode survives relaunch for the Active Note and resets to derived on New Note.
- [x] Automated tests cover derivation skipping, explicit rename, clear-to-derived and persistence.

## Comments

- Implemented on `feat/jot-note-v1` (uncommitted at time of writing). Covered by `Tests/JotNoteCoreTests/NoteWindowsTests.swift`; manual smoke test in the packaged app pending.
