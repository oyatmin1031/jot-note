# Jot Note

A macOS menu bar markdown note-taking app whose Note Windows come forward from anywhere via a global shortcut, backed directly by plain markdown files on disk.

## Language

**Note**:
A single markdown document stored as one `.md` file in the Note Folder, whose filename is its Note Title.
_Avoid_: Document, file, memo, entry, card

**Note Title**:
The name of a Note, identical to its filename without the `.md` extension. A new Note is untitled (`Untitled` plus its creation time) until the user types a title or its opening H1 is taken as the title, once. After that only the user changes it, in the header.
_Avoid_: Filename, heading, name, label

**Note Folder**:
The user-selected local directory that holds all Notes and serves as the sole source of truth.
_Avoid_: Vault, workspace, repository, library, storage directory

**Note Window**:
An ordinary window that holds exactly one Note and never hides on focus loss. The global shortcut brings every Note Window forward, or hides Jot Note when one is in front. A Note is open in at most one window at a time.
_Avoid_: Capture Panel, main window, detached panel, secondary window, tab, editor window

**Pinned State**:
The mode of a Note Window in which it stays visible above other applications even when focus moves elsewhere.
_Avoid_: Sticky mode, always-on-top lock, floating mode

**Asset**:
An image file pasted or dropped into a Note and saved under the `assets/` subdirectory of the Note Folder.
_Avoid_: Attachment, media file, upload, embedded image
