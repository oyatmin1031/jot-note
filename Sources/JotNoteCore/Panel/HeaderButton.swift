import AppKit

/// Icon button for the window header. Draws its own rounded background for hover, pressed and on states, so every
/// button is the same size whatever its symbol, and colors follow the current appearance.
@MainActor
final class HeaderButton: NSButton {
    static let size = NSSize(width: 26, height: 24)
    private static let cornerRadius: CGFloat = 5

    var palette: ThemePalette = .system {
        didSet { refresh() }
    }

    /// Marks a toggle that is switched on: accent-colored icon and background.
    var isOn = false {
        didSet { refresh() }
    }

    private(set) var isHovered = false {
        didSet { refresh() }
    }

    private var hoverArea: NSTrackingArea?

    /// The symbol's own alignment insets would stretch the button past its constraints.
    override var alignmentRectInsets: NSEdgeInsets {
        NSEdgeInsetsZero
    }

    var backgroundFill: NSColor? {
        let isPressed = cell?.isHighlighted == true
        if isOn {
            return palette.accent.withAlphaComponent(isPressed ? 0.26 : isHovered ? 0.2 : 0.14)
        }
        guard isPressed || isHovered else { return nil }
        return palette.headerTitle.withAlphaComponent(isPressed ? 0.14 : 0.08)
    }

    override func draw(_ dirtyRect: NSRect) {
        if let backgroundFill {
            backgroundFill.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: Self.cornerRadius, yRadius: Self.cornerRadius).fill()
        }
        super.draw(dirtyRect)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard hoverArea == nil else { return }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self
        )
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
    }

    /// A window that hides or loses focus under the pointer gets no `mouseExited`.
    func clearHover() {
        isHovered = false
    }

    private func refresh() {
        contentTintColor = isOn ? palette.accent : isHovered ? palette.headerTitle : palette.headerSecondary
        needsDisplay = true
    }
}
