# Jot Note

A quick-capture macOS markdown note-taking app summoned from anywhere via a global shortcut, backed directly by plain markdown files on disk.

## Language

**Note**:
A single markdown document stored as one `.md` file in the Note Folder, whose filename is derived from its first line.
_Avoid_: Document, file, memo, entry, card

**Active Note**:
The single Note currently loaded in the Capture Panel, which remains open across panel hide and show cycles until the user explicitly starts a new Note.
_Avoid_: Current draft, scratchpad, session note, open buffer

**Note Folder**:
The user-selected local directory that holds all Notes and serves as the sole source of truth.
_Avoid_: Vault, workspace, repository, library, storage directory

**Capture Panel**:
The floating editor window toggled by the global shortcut, which remembers its screen position and hides on focus loss unless pinned.
_Avoid_: Quick panel, popup, overlay, modal, main window

**Pinned State**:
The Capture Panel mode in which the panel stays visible above other applications even when focus moves elsewhere.
_Avoid_: Sticky mode, always-on-top lock, floating mode

**Asset**:
An image file pasted or dropped into a Note and saved under the `assets/` subdirectory of the Note Folder.
_Avoid_: Attachment, media file, upload, embedded image
