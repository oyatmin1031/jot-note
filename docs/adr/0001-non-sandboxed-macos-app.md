# Non-sandboxed macOS app (no Mac App Store distribution)

Jot Note is built and distributed as a non-sandboxed macOS application rather than a Mac App Store app. This trades away App Store distribution in favor of frictionless global hotkey registration and direct read/write access to any user-chosen Note Folder without security-scoped bookmark restrictions or App Sandbox entitlements.

## Considered Options

- **Non-sandboxed direct distribution** (chosen): Direct filesystem access to any Note Folder (including Obsidian vaults, iCloud folders, or Git repos) and straightforward global shortcut registration.
- **Mac App Store (App Sandbox)**: Easier installation for end users, but complicates arbitrary folder watching/renaming and global shortcut APIs.
