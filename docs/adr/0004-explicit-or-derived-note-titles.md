# Explicit or derived Note Titles, with the mode stored in app preferences

> Derived titles are superseded by [ADR 0005](0005-take-note-title-from-h1-once.md).

A Note Title (the filename) is either explicit or derived. The header title of the Capture Panel and of each Note Window is an editable field: typing a title (committed on `Enter` or focus loss) makes it explicit and fixed; leaving or clearing it makes the title derived from the Note's first meaningful line (frontmatter, code fences and image-only lines are skipped), shown as a placeholder. Existing files opened from the Note Folder start explicit, so Jot Note never renames a file the user named elsewhere. Explicit titles use the same sanitization and collision numbering as derived ones.

Which mode an open Note is in is remembered in Jot Note's preferences alongside the Active Note path and the restorable Note Windows, not inside the Markdown file and not inferred.

## Considered Options

- **Preferences store the mode** (chosen): Markdown files stay untouched and the mode survives relaunch for every Note the app has open.
- **Infer from filename vs. first line**: No storage, but an opened file whose name happens to match its first line would silently become derived and start being renamed.
- **Frontmatter `title:`**: Survives anywhere, but makes Jot Note rewrite the user's document content.
- **First line only (v1 behavior)**: Fastest capture, but produces names like `---.md` or `swift.md` and offers no way to name a Note independently of its content.
