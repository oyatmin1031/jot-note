# 06: Inline live preview — GFM tables and footnotes

**What to build:** Extends the native `NSTextView` inline live preview engine to render inactive GFM pipe tables (with column alignment and borders) and GFM footnotes (`[^id]` superscripts linking to `[^id]: ...` definitions), while switching seamlessly back to raw Markdown when clicked or entered with the cursor.

**Blocked by:** 05: Native NSTextView inline live preview — core Markdown syntax and editing ergonomics

**Status:** ready-for-agent

- [ ] GFM pipe tables (`| Header | ... |` with alignment divider row `| --- | :---: | ---: |`) render natively as bordered, column-aligned tables when the cursor is outside the table block.
- [ ] Clicking a rendered table or moving the cursor into the table range switches the block back to raw pipe Markdown for editing without corrupting surrounding text, undo history, or IME state.
- [ ] Inline footnote references (`[^id]`) render as styled superscripts on inactive lines, and clicking a reference scrolls and moves the cursor to the matching `[^id]: ...` definition line.
- [ ] Footnote definition lines (`[^id]: ...`) render with distinct footnote styling on inactive lines and reveal raw Markdown when active.
- [ ] Headless AppKit automated tests verify GFM table detection, alignment parsing, active/inactive switching, and footnote reference-to-definition resolution.
