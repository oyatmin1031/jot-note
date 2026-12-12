import AppKit

/// Searchable list of a Note's headings, laid over the top right of the editor.
/// It is a view inside the window, not a popover: a popover takes key focus, which hides an unpinned Capture Panel.
@MainActor
final class HeadingListView: NSView, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private static let rowHeight: CGFloat = 26
    private static let searchHeight: CGFloat = 36
    private static let listInset: CGFloat = 5
    private static let maxVisibleRows = 12
    private static let indentPerLevel: CGFloat = 14

    var onChoose: ((HeadingOutline.Item) -> Void)?
    /// `Esc` was pressed.
    var onCancel: (() -> Void)?
    /// Focus moved elsewhere, e.g. by a click in the editor.
    var onFocusLost: (() -> Void)?

    let searchField = NSTextField(string: "")
    let tableView = NSTableView()
    private(set) var visibleItems: [HeadingOutline.Item] = []

    private let scrollView = NSScrollView()
    private let separator = NSBox()
    private let emptyLabel = NSTextField(labelWithString: "")
    private let outline: HeadingOutline
    private let currentItem: HeadingOutline.Item?
    private let topLevel: Int
    private var query = ""
    private let palette: ThemePalette

    init(outline: HeadingOutline, caretLocation: Int, palette: ThemePalette) {
        self.outline = outline
        self.currentItem = outline.item(at: caretLocation)
        self.topLevel = outline.items.map(\.level).min() ?? 1
        self.palette = palette
        super.init(frame: .zero)
        configureViews()
        showMatches()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        palette.windowBackground.setFill()
        path.fill()
        palette.separator.setStroke()
        path.stroke()
    }

    /// Keeps clicks on the list's own background from reaching the views below.
    override func mouseDown(with event: NSEvent) {}

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .arrow)
    }

    // MARK: Content

    func focusSearchField() {
        window?.makeFirstResponder(searchField)
        // `controlTextDidChange` stays silent while Hangul is being composed, so watch the text being edited itself.
        guard let storage = (searchField.currentEditor() as? NSTextView)?.textStorage else { return }
        NotificationCenter.default.addObserver(
            self, selector: #selector(searchTextDidChange), name: NSTextStorage.didProcessEditingNotification, object: storage
        )
    }

    @objc private func searchTextDidChange(_ notification: Notification) {
        // The field editor is shared with the window's other fields, such as the Note Title.
        guard let typed = searchField.currentEditor()?.string, typed != query else { return }
        query = typed
        showMatches()
    }

    private func showMatches() {
        visibleItems = outline.items(matching: query)
        tableView.reloadData()
        emptyLabel.stringValue = outline.items.isEmpty ? "No headings in this Note" : "No matching headings"
        emptyLabel.isHidden = !visibleItems.isEmpty

        let isFiltering = !query.trimmingCharacters(in: .whitespaces).isEmpty
        let current = isFiltering ? nil : currentItem.flatMap { visibleItems.firstIndex(of: $0) }
        select(row: current ?? 0)
    }

    private func select(row: Int) {
        guard visibleItems.indices.contains(row) else { return }
        tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        tableView.scrollRowToVisible(row)
    }

    private func choose(row: Int) {
        guard visibleItems.indices.contains(row) else { return }
        onChoose?(visibleItems[row])
    }

    @objc private func rowClicked() {
        choose(row: tableView.clickedRow)
    }

    // MARK: NSTextFieldDelegate

    func controlTextDidEndEditing(_ obj: Notification) {
        onFocusLost?()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.moveUp(_:)):
            select(row: max(tableView.selectedRow - 1, 0))
        case #selector(NSResponder.moveDown(_:)):
            select(row: min(tableView.selectedRow + 1, visibleItems.count - 1))
        case #selector(NSResponder.insertNewline(_:)):
            choose(row: tableView.selectedRow)
        case #selector(NSResponder.cancelOperation(_:)):
            onCancel?()
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)):
            break
        default:
            return false
        }
        return true
    }

    // MARK: NSTableView

    func numberOfRows(in tableView: NSTableView) -> Int {
        visibleItems.count
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        HeadingRowView(selectionColor: palette.accent.withAlphaComponent(0.16))
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = visibleItems[row]
        let title = NSTextField(labelWithString: item.title)
        title.font = .systemFont(ofSize: 12, weight: item.level == topLevel ? .semibold : .regular)
        title.textColor = palette.headerTitle
        title.lineBreakMode = .byTruncatingTail
        title.toolTip = item.title
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let level = NSTextField(labelWithString: "H\(item.level)")
        level.font = .systemFont(ofSize: 10, weight: .medium)
        level.textColor = palette.headerSecondary
        level.setContentHuggingPriority(.required, for: .horizontal)

        let cell = NSTableCellView()
        cell.textField = title
        for label in [title, level] {
            label.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(label)
        }
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(
                equalTo: cell.leadingAnchor,
                constant: 8 + CGFloat(item.level - topLevel) * Self.indentPerLevel
            ),
            title.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            level.leadingAnchor.constraint(greaterThanOrEqualTo: title.trailingAnchor, constant: 8),
            level.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8),
            level.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }

    // MARK: Layout

    private func configureViews() {
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.22)
        shadow.shadowBlurRadius = 12
        shadow.shadowOffset = NSSize(width: 0, height: -3)
        self.shadow = shadow

        searchField.isBordered = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.usesSingleLineMode = true
        searchField.cell?.isScrollable = true
        searchField.font = .systemFont(ofSize: 13)
        searchField.textColor = palette.headerTitle
        searchField.placeholderAttributedString = NSAttributedString(
            string: "Go to heading",
            attributes: [.foregroundColor: palette.headerSecondary, .font: NSFont.systemFont(ofSize: 13)]
        )
        searchField.setAccessibilityLabel("Go to heading")
        searchField.delegate = self

        separator.boxType = .custom
        separator.borderWidth = 0
        separator.fillColor = palette.separator

        tableView.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("heading")))
        tableView.headerView = nil
        tableView.style = .plain
        tableView.backgroundColor = .clear
        tableView.rowHeight = Self.rowHeight
        tableView.intercellSpacing = .zero
        tableView.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        // The search field keeps focus, so typing and the arrow keys go on working after a click.
        tableView.refusesFirstResponder = true
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.action = #selector(rowClicked)
        tableView.setAccessibilityLabel("Headings")

        scrollView.documentView = tableView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true

        emptyLabel.font = .systemFont(ofSize: 12)
        emptyLabel.textColor = palette.headerSecondary

        for view in [searchField, separator, scrollView, emptyLabel] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }

        // Sized for the whole outline, so the list does not jump around while filtering.
        let rows = min(max(outline.items.count, 1), Self.maxVisibleRows)
        let listHeight = scrollView.heightAnchor.constraint(equalToConstant: CGFloat(rows) * Self.rowHeight)
        listHeight.priority = .defaultHigh
        NSLayoutConstraint.activate([
            searchField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 11),
            searchField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -11),
            searchField.centerYAnchor.constraint(equalTo: topAnchor, constant: Self.searchHeight / 2),

            separator.topAnchor.constraint(equalTo: topAnchor, constant: Self.searchHeight),
            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            separator.heightAnchor.constraint(equalToConstant: 1),

            scrollView.topAnchor.constraint(equalTo: separator.bottomAnchor, constant: Self.listInset),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.listInset),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.listInset),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Self.listInset),
            listHeight,

            emptyLabel.leadingAnchor.constraint(equalTo: searchField.leadingAnchor, constant: 2),
            emptyLabel.centerYAnchor.constraint(equalTo: scrollView.topAnchor, constant: Self.rowHeight / 2)
        ])
    }
}

/// Table row with a rounded, theme-colored selection that does not depend on table focus.
private final class HeadingRowView: NSTableRowView {
    private let selectionColor: NSColor

    init(selectionColor: NSColor) {
        self.selectionColor = selectionColor
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func drawSelection(in dirtyRect: NSRect) {
        selectionColor.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).fill()
    }

    /// Keeps the row's labels in their own colors when selected.
    override var interiorBackgroundStyle: NSView.BackgroundStyle {
        .normal
    }
}
