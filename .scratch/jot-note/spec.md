# Jot Note — v1 Specification

Status: resolved

## Problem Statement

When working across applications on macOS, capturing a quick thought in Markdown requires breaking flow—switching to a heavy note-taking app, waiting for it to load or sync, navigating a folder tree, and naming a file manually. Existing lightweight scratchpads either lock notes inside a proprietary database, lack plain Markdown file interoperability (with tools like Obsidian, VS Code, or Git), or fail to render rich Markdown (checklists, tables, images, LaTeX math, footnotes) comfortably while typing in Korean and English.

## Solution

Jot Note is a lightweight, menu-bar-resident macOS application that opens a floating Capture Panel from anywhere via a global shortcut (default `Cmd+J`). The user immediately types Markdown in a native inline live-preview editor, while Jot Note continuously autosaves the Active Note as a plain `.md` file inside a user-selected Note Folder and derives the filename automatically from the Note's first line. There is no internal note browser or database: the Note Folder on disk is the sole source of truth, and the Active Note stays open across hide/show cycles and app relaunches until the user explicitly starts a new Note (`Cmd+N`).

## User Stories

1. As a macOS user, I want Jot Note to run quietly in the menu bar with no Dock icon, so that it stays available without cluttering my app switcher or Dock.
2. As a macOS user, I want to press `Cmd+J` from any application to toggle the Capture Panel, so that I can start writing a Note instantly without switching apps.
3. As a macOS user, I want to customize the global shortcut in Settings, so that I can avoid conflicts with `Cmd+J` in apps like Chrome, VS Code, or Slack when needed.
4. As a macOS user, I want the Capture Panel to hide automatically when I press `Esc`, press the global shortcut again, or click outside the panel, so that I can return to my previous app effortlessly.
5. As a Korean IME user, I want pressing `Esc` while composing a Hangul character to finish/cancel IME composition first rather than immediately hiding the Capture Panel, so that I do not lose in-progress input.
6. As a macOS user, I want to toggle Pinned State via a header button or `Cmd+Shift+P`, so that the Capture Panel stays floating above other apps while I take notes from a browser, PDF, or terminal.
7. As a macOS user, I want the Capture Panel to open at `560×420` centered on first launch, be resizable, and remember its last screen position and size across hide/show cycles and app relaunches, so that it always appears where I put it.
8. As a multi-monitor macOS user, I want the remembered Capture Panel frame to clamp back onto a visible screen if an external display is disconnected, so that the panel never opens off-screen.
9. As a macOS user, I want the Capture Panel to automatically follow macOS Light and Dark appearance, so that it blends natively with my desktop.
10. As a macOS user, I want a thin draggable header bar showing the Note's derived filename, save status, a New Note button, and a Pin toggle button, so that I can move the Capture Panel and see save feedback without visual clutter.
11. As a macOS user, I want to zoom editor text size with `Cmd+`, `Cmd-`, and `Cmd+0`, so that I can read and write comfortably on any display.
12. As a note-taker, I want Jot Note to automatically create and use `~/Documents/JotNote` as the default Note Folder on first launch, so that I can start taking Notes immediately with zero setup.
13. As a note-taker, I want to choose any local directory (such as an Obsidian vault or Git repo) as my Note Folder in Settings, so that all Notes live alongside my existing Markdown files.
14. As a note-taker, I want changing the Note Folder to leave existing Notes untouched in the previous folder and start a fresh Active Note in the newly chosen folder, so that I never risk unintended file moves or data loss.
15. As a note-taker, I want Jot Note to avoid creating a `.md` file until I type the first character, so that accidentally opening and closing the Capture Panel leaves no empty junk files behind.
16. As a note-taker, I want every edit to autosave atomically right away (short debounce plus immediate flush on hide, New Note, and quit), so that my Notes are always safe on disk without manual saving.
17. As a note-taker, I want closing and reopening the Capture Panel—or quitting and relaunching Jot Note—to restore my Active Note as long as its file still exists in the Note Folder, so that interrupting a thought never fragments it across multiple Notes.
18. As a note-taker, I want to press `Cmd+N` (or click New Note in the header or menu bar) to start a fresh empty Note, so that I explicitly control when one Note ends and the next begins. The red close button or `Cmd+W` in the Capture Panel saves the Note, hides the panel, and starts a fresh Note for next time; the file is kept.
19. As a note-taker, I want clearing all text from an Active Note and then starting a new Note or quitting to delete the empty `.md` file automatically, so that my Note Folder stays clean.
20. As a note-taker, I want a new Note's `.md` filename to be taken once from its opening H1 with Markdown syntax stripped (ADR 0005), so that my Notes have meaningful filenames that later edits never change.
21. As a note-taker, I want forbidden macOS and cross-platform characters (`/`, `:`, NUL, `\`, `*`, `?`, `"`, `<`, `>`, `|`), outer whitespace, and leading dots stripped/replaced, and the base filename capped at 200 UTF-8 bytes, so that Notes are always valid across APFS, iCloud, Git, and other operating systems.
22. As a note-taker, I want a Note without a usable opening H1 to be named `Untitled YYYY-MM-DD HH-mm-ss.md`, so that every non-empty Note always has a valid filename.
23. As a note-taker, I want filename collisions in the Note Folder to resolve automatically with numeric suffixes (` 2`, ` 3`, etc.) without treating the Active Note itself as a collision, so that saving never overwrites another Note.
24. As a Korean IME user, I want the H1 to become the filename only after IME composition ends and the caret leaves its line (~400ms debounce, plus flush on hide, New Note, and quit), so that typing Hangul never causes rename churn or disrupts character composition.
25. As a note-taker using external editors alongside Jot Note, I want external edits to the Active Note on disk to reload automatically when I am not actively typing (ignoring Jot Note's own writes), so that edits made in Obsidian or VS Code appear seamlessly.
26. As a note-taker, I want Jot Note to retain the Active Note's text in memory and re-save it on the next edit if the underlying `.md` file is deleted externally while open, so that I never lose work unexpectedly.
27. As a Markdown writer, I want Obsidian-style inline live preview inside a single native editor—showing raw Markdown on the active cursor line/block and rendered formatting on inactive lines/blocks—so that I get clean reading aesthetics with zero mode switching.
28. As a Markdown writer, I want inline live preview for headings (`#`–`######`), bold, italic, strikethrough, inline code, fenced code blocks, ordered/unordered lists, blockquotes, horizontal rules, and clickable links (single click on inactive line, `Cmd+Click` while editing), so that everyday Markdown looks crisp immediately.
29. As a task-oriented writer, I want clickable task checkboxes (`- [ ]` / `- [x]`) and a `Cmd+Enter` shortcut to toggle the current line's checkbox, so that I can manage quick checklists effortlessly. Formatting shortcuts toggle Markdown on the selection or the word at the caret: `Cmd+B` bold, `Cmd+I` italic, `Cmd+Shift+X` strikethrough, `Cmd+E` inline code; `Cmd+K` makes a link, filling in a URL from the clipboard. `Cmd+F`, `Cmd+G`, and `Cmd+Shift+G` find text in the Note.
30. As a Markdown writer, I want `Enter` on a list, checkbox, or blockquote line to auto-continue the prefix (and exit the list when pressing `Enter` on an empty item) and `Tab` / `Shift+Tab` to indent/outdent list items by 2 spaces, so that outlining feels effortless.
31. As a Markdown writer, I want GFM pipe tables (with left, center, and right alignment plus borders) to render cleanly when inactive and switch back to raw pipe Markdown when clicked or entered with the cursor, so that I can read and edit tables cleanly in plain Markdown.
32. As a Markdown writer, I want GFM footnotes (`[^id]` superscripts and `[^id]: ...` definitions) to render inline and jump to the matching definition line when clicked, so that references remain easy to follow.
33. As a Markdown writer, I want local images (relative to the Note Folder or absolute paths in `png`, `jpg`, `jpeg`, `gif`, `webp`, `heic`) and `https://` remote images referenced via `![]()` to render inline fitted to the Capture Panel width when inactive, so that visual notes display cleanly.
34. As a Markdown writer, I want pasting an image (`Cmd+V`) or dragging and dropping an image file into the Capture Panel to save it automatically as an Asset under the `assets/` subdirectory of the Note Folder and insert `![](assets/<filename>)`, so that capturing screenshots takes one step.
35. As a technical writer, I want inline LaTeX math (`$...$` with strict non-whitespace inner boundaries so currency values like `\$100` are not misparsed) and block LaTeX math (`$$...$$`) to render natively when inactive and switch to raw LaTeX when clicked or entered with the cursor, so that mathematical notes are legible without leaving Markdown.
36. As a macOS user, I want the menu bar menu to provide `Open Capture Panel (Cmd+J)`, `New Note (Cmd+N)`, `Open Note Folder (Cmd+Shift+O)`, `Settings... (Cmd+,)`, `Launch at Login`, and `Quit (Cmd+Q)`, so that every core action is one click away.
37. As a macOS user, I want a simple Settings window with only `Note Folder`, global shortcut configuration, and `Launch at Login`, so that configuration stays minimal and obvious.

## Implementation Decisions

- **Non-sandboxed macOS 14+ application (ADR-0001)**: Built as a non-sandboxed menu-bar-resident (`LSUIElement`) macOS app targeting macOS 14 Sonoma and newer, distributed directly rather than via the Mac App Store. Global shortcut registration uses Carbon's `RegisterEventHotKey` so no macOS Accessibility permission prompt is required.
- **SwiftPM project + `.app` packaging**: Structured as a Swift Package with a core library target (pure Swift + AppKit testable modules) and executable app target, paired with a repeatable script that assembles a runnable `JotNote.app` bundle with `Info.plist` (`LSUIElement = true`).
- **Domain module boundaries**:
  - **Note persistence & Active Note controller**: Owns `Note Folder` management, lazy creation, H1 filename derivation/sanitization/collision resolution, debounced atomic autosave & flush lifecycle, empty-Note cleanup, `Active Note` restoration across relaunches, disk watching for external edits/deletions (with self-write suppression), and `Asset` saving under `assets/`.
  - **Preferences & window state store**: Persists `Note Folder` path, global shortcut key/modifiers, last `Active Note` path, `Capture Panel` frame (with visible-screen clamping on restore), editor font size, and `Launch at Login` state (`SMAppService`).
  - **Native `NSTextView` inline live preview engine (ADR-0002)**: Keeps the backing text storage 100% pure Markdown at all times. Parses Markdown structure into active vs. inactive line/block ranges and applies visual styling and syntax-token hiding on inactive lines while strictly skipping all attribute/layout mutations whenever `hasMarkedText()` is true (preserving native macOS Korean IME composition).
  - **Rich inactive-block rendering**: Renders GFM tables, local/remote images, and LaTeX math (`$...$` / `$$...$$` via a pure-Swift math layout renderer such as `SwiftMath`) natively as inactive-block attachments/overlays; clicking or moving the cursor into a block immediately reveals its raw Markdown for editing.
  - **Editor command & ergonomics controller**: Handles `Enter` list/checkbox/blockquote continuation and exit, `Tab`/`Shift+Tab` 2-space list indentation, `Cmd+Enter` checkbox toggling, `Esc` IME-first dismissal, clickable checkboxes/links/footnotes, and `Cmd+V`/drag-and-drop image `Asset` insertion.
  - **App shell (Menu bar, Global Hotkey, Capture Panel, Settings)**: Thin AppKit/SwiftUI shell wiring `NSStatusItem`, `NSPanel` (`Pinned State`, blur auto-hide, thin draggable header bar), global shortcut listener, and the 3-setting Preferences window.

## Testing Decisions

- **What makes a good test**: Tests verify observable external behavior (actual `.md` files and `Asset` files on disk, attributed rendering states and backing Markdown text, cursor/editing transformations, IME guards) rather than private helper methods or internal parser ASTs.
- **Automated Test Seam 1 — Note persistence & Active Note controller**: Tested against real temporary directories on disk (no mocked filesystem). Only a deterministic debounce clock/scheduler and an in-memory preferences store are injected at the boundary. Covers lazy creation, H1 filename derivation/sanitization/200-byte UTF-8 truncation/fallback/collision numbering, atomic autosave & flush, empty-Note deletion, relaunch restoration, external edit reload (with self-write suppression), external deletion recovery, and `Asset` creation.
- **Automated Test Seam 2 — Native `NSTextView` inline live preview & editing controller**: Tested headless via `swift test` against real AppKit `NSTextStorage` / `NSTextView` instances. Covers active-line raw Markdown vs. inactive-line rendering across core Markdown, tables, footnotes, images, and LaTeX math (including currency false-positive rejection), Korean IME composition guarding (`hasMarkedText()`), smart `Enter` continuation/exit, `Tab`/`Shift+Tab` indentation, `Cmd+Enter` checkbox toggling, and link/footnote navigation target resolution.
- **Thin OS Shell Verification**: Global shortcut triggering, `LSUIElement` menu bar behavior, `Capture Panel` focus-loss hiding, `Pinned State`, multi-monitor frame clamping, and `SMAppService` Launch at Login are verified via a repeatable manual smoke test against the packaged `JotNote.app`.
- **Prior art**: Greenfield repository; test suites establish the project's initial testing conventions.

## Out of Scope

- Internal Note list, search sidebar, tags, or folder browser inside Jot Note (external tools like Finder, Obsidian, or VS Code handle browsing past Notes).
- App-managed database (SQLite, Core Data, SwiftData) or custom cloud sync engine.
- Mac App Store distribution and App Sandbox entitlements.
- WYSIWYG cell-by-cell table editors or visual LaTeX formula builders (clicking a table or math block switches to raw Markdown).
- ~~Multi-window editing (only one `Active Note` in one `Capture Panel` at a time).~~ Superseded: Note Windows are now in scope alongside the single Capture Panel; see `docs/adr/0003-single-capture-panel-plus-note-windows.md`.
- Non-image file attachments or PDF embedding.

## Further Notes

- Domain terminology is governed by `GLOSSARY.md` (`Note`, `Active Note`, `Note Folder`, `Capture Panel`, `Pinned State`, `Asset`).
- Architectural trade-offs are recorded in `docs/adr/0001-non-sandboxed-macos-app.md` and `docs/adr/0002-native-nstextview-live-preview.md`.
