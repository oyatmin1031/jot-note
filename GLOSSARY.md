# Jot Note

A quick-capture macOS markdown note-taking app summoned from anywhere via a global shortcut, backed directly by plain markdown files on disk.

## Language

**Note**:
A single markdown document stored as one `.md` file in the Note Folder, whose filename is derived from its first line.
_Avoid_: Document, file, memo, entry, card

**Active Note**:
The single Note currently loaded in the Capture Panel, which remains open across panel hide and show cycles until the user explicitly starts a new Note. A Note open in a Note Window is not an Active Note.
_Avoid_: Current draft, scratchpad, session note, open buffer

**Note Title**:
The name of a Note, identical to its filename without the `.md` extension. A Note Title is either explicit (set by the user, or kept from an existing file the user opened) and stays fixed, or derived from the Note's first meaningful line and follows that line as it changes.
_Avoid_: Filename, heading, name, label

**Note Folder**:
The user-selected local directory that holds all Notes and serves as the sole source of truth.
_Avoid_: Vault, workspace, repository, library, storage directory

**Capture Panel**:
The floating editor window toggled by the global shortcut, which remembers its screen position and hides on focus loss unless pinned.
_Avoid_: Quick panel, popup, overlay, modal, main window

**Note Window**:
An ordinary window, separate from the Capture Panel, that holds exactly one Note; it is never summoned by the global shortcut and never hides on focus loss. A Note is open in at most one window at a time.
_Avoid_: Detached panel, secondary window, tab, editor window

**Pinned State**:
The mode of the Capture Panel or a Note Window in which it stays visible above other applications even when focus moves elsewhere.
_Avoid_: Sticky mode, always-on-top lock, floating mode

**Asset**:
An image file pasted or dropped into a Note and saved under the `assets/` subdirectory of the Note Folder.
_Avoid_: Attachment, media file, upload, embedded image
