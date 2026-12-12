import AppKit

/// The main menu. Jot Note has no visible menu bar of its own, but AppKit still routes these keyboard shortcuts through
/// it to the focused view, and matches them by physical key under Hangul and other non-Latin input sources.
@MainActor
public enum EditorMainMenu {
    public static func make() -> NSMenu {
        let mainMenu = NSMenu()

        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Jot Note", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        add(appMenu, to: mainMenu)

        let editMenu = NSMenu(title: "Edit")
        addItem("Undo", Selector(("undo:")), "z", to: editMenu)
        addItem("Redo", Selector(("redo:")), "z", [.command, .shift], to: editMenu)
        editMenu.addItem(.separator())
        addItem("Cut", #selector(NSText.cut(_:)), "x", to: editMenu)
        addItem("Copy", #selector(NSText.copy(_:)), "c", to: editMenu)
        addItem("Paste", #selector(NSText.paste(_:)), "v", to: editMenu)
        addItem("Select All", #selector(NSText.selectAll(_:)), "a", to: editMenu)
        editMenu.addItem(.separator())
        // Handled by the window, so finding also works while the search field or Note Title has focus.
        let find = #selector(NoteEditorPanel.performEditorFindAction(_:))
        addItem("Find...", find, "f", to: editMenu).tag = NSTextFinder.Action.showFindInterface.rawValue
        addItem("Find Next", find, "g", to: editMenu).tag = NSTextFinder.Action.nextMatch.rawValue
        addItem("Find Previous", find, "g", [.command, .shift], to: editMenu).tag = NSTextFinder.Action.previousMatch.rawValue
        addItem("Go to Heading...", #selector(NoteEditorPanel.toggleHeadingList(_:)), "r", to: editMenu)
        add(editMenu, to: mainMenu)

        let formatMenu = NSMenu(title: "Format")
        addItem("Bold", #selector(NoteEditorView.toggleMarkdownBold(_:)), "b", to: formatMenu)
        addItem("Italic", #selector(NoteEditorView.toggleMarkdownItalic(_:)), "i", to: formatMenu)
        addItem("Strikethrough", #selector(NoteEditorView.toggleMarkdownStrikethrough(_:)), "x", [.command, .shift], to: formatMenu)
        addItem("Inline Code", #selector(NoteEditorView.toggleMarkdownInlineCode(_:)), "e", to: formatMenu)
        addItem("Link", #selector(NoteEditorView.insertMarkdownLink(_:)), "k", to: formatMenu)
        add(formatMenu, to: mainMenu)

        return mainMenu
    }

    private static func add(_ submenu: NSMenu, to menu: NSMenu) {
        let item = NSMenuItem()
        item.submenu = submenu
        menu.addItem(item)
    }

    @discardableResult
    private static func addItem(
        _ title: String,
        _ action: Selector,
        _ key: String,
        _ modifiers: NSEvent.ModifierFlags = .command,
        to menu: NSMenu
    ) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        return item
    }
}
