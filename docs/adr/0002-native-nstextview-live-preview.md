# Native AppKit NSTextView for inline live preview

Jot Note implements Obsidian-style inline live preview natively on AppKit's `NSTextView` instead of embedding `WKWebView` with CodeMirror 6. Keeping the editor 100% native Swift delivers instant launch latency, a minimal memory footprint (~20–40 MB), and first-class macOS Korean IME composition stability (guarding all attribute/syntax-hiding passes when `hasMarkedText()` is active). Rich blocks included in v1—GFM tables, local/remote images, LaTeX math (`$...$` / `$$...$$` via a native Swift math renderer such as `SwiftMath`), and GFM footnotes—are rendered natively as inactive-block attachments/overlays while keeping the backing text pure markdown; clicking or moving the cursor into a block switches it back to raw markdown editing rather than offering WYSIWYG cell/formula editors.

## Considered Options

- **Native `NSTextView`** (chosen): Pure Swift, fast startup, low RAM, native macOS text behavior and Korean IME handling; syntax tokens are hidden/styled on inactive lines and rich blocks render natively when inactive, switching to raw markdown on focus.
- **`WKWebView` + CodeMirror 6 + KaTeX**: Battle-tested Obsidian-grade block widgets and table/LaTeX rendering out of the box, but adds a bundled JS/HTML runtime, higher memory usage (~100–150 MB), and a Swift–JS persistence bridge.
