# Take a Note Title from the opening H1 once

Supersedes the derived titles of ADR 0004. A new Note is saved as `Untitled YYYY-MM-DD HH-mm-ss`. If its first meaningful line (after frontmatter, code fences, blank and image-only lines) is an H1, that H1 becomes the Note Title once: when the caret leaves the line, or when the Note is flushed (hide, close, detach, New Note, quit). The title is then explicit, and only the header field changes it. The header previews the H1 while it is being written.

The Note Folder can be an Obsidian vault, where a filename that follows the first line breaks links from other notes.

## Consequences

- Notes without an H1 stay untitled. Adding an H1 at the top later still names them.
- Clearing the header title takes the current H1; without one, a saved Note keeps its name.
- A file whose name is not an `Untitled` fallback counts as titled, so Notes named by earlier versions are not renamed.
- Emptying a Note and hiding or closing it deletes the file and its title; the next text is a new, untitled Note.

## Considered Options

- **H1 only, once** (chosen): Predictable filenames, and plain quick notes never get accidental names.
- **Any first line, once**: Quick notes get findable names, but ordinary text becomes a filename.
- **Follow the first line** (ADR 0004): Names stay current, but links to the Note break.
