# 04: Capture Panel ergonomics — Pinned State, frame persistence, shortcuts, and Settings

**What to build:** Complete Capture Panel window ergonomics and menu-bar Settings experience: toggling Pinned State (header button and `Cmd+Shift+P`), remembering Capture Panel screen position and size across sessions with off-screen clamping when displays change, editor font zoom (`Cmd+`/`Cmd-`/`Cmd+0`), opening the Note Folder in Finder (`Cmd+Shift+O` and menu bar), and a clean 3-item Settings window (`Cmd+,`) for choosing the Note Folder, changing the global shortcut, and toggling Launch at Login.

**Blocked by:** 01: Menu bar app shell, global shortcut (Cmd+J), and Capture Panel tracer bullet; 02: Note Folder, live autosave .md persistence, and Active Note lifecycle

**Status:** resolved

- [x] Clicking the header Pin button or pressing `Cmd+Shift+P` toggles Pinned State, keeping the Capture Panel visible above other applications when focus moves elsewhere (and visually indicating pinned state).
- [x] Moving or resizing the Capture Panel persists its frame across hide/show cycles and app relaunches; if the saved screen is unavailable on restore, the frame clamps cleanly onto a visible screen.
- [x] `Cmd+`, `Cmd-`, and `Cmd+0` zoom editor font size up, down, and back to default (persisted across sessions).
- [x] `Cmd+Shift+O` and the menu bar `Open Note Folder` item reveal the current Note Folder in Finder.
- [x] Settings window (`Cmd+,` or menu bar `Settings...`) exposes exactly three controls: Note Folder picker, customizable global shortcut recorder (default `Cmd+J`), and `Launch at Login` toggle (`SMAppService`).
- [x] Changing the Note Folder in Settings leaves existing Notes untouched in the old folder, switches immediately to the new folder, and starts a fresh Active Note there.
- [x] Changing the global shortcut in Settings re-registers the active system hotkey immediately without restarting the app and persists across relaunches.
- [x] Menu bar menu includes `Open Capture Panel`, `New Note (Cmd+N)`, `Open Note Folder`, `Settings...`, `Launch at Login` toggle, and `Quit (Cmd+Q)`.
- [x] Automated tests verify frame persistence/clamping logic, font-size persistence, and Note Folder switching behavior.

## Comments

- Implemented on `ticket/04-panel-ergonomics-and-settings` (`d97ff63`) and merged into `feat/jot-note-v1` at `589e446`. Verified after two-axis code review fixes (`5c62ba6`).
