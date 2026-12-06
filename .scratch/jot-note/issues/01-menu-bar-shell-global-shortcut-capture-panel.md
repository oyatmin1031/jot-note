# 01: Menu bar app shell, global shortcut (Cmd+J), and Capture Panel tracer bullet

**What to build:** A buildable, runnable SwiftPM macOS 14+ application packaged as a non-sandboxed menu-bar app bundle (`LSUIElement = true`) that sits quietly in the menu bar with no Dock icon, toggles a floating Capture Panel (`560×420`, automatically following macOS Light/Dark appearance) from any application via global `Cmd+J`, hides on `Esc`, `Cmd+J`, or focus loss, supports plain typing in a native `NSTextView`, and quits cleanly from the menu bar.

**Blocked by:** None (can start immediately)

**Status:** resolved

- [x] SwiftPM project builds cleanly on macOS 14+ and includes a passing test target scaffold (`swift test`).
- [x] A repeatable packaging script assembles a runnable non-sandboxed `JotNote.app` bundle configured as a menu-bar-only app (`LSUIElement = true`, no Dock icon).
- [x] Pressing `Cmd+J` from any other application toggles the floating Capture Panel without requiring macOS Accessibility permissions.
- [x] Capture Panel opens at `560×420` centered on the active screen on first launch, is resizable, and automatically adapts to macOS Light and Dark mode.
- [x] Capture Panel includes a thin draggable header bar and focuses the native `NSTextView` editor immediately when shown.
- [x] Pressing `Esc`, pressing `Cmd+J` while visible, or clicking outside the Capture Panel hides the panel and returns focus to the previously active app.
- [x] Menu bar icon displays a basic menu with `Open Capture Panel (Cmd+J)` and `Quit (Cmd+Q)` that work cleanly.

## Comments

- Implemented on `ticket/01-menu-bar-shell` (`e563564`) and merged into `feat/jot-note-v1` at `d4166d2`. Verified after two-axis code review fixes (`5c62ba6`).
