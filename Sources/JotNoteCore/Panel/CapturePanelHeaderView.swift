import AppKit

/// Thin draggable header bar displayed at the top of the Capture Panel.
@MainActor
public final class CapturePanelHeaderView: NSView {
    public static let preferredHeight: CGFloat = 36

    public var onNewNote: (() -> Void)?
    public var onTogglePin: (() -> Void)?

    public let titleLabel: NSTextField
    public let statusLabel: NSTextField
    public let newNoteButton: NSButton
    public let pinButton: NSButton
    private let separatorView: NSBox
    private var currentTheme: AppTheme = .system
    private var isCurrentlyPinned = false

    public override init(frame frameRect: NSRect) {
        self.titleLabel = NSTextField(labelWithString: "Untitled")
        self.statusLabel = NSTextField(labelWithString: "")
        self.newNoteButton = NSButton()
        self.pinButton = NSButton()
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

    public override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }

    public func setNoteTitle(_ title: String) {
        titleLabel.stringValue = title
    }

    public func setSaveStatus(_ status: String) {
        statusLabel.stringValue = status
    }

    public func setPinned(_ isPinned: Bool) {
        isCurrentlyPinned = isPinned
        let palette = currentTheme.palette
        let symbolName = isPinned ? "pin.fill" : "pin"
        pinButton.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: isPinned ? "Unpin Panel" : "Pin Panel")
        pinButton.contentTintColor = isPinned ? palette.accent : palette.headerSecondary
        pinButton.toolTip = isPinned ? "Unpin Panel (⇧⌘P)" : "Pin Panel (⇧⌘P)"
        pinButton.setAccessibilityValue(isPinned ? "Pinned" : "Unpinned")
        pinButton.wantsLayer = true
        pinButton.layer?.cornerRadius = 5
        pinButton.layer?.backgroundColor = isPinned
            ? palette.accent.withAlphaComponent(0.14).cgColor
            : NSColor.clear.cgColor
    }

    public func applyTheme(_ theme: AppTheme) {
        currentTheme = theme
        let palette = theme.palette
        wantsLayer = true
        layer?.backgroundColor = palette.usesVibrancyBackground ? nil : palette.headerBackground.cgColor
        titleLabel.textColor = palette.headerTitle
        statusLabel.textColor = palette.headerSecondary
        newNoteButton.contentTintColor = palette.headerSecondary
        separatorView.fillColor = palette.separator
        setPinned(isCurrentlyPinned)
    }

    @objc private func handleNewNote() {
        onNewNote?()
    }

    @objc private func handleTogglePin() {
        onTogglePin?()
    }

    private func configureViews() {
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true

        titleLabel.font = .systemFont(ofSize: 12, weight: .medium)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        statusLabel.font = .systemFont(ofSize: 11, weight: .regular)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        configureHeaderButton(
            newNoteButton,
            symbolName: "square.and.pencil",
            accessibilityDescription: "New Note",
            toolTip: "New Note (⌘N)",
            action: #selector(handleNewNote)
        )
        configureHeaderButton(
            pinButton,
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

        addSubview(titleLabel)
        addSubview(statusLabel)
        addSubview(newNoteButton)
        addSubview(pinButton)
        addSubview(separatorView)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.preferredHeight),

            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: statusLabel.leadingAnchor, constant: -8),

            statusLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: newNoteButton.leadingAnchor, constant: -10),

            newNoteButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            newNoteButton.trailingAnchor.constraint(equalTo: pinButton.leadingAnchor, constant: -4),
            newNoteButton.widthAnchor.constraint(equalToConstant: 26),
            newNoteButton.heightAnchor.constraint(equalToConstant: 24),

            pinButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            pinButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            pinButton.widthAnchor.constraint(equalToConstant: 26),
            pinButton.heightAnchor.constraint(equalToConstant: 24),

            separatorView.leadingAnchor.constraint(equalTo: leadingAnchor),
            separatorView.trailingAnchor.constraint(equalTo: trailingAnchor),
            separatorView.bottomAnchor.constraint(equalTo: bottomAnchor),
            separatorView.heightAnchor.constraint(equalToConstant: 1)
        ])

        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        statusLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    private func configureHeaderButton(
        _ button: NSButton,
        symbolName: String,
        accessibilityDescription: String,
        toolTip: String,
        action: Selector
    ) {
        button.bezelStyle = .accessoryBarAction
        button.isBordered = false
        button.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: accessibilityDescription)
        button.imagePosition = .imageOnly
        button.contentTintColor = .secondaryLabelColor
        button.toolTip = toolTip
        button.target = self
        button.action = action
        button.translatesAutoresizingMaskIntoConstraints = false
    }
}
