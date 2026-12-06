# 02: Note Folder, live autosave .md persistence, and Active Note lifecycle

**What to build:** End-to-end plain `.md` file persistence backed directly by a local Note Folder (defaulting to `~/Documents/JotNote`, created automatically on first launch). Typing lazily creates a `.md` file on the first character and autosaves continuously via atomic writes (flushing on panel hide, New Note, and quit). Reopening the Capture Panel or relaunching Jot Note restores the Active Note when its file still exists; `Cmd+N` (or the header/menu bar New Note button) starts a fresh empty Note; clearing a Note completely before switching or quitting deletes the empty `.md` file.

**Blocked by:** 01: Menu bar app shell, global shortcut (Cmd+J), and Capture Panel tracer bullet

**Status:** ready-for-agent

- [ ] First launch ensures the default Note Folder (`~/Documents/JotNote`) exists and uses plain `.md` files on disk as the sole source of truth (no database).
- [ ] Opening and closing the Capture Panel without typing never creates an empty `.md` file.
- [ ] Typing the first character lazily creates a `.md` file in the Note Folder and continuously autosaves edits using atomic writes (short debounce plus immediate flush on hide, `Cmd+N`, and app quit).
- [ ] Hiding and reopening the Capture Panel keeps the same Active Note loaded without fragmenting it into a new file.
- [ ] Quitting and relaunching the app restores the last Active Note if its `.md` file still exists in the Note Folder, or starts a fresh empty Note if the file is gone.
- [ ] Pressing `Cmd+N` (or clicking the header/menu bar New Note action) flushes the current Active Note and switches the Capture Panel to a fresh empty Note.
- [ ] Clearing all text from an Active Note and then starting a new Note or quitting automatically deletes the empty `.md` file.
- [ ] Automated tests exercise the full Active Note lifecycle against real temporary directories on disk.
