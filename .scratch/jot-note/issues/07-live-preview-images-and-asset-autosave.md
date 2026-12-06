# 07: Inline live preview — image embedding (![]()) and Asset auto-save

**What to build:** Inline rendering of local and remote Markdown images inside the native `NSTextView` live preview, plus automatic Asset saving when pasting images (`Cmd+V`) or dragging and dropping image files into the Capture Panel.

**Blocked by:** 02: Note Folder, live autosave .md persistence, and Active Note lifecycle; 05: Native NSTextView inline live preview — core Markdown syntax and editing ergonomics

**Status:** ready-for-agent

- [ ] Inactive lines containing `![alt](path)` render local images (`png`, `jpg`, `jpeg`, `gif`, `webp`, `heic`) resolved relative to the Note Folder or via absolute path, scaled proportionally to fit the Capture Panel width.
- [ ] Inactive lines referencing `https://` image URLs load asynchronously, cache in memory, and render inline fitted to the panel width without blocking typing; failed loads degrade gracefully without crashing.
- [ ] Clicking a rendered image or moving the cursor onto its line reveals the raw `![alt](path)` Markdown for editing.
- [ ] Pasting image data from the clipboard (`Cmd+V`) or dragging and dropping an image file onto the Capture Panel saves it as an Asset under the `assets/` subdirectory of the Note Folder (creating `assets/` lazily and avoiding filename collisions) and inserts `![](assets/<filename>)` at the cursor.
- [ ] Automated tests verify Asset saving into `assets/` with collision avoidance, relative/absolute local image resolution, and Markdown insertion while keeping backing text pure Markdown.
