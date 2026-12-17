import AppKit

/// Which window a header belongs to; decides which buttons it shows and their tooltips.
public enum NoteHeaderRole {
    case capturePanel
    case noteWindow
}

/// Note Title field that leaves the mouse to the header until it is being edited.
/// `NSWindow` focuses a clicked text field before its `mouseDown`, so the field must not be hit at all:
/// it spans most of the header and would otherwise leave little room to grab the window.
final class NoteTitleField: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? {
        currentEditor() == nil ? nil : super.hitTest(point)
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        window?.invalidateCursorRects(for: self)
        return accepted
    }

    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        window?.invalidateCursorRects(for: self)
    }

    override func resetCursorRects() {
        if currentEditor() != nil {
            super.resetCursorRects()
        } else {
            addCursorRect(bounds, cursor: .arrow)
        }
    }
}

/// Thin draggable header bar displayed at the top of the Capture Panel and of each Note Window.
/// Its title is an editable Note Title field: an untitled Note shows its H1 as the placeholder.
@MainActor
public final class CapturePanelHeaderView: NSView, NSTextFieldDelegate {
    public static let preferredHeight: CGFloat = 36
    /// Center of the window's own close button, which sits on top of the header.
    static let closeButtonCenterX: CGFloat = 20
    private static let titleLeading: CGFloat = 36

    public var onNewNote: (() -> Void)?
    public var onTogglePin: (() -> Void)?
    public var onNewNoteWindow: (() -> Void)?
    var onToggleHeadingList: (() -> Void)?
    public var onToggleTranslucency: (() -> Void)?
    /// Called with the typed title when the user commits a change (`Enter` or focus loss); empty means the opening H1.
    public var onTitleCommitted: ((String) -> Void)?
    /// Called when title editing ends by `Enter` or `Esc`, so the owner can return focus to the editor.
    public var onTitleEditingFinished: (() -> Void)?

    public let titleField: NSTextField
    public let statusLabel: NSTextField
    public var headingsButton: NSButton { headingsHeaderButton }
    public var newNoteButton: NSButton { newNoteHeaderButton }
    public var newNoteWindowButton: NSButton { newNoteWindowHeaderButton }
    public var translucencyButton: NSButton { translucencyHeaderButton }
    public var pinButton: NSButton { pinHeaderButton }
    private let headingsHeaderButton = HeaderButton()
    private let newNoteHeaderButton = HeaderButton()
    private let newNoteWindowHeaderButton = HeaderButton()
    private let translucencyHeaderButton = HeaderButton()
    private let pinHeaderButton = HeaderButton()
    private var isCurrentlyTranslucent = false
    private var titleValueAtEditStart: String?
    private var latestTitle: (baseName: String, isExplicit: Bool)?
    private var role: NoteHeaderRole = .capturePanel
    private var placeholderText = "Untitled"
    private var newNoteWindowWidthConstraint: NSLayoutConstraint?
    private var newNoteWindowSpacingConstraint: NSLayoutConstraint?
    private let separatorView: NSBox
    private var currentTheme: AppTheme = .system
    private var isCurrentlyPinned = false

    public override init(frame frameRect: NSRect) {
        self.titleField = NoteTitleField(string: "")
        self.statusLabel = NSTextField(labelWithString: "")
        self.separatorView = NSBox()
        super.init(frame: frameRect)
        configureViews()
    }

    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override var mouseDownCanMoveWindow: Bool {
        true
    }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    /// Drags the window, or starts editing when the title is double-clicked.
    public override func mouseDown(with event: NSEvent) {
        let isOnTitle = titleField.frame.contains(convert(event.locationInWindow, from: nil))
        if event.clickCount == 2, isOnTitle {
            window?.makeFirstResponder(titleField)
        } else {
            window?.performDrag(with: event)
        }
    }

    /// Shows a Note Title: explicit titles fill the field, pending ones appear as the dimmed placeholder.
    /// While the user is editing the field, it is shown once editing ends.
    public func setNoteTitle(_ baseName: String, isExplicit: Bool) {
        latestTitle = (baseName, isExplicit)
        if titleField.currentEditor() == nil {
            showLatestTitle()
        }
    }

    private func showLatestTitle() {
        guard let (baseName, isExplicit) = latestTitle else { return }
        titleField.stringValue = isExplicit ? baseName : ""
        setPlaceholder(isExplicit ? "" : baseName)
    }

    /// The title as the user sees it (field text, or the derived placeholder when empty).
    public var displayedTitle: String {
        titleField.stringValue.isEmpty ? placeholderText : titleField.stringValue
    }

    public func configure(role: NoteHeaderRole) {
        self.role = role
        newNoteWindowButton.isHidden = role != .capturePanel
        newNoteWindowWidthConstraint?.constant = role == .capturePanel ? HeaderButton.size.width : 0
        newNoteWindowSpacingConstraint?.constant = role == .capturePanel ? -4 : 0
        newNoteButton.toolTip = role == .capturePanel ? "New Note (⌘N)" : "New Note Window (⌘N)"
        setPinned(isCurrentlyPinned)
        setTranslucentWhenInactive(isCurrentlyTranslucent)
    }

    private func setPlaceholder(_ text: String) {
        placeholderText = text
        titleField.placeholderAttributedString = NSAttributedString(
            string: text,
            attributes: [
                .foregroundColor: currentTheme.palette.headerSecondary,
                .font: titleField.font ?? NSFont.systemFont(ofSize: 12, weight: .medium)
            ]
        )
    }

    // MARK: NSTextFieldDelegate

    public func controlTextDidBeginEditing(_ obj: Notification) {
        titleValueAtEditStart = titleField.stringValue
    }

    public func controlTextDidEndEditing(_ obj: Notification) {
        let start = titleValueAtEditStart ?? ""
        titleValueAtEditStart = nil
        let committed = titleField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if committed != start.trimmingCharacters(in: .whitespacesAndNewlines) {
            onTitleCommitted?(committed)
        }
        // The committed title may have been changed, refused or numbered.
        showLatestTitle()
    }

    public func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            titleField.stringValue = titleValueAtEditStart ?? titleField.stringValue
            titleValueAtEditStart = titleField.stringValue
            onTitleEditingFinished?()
            return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            onTitleEditingFinished?()
            return true
        }
        return false
    }

    public func setSaveStatus(_ status: String) {
        statusLabel.stringValue = status
    }

    public func setPinned(_ isPinned: Bool) {
        isCurrentlyPinned = isPinned
        let symbolName = isPinned ? "pin.fill" : "pin"
        pinButton.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: isPinned ? "Unpin Panel" : "Pin Panel")
        pinHeaderButton.isOn = isPinned
        let noun = role == .capturePanel ? "Panel" : "Window"
        pinButton.toolTip = isPinned ? "Unpin \(noun) (⇧⌘P)" : "Pin \(noun) (⇧⌘P)"
        pinButton.setAccessibilityValue(isPinned ? "Pinned" : "Unpinned")
    }

    func setHeadingListOpen(_ isOpen: Bool) {
        headingsHeaderButton.isOn = isOpen
        headingsButton.setAccessibilityValue(isOpen ? "On" : "Off")
    }

    public func setTranslucentWhenInactive(_ isOn: Bool) {
        isCurrentlyTranslucent = isOn
        let noun = role == .capturePanel ? "Panel" : "Window"
        translucencyButton.image = NSImage(
            systemSymbolName: isOn ? "circle.lefthalf.filled" : "circle",
            accessibilityDescription: "Translucent When Inactive"
        )
        translucencyHeaderButton.isOn = isOn
        translucencyButton.toolTip = isOn
            ? "\(noun) fades when not focused — click to keep it opaque"
            : "Fade \(noun.lowercased()) when not focused"
        translucencyButton.setAccessibilityValue(isOn ? "On" : "Off")
    }

    public func applyTheme(_ theme: AppTheme) {
        currentTheme = theme
        let palette = theme.palette
        wantsLayer = true
        layer?.backgroundColor = palette.usesVibrancyBackground ? nil : palette.headerBackground.cgColor
        titleField.textColor = palette.headerTitle
        setPlaceholder(placeholderText)
        statusLabel.textColor = palette.headerSecondary
        headerButtons.forEach { $0.palette = palette }
        separatorView.fillColor = palette.separator
    }

    private var headerButtons: [HeaderButton] {
        [headingsHeaderButton, newNoteHeaderButton, newNoteWindowHeaderButton, translucencyHeaderButton, pinHeaderButton]
    }

    /// Drops hover highlights when the window hides or loses focus.
    func clearButtonHover() {
        headerButtons.forEach { $0.clearHover() }
    }

    @objc private func handleToggleTranslucency() {
        onToggleTranslucency?()
    }

    /// Commits a title still being edited, as clicking the window's close button does not take focus from it.
    func commitTitleEditing() {
        if titleField.currentEditor() != nil {
            window?.makeFirstResponder(nil)
        }
    }

    @objc private func handleToggleHeadingList() {
        onToggleHeadingList?()
    }

    @objc private func handleNewNote() {
        onNewNote?()
    }

    @objc private func handleNewNoteWindow() {
        onNewNoteWindow?()
    }

    @objc private func handleTogglePin() {
        onTogglePin?()
    }

    private func configureViews() {
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true

        titleField.font = .systemFont(ofSize: 12, weight: .medium)
        titleField.textColor = .labelColor
        titleField.isBordered = false
        titleField.isBezeled = false
        titleField.drawsBackground = false
        titleField.focusRingType = .none
        titleField.isEditable = true
        titleField.isSelectable = true
        titleField.usesSingleLineMode = true
        titleField.cell?.isScrollable = true
        titleField.lineBreakMode = .byTruncatingTail
        titleField.toolTip = "Double-click to edit the Note Title — leave empty to use the opening H1"
        titleField.delegate = self
        titleField.translatesAutoresizingMaskIntoConstraints = false
        setPlaceholder("Untitled")

        statusLabel.font = .systemFont(ofSize: 11, weight: .regular)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        configureHeaderButton(
            headingsHeaderButton,
            symbolName: "list.bullet.indent",
            accessibilityDescription: "Go to Heading",
            toolTip: "Go to Heading (⌘R)",
            action: #selector(handleToggleHeadingList)
        )
        setHeadingListOpen(false)
        configureHeaderButton(
            newNoteHeaderButton,
            symbolName: "square.and.pencil",
            accessibilityDescription: "New Note",
            toolTip: "New Note (⌘N)",
            action: #selector(handleNewNote)
        )
        configureHeaderButton(
            newNoteWindowHeaderButton,
            symbolName: "macwindow.badge.plus",
            accessibilityDescription: "New Note Window",
            toolTip: "New Note Window (⇧⌘N)",
            action: #selector(handleNewNoteWindow)
        )
        configureHeaderButton(
            translucencyHeaderButton,
            symbolName: "circle",
            accessibilityDescription: "Translucent When Inactive",
            toolTip: "Fade when not focused",
            action: #selector(handleToggleTranslucency)
        )
        configureHeaderButton(
            pinHeaderButton,
            symbolName: "pin",
            accessibilityDescription: "Pin Panel",
            toolTip: "Pin Panel (⇧⌘P)",
            action: #selector(handleTogglePin)
        )
        setPinned(false)

        separatorView.boxType = .custom
        separatorView.borderWidth = 0
        separatorView.fillColor = AppTheme.system.palette.separator
        separatorView.translatesAutoresizingMaskIntoConstraints = false

        addSubview(titleField)
        addSubview(statusLabel)
        addSubview(headingsButton)
        addSubview(newNoteButton)
        addSubview(newNoteWindowButton)
        addSubview(translucencyButton)
        addSubview(pinButton)
        addSubview(separatorView)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.preferredHeight),

            titleField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.titleLeading),
            titleField.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleField.trailingAnchor.constraint(lessThanOrEqualTo: statusLabel.leadingAnchor, constant: -8),
            titleField.widthAnchor.constraint(greaterThanOrEqualToConstant: 80),

            statusLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: headingsButton.leadingAnchor, constant: -10),

            headingsButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            headingsButton.trailingAnchor.constraint(equalTo: newNoteButton.leadingAnchor, constant: -4),
            headingsButton.widthAnchor.constraint(equalToConstant: HeaderButton.size.width),
            headingsButton.heightAnchor.constraint(equalToConstant: HeaderButton.size.height),

            newNoteButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            newNoteButton.trailingAnchor.constraint(equalTo: newNoteWindowButton.leadingAnchor, constant: -4),
            newNoteButton.widthAnchor.constraint(equalToConstant: HeaderButton.size.width),
            newNoteButton.heightAnchor.constraint(equalToConstant: HeaderButton.size.height),

            newNoteWindowButton.centerYAnchor.constraint(equalTo: centerYAnchor),

            newNoteWindowButton.heightAnchor.constraint(equalToConstant: HeaderButton.size.height),

            pinButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            pinButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            pinButton.widthAnchor.constraint(equalToConstant: HeaderButton.size.width),
            pinButton.heightAnchor.constraint(equalToConstant: HeaderButton.size.height),

            separatorView.leadingAnchor.constraint(equalTo: leadingAnchor),
            separatorView.trailingAnchor.constraint(equalTo: trailingAnchor),
            separatorView.bottomAnchor.constraint(equalTo: bottomAnchor),
            separatorView.heightAnchor.constraint(equalToConstant: 1)
        ])

        let newNoteWindowWidth = newNoteWindowButton.widthAnchor.constraint(equalToConstant: HeaderButton.size.width)
        let newNoteWindowSpacing = newNoteWindowButton.trailingAnchor.constraint(equalTo: translucencyButton.leadingAnchor, constant: -4)
        NSLayoutConstraint.activate([
            translucencyButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            translucencyButton.trailingAnchor.constraint(equalTo: pinButton.leadingAnchor, constant: -4),
            translucencyButton.widthAnchor.constraint(equalToConstant: HeaderButton.size.width),
            translucencyButton.heightAnchor.constraint(equalToConstant: HeaderButton.size.height)
        ])
        NSLayoutConstraint.activate([newNoteWindowWidth, newNoteWindowSpacing])
        newNoteWindowWidthConstraint = newNoteWindowWidth
        newNoteWindowSpacingConstraint = newNoteWindowSpacing

        titleField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        statusLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    private func configureHeaderButton(
        _ button: HeaderButton,
        symbolName: String,
        accessibilityDescription: String,
        toolTip: String,
        action: Selector
    ) {
        button.bezelStyle = .accessoryBarAction
        button.isBordered = false
        button.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: accessibilityDescription)
        button.imagePosition = .imageOnly
        button.palette = currentTheme.palette
        button.toolTip = toolTip
        button.target = self
        button.action = action
        button.translatesAutoresizingMaskIntoConstraints = false
    }
}
