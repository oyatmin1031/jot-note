# 08: Inline live preview — LaTeX math ($...$ and $$...$$) native rendering

**What to build:** Native Swift rendering of inline LaTeX math (`$...$`) and display block math (`$$...$$`) inside the `NSTextView` inline live preview (via a pure-Swift math renderer such as `SwiftMath`), switching back to raw LaTeX Markdown on click or cursor entry and guarding against false positives on ordinary currency expressions.

**Blocked by:** 05: Native NSTextView inline live preview — core Markdown syntax and editing ergonomics

**Status:** resolved

- [x] Inline math `$...$` renders natively on inactive lines only when the opening `$` is not followed by whitespace and the closing `$` is not preceded by whitespace, so currency text like `$100 and $200` is never misparsed as math.
- [x] Display math blocks delimited by `$$...$$` render natively as centered math blocks when the cursor is outside the block.
- [x] Rendered math adapts cleanly to macOS Light and Dark appearance and scales with the editor's current font size.
- [x] Clicking a rendered inline or block math expression or moving the cursor into its range reveals the raw LaTeX Markdown for editing; malformed LaTeX degrades gracefully to styled raw text without crashing.
- [x] Headless automated tests verify inline/block LaTeX detection, currency false-positive rejection, active/inactive transitions, and graceful handling of invalid LaTeX input.

## Comments

- Implemented on `ticket/08-latex-math` (`025de91`) and merged into `feat/jot-note-v1` at `6a0c35f`. Verified after two-axis code review fixes (`5c62ba6`).
