# Single Capture Panel plus Note Windows for multi-window editing

Superseded by [ADR 0006](0006-note-windows-only.md): the Capture Panel was removed.

Jot Note keeps exactly one Capture Panel (global shortcut, hides on focus loss, holds the Active Note) and adds a separate window kind, the Note Window, for keeping additional Notes on screen. A Note Window is an ordinary window that the shortcut only brings forward along with the Capture Panel and that never auto-hides; it is created empty from the menu bar menu, the Capture Panel's header button or `Cmd+Shift+N`, or by opening a `.md` file (`Cmd+O`, no in-app browser). This reverses v1's "no multi-window editing" scope while keeping the quick-capture identity: one shortcut, one panel, and a Note open in at most one window at a time.

## Considered Options

- **One Capture Panel + Note Windows** (chosen): Capture flow and `Esc`/focus-loss hiding stay unambiguous; long-lived reference or writing windows behave like normal macOS windows.
- **Multiple equal Capture Panels**: Each would hold its own Active Note, but the global shortcut, focus-loss hiding and "the Active Note" would all need a rule for which panel they mean.
- **In-app Note list/browser**: Rejected again; the Note Folder stays browsed by external tools, and opening goes through a file dialog that starts in the Note Folder.

## Consequences

- The Active Note cannot be moved straight into a Note Window. An earlier "Move to Note Window" command did that, but it was easily mistaken for opening a new one and was removed; `Cmd+N` and then `Cmd+O` does the same.
- "Active Note" still means only the Capture Panel's Note; Note Windows hold Notes that are not Active Notes.
- Opening a Note that is already open focuses its existing window instead of editing it twice, so autosaves never race.
- Note Windows are restored (frame + file) on relaunch, closed after flushing when the Note Folder changes, and leave no file behind if never written to.
- Any `.md` file can be opened, including ones in subfolders of the Note Folder or outside it. A renamed Note stays in its own folder. Pasted images still go to the Note Folder's `assets/`, and image links resolve from the Note Folder, so images in a Note outside it may not show in other editors.
- The global shortcut brings every open Note Window forward along with the Capture Panel, which takes the keyboard. Jot Note has no Dock icon or `Cmd+Tab` entry, so this is the quick way back to Note Windows left behind other apps. Closing the Capture Panel then focuses the Note Window used last instead of the previous app.
- Because Jot Note has no Dock icon or Window menu (`LSUIElement`), the menu bar menu lists open Note Windows by Note Title so a hidden one can be brought forward.
