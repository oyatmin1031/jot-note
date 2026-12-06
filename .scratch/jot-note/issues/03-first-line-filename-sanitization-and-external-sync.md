# 03: First-line derived filename, sanitization, collision handling, and external file sync

**What to build:** Live first-line filename derivation displayed in the Capture Panel header bar alongside save status, plus external disk synchronization for the Active Note. The `.md` filename tracks the Note's first line with Markdown syntax stripped, unsafe characters sanitized, byte length capped for APFS/cross-platform safety, fallback naming when blank, collision numbering, and IME-safe debounced renaming. When the Active Note is modified externally (e.g. in Obsidian or VS Code), Jot Note reloads it automatically while idle; when deleted externally, Jot Note preserves the in-memory text and recreates the file on the next edit/save.

**Blocked by:** 02: Note Folder, live autosave .md persistence, and Active Note lifecycle

**Status:** ready-for-agent

- [ ] First-line filename derivation strips Markdown prefixes and inline syntax tokens (e.g. `# `, `- `, `> `, `**`, `` ` ``) to produce clean plain text.
- [ ] Unsafe characters (`/`, `:`, NUL, `\`, `*`, `?`, `"`, `<`, `>`, `|`) are replaced, outer whitespace and leading dots are removed, and the base filename is truncated safely at 80 UTF-8 bytes without splitting multi-byte Korean characters.
- [ ] A blank or punctuation-only first line falls back to `Untitled YYYY-MM-DD HH-mm-ss.md`.
- [ ] Collisions with existing `.md` files in the Note Folder resolve sequentially with ` 2`, ` 3`, etc., without treating the Active Note's own current filename as a collision.
- [ ] File renaming never fires during active IME composition, debounces (~400ms) after typing pauses, and flushes immediately on panel hide, New Note, and app quit.
- [ ] The Capture Panel thin header bar displays the current derived `.md` filename and live save status (saving vs. saved).
- [ ] External modifications to the Active Note on disk reload into the editor automatically when the user is idle, while self-triggered writes are ignored to prevent reload loops.
- [ ] If the Active Note's `.md` file is deleted externally while open, the editor preserves its in-memory text and re-saves it on the next edit/save.
- [ ] Automated tests against real temporary directories cover all filename sanitization, UTF-8 truncation, collision, fallback, debounce/flush, and external edit/delete scenarios.
