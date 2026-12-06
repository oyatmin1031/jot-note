# 05: Native NSTextView inline live preview — core Markdown syntax and editing ergonomics

**What to build:** Core Obsidian-style inline live preview on AppKit `NSTextView` (per ADR-0002), keeping the backing text 100% pure Markdown while rendering inactive lines with typography and hidden syntax markers and revealing raw Markdown on the active cursor line. Includes clickable checkboxes (`- [ ]`/`- [x]` and `Cmd+Enter`), clickable links, Korean IME composition safety, `Esc` IME-first dismissal, `Enter` list/checkbox/blockquote auto-continuation and exit, and `Tab`/`Shift+Tab` 2-space list indentation.

**Blocked by:** 01: Menu bar app shell, global shortcut (Cmd+J), and Capture Panel tracer bullet

**Status:** ready-for-agent

- [ ] Backing text in `NSTextStorage` always remains exact plain Markdown; moving the cursor onto a line reveals its raw Markdown syntax, and moving off renders it formatted.
- [ ] Inactive lines render headings (`#`–`######`), bold (`**`), italic (`*`/`_`), strikethrough (`~~`), inline code (`` ` ``), fenced code blocks (`` ``` ``), ordered/unordered lists (`-`, `*`, `1.`), blockquotes (`>`), horizontal rules (`---`), and links (`[text](url)`), using system body font and monospaced code font.
- [ ] Task list checkboxes (`- [ ]` / `- [x]`) render as clickable checkboxes on inactive lines and toggle cleanly on click or via `Cmd+Enter` on the active line, updating the underlying Markdown text.
- [ ] Links open in the default browser on single click on an inactive line and on `Cmd+Click` while editing the active line.
- [ ] All live-preview styling and syntax-hiding passes are skipped while Korean/CJK IME composition (`hasMarkedText()`) is active and resume cleanly once composition commits.
- [ ] Pressing `Esc` while IME composition is active finishes/cancels composition without hiding the Capture Panel; pressing `Esc` with no active composition hides the panel.
- [ ] Pressing `Enter` on a non-empty list, checkbox, or blockquote line automatically inserts the matching prefix on the next line (incrementing ordered list numbers), and pressing `Enter` on an empty item exits the list/quote.
- [ ] Pressing `Tab` / `Shift+Tab` on list or checkbox lines indents/outdents by 2 spaces.
- [ ] Headless AppKit automated tests verify active-vs-inactive styling, backing Markdown integrity, IME composition guard, checkbox toggling, link resolution, and `Enter`/`Tab` ergonomics.
