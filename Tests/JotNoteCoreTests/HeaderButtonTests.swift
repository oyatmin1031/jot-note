import AppKit
import Testing
@testable import JotNoteCore

@MainActor
@Suite("Header buttons and link color")
struct HeaderButtonTests {
    private func makePanel() -> CapturePanel {
        let panel = CapturePanel(contentRect: NSRect(x: 0, y: 0, width: 480, height: 300))
        panel.applyTheme(.flexokiLight)
        return panel
    }

    @Test("Every header button has the same size, on or off")
    func buttonsShareOneSize() {
        let panel = makePanel()
        let header = panel.headerView
        for isOn in [false, true] {
            header.setPinned(isOn)
            header.setTranslucentWhenInactive(isOn)
            panel.contentView?.layoutSubtreeIfNeeded()
            for button in [header.headingsButton, header.newNoteButton, header.newNoteWindowButton, header.translucencyButton, header.pinButton] {
                #expect(button.frame.size == HeaderButton.size)
            }
        }
    }

    @Test("Hover highlights a button until the window loses focus")
    func hover() throws {
        let panel = makePanel()
        let button = try #require(panel.headerView.newNoteButton as? HeaderButton)
        let event = try #require(NSEvent.enterExitEvent(
            with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
            context: nil, eventNumber: 0, trackingNumber: 0, userData: nil
        ))
        #expect(button.backgroundFill == nil)
        button.mouseEntered(with: event)
        #expect(button.backgroundFill != nil)
        #expect(button.contentTintColor == AppTheme.flexokiLight.palette.headerTitle)
        panel.resignKey()
        #expect(button.backgroundFill == nil)
        #expect(button.contentTintColor == AppTheme.flexokiLight.palette.headerSecondary)
    }

    @Test("The window's close button stays centered in the header after resizes and theme changes")
    func closeButtonPosition() throws {
        let panel = makePanel()
        let button = try #require(panel.standardWindowButton(.closeButton))
        let changes: [() -> Void] = [
            {},
            { panel.setContentSize(NSSize(width: 700, height: 500)) },
            { panel.applyTheme(.catppuccinMocha) }
        ]
        for change in changes {
            change()
            panel.layoutIfNeeded()
            let frame = button.convert(button.bounds, to: panel.headerView)
            #expect(!button.isHidden)
            #expect(abs(frame.midY - panel.headerView.bounds.midY) <= 0.5)
            #expect(abs(frame.midX - CapturePanelHeaderView.closeButtonCenterX) <= 0.5)
        }
    }

    @Test("Links use the theme's color", arguments: AppTheme.allCases)
    func linkColor(theme: AppTheme) {
        let panel = makePanel()
        panel.applyTheme(theme)
        #expect(panel.editorView.linkTextAttributes?[.foregroundColor] as? NSColor == theme.palette.link)
    }
}
