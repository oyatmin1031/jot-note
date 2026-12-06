# Single Capture Panel plus Note Windows for multi-window editing

Jot Note keeps exactly one Capture Panel (global shortcut, hides on focus loss, holds the Active Note) and adds a separate window kind, the Note Window, for keeping additional Notes on screen. A Note Window is an ordinary window that is never summoned by the shortcut and never auto-hides; it is created empty from the menu bar menu or `Cmd+Shift+N`, by opening a `.md` file inside the Note Folder (`Cmd+O`, no in-app browser), or by detaching the Active Note from the Capture Panel. This reverses v1's "no multi-window editing" scope while keeping the quick-capture identity: one shortcut, one panel, and a Note open in at most one window at a time.

## Considered Options

- **One Capture Panel + Note Windows** (chosen): Capture flow and `Esc`/focus-loss hiding stay unambiguous; long-lived reference or writing windows behave like normal macOS windows.
- **Multiple equal Capture Panels**: Each would hold its own Active Note, but the global shortcut, focus-loss hiding and "the Active Note" would all need a rule for which panel they mean.
- **In-app Note list/browser**: Rejected again; the Note Folder stays browsed by external tools, and opening is limited to a file dialog scoped to the Note Folder.

## Consequences

- "Active Note" still means only the Capture Panel's Note; Note Windows hold Notes that are not Active Notes.
- Opening a Note that is already open focuses its existing window instead of editing it twice, so autosaves never race.
- Note Windows are restored (frame + file) on relaunch, closed after flushing when the Note Folder changes, and leave no file behind if never written to.
- Because Jot Note has no Dock icon or Window menu (`LSUIElement`), the menu bar menu lists open Note Windows by Note Title so a hidden one can be brought forward.
