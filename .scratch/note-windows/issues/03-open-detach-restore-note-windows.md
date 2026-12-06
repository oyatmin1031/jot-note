# 03: Open, detach, single-window-per-Note, window list, restore and folder switch

**What to build:** `Cmd+O` and menu bar `Open Note…` open a `.md` file inside the Note Folder into a Note Window (reusing the current Note Window if it is untouched); opened files start with an explicit title. Detach (`Cmd+Shift+D` / header button) moves the Active Note into a Note Window and starts a fresh Active Note. A Note open anywhere is focused instead of opened twice. The menu bar menu lists open Note Windows by Note Title. Open Note Windows (file, frame, title mode, pin) are restored on relaunch; changing the Note Folder flushes and closes them. External modify/rename/delete follows Active Note rules.

**Blocked by:** 02

**Status:** resolved

- [x] Files outside the Note Folder are refused with a message.
- [x] Restore skips windows whose file is gone and windows that never had content.
- [x] Automated tests cover open/refuse, duplicate-focus, detach, restore filtering and folder switch closing.

## Comments

- Implemented on `feat/jot-note-v1` (uncommitted at time of writing). Covered by `Tests/JotNoteCoreTests/NoteWindowsTests.swift`; manual smoke test in the packaged app pending.
