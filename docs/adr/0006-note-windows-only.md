# Note Windows only, without the Capture Panel

Supersedes ADR 0003. Jot Note no longer has a Capture Panel. Every Note is edited in a Note Window, and the global shortcut works on Note Windows: when one of them is in front it hides Jot Note, which returns to the previous app; otherwise it brings every Note Window forward and focuses the one used last. With no Note Window open, it reopens the Note of the Note Window closed last, or an empty Note if that file is gone.

The Capture Panel was meant for writing a line and going straight back to another app. In practice it was kept open and pinned beside other windows, where it did what a Note Window does with different rules: one Note only, `Cmd+N` reusing the panel, hiding on focus loss and `Esc`. Two window kinds with overlapping jobs made the header, the shortcuts and the menu harder to follow.

## Considered Options

- **Note Windows only** (chosen): One window kind and one set of rules. The global shortcut is the way back to Jot Note.
- **Keep the Capture Panel next to Note Windows** (ADR 0003): Kept quick capture over full-screen apps and in every Space, at the cost of two window kinds.
- **Make the Capture Panel a Note Window that the shortcut toggles**: Still a special window, with the same questions about which window `Cmd+N` and the shortcut mean.

## Consequences

- On the first launch after the change, the Note the Capture Panel was editing opens in a Note Window where the panel was, with its pin and fade settings. The panel's saved state is then cleared.
- Nothing hides on focus loss or `Esc`, and no window shows over full-screen apps or in every Space. Pinning still keeps a Note Window above other apps.
- `Cmd+N` and the header's New Note button open a new empty Note Window, as `Cmd+Shift+N` already did.
- "Active Note" is no longer used.
- The other Consequences of ADR 0003 still hold: a Note is open in at most one window, Note Windows are restored on relaunch and closed when the Note Folder changes, any `.md` file can be opened, and the menu bar menu lists open Note Windows.
