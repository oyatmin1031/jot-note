import AppKit
import Carbon.HIToolbox
import SwiftUI

private final class SettingsWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let chars = event.charactersIgnoringModifiers?.lowercased()
        if flags == [.command], chars == "w" || Int(event.keyCode) == kVK_ANSI_W {
            performClose(nil)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// Manages the single non-modal `Settings` window hosting `SettingsView`.
@MainActor
public final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private let model: SettingsModel
    private let activateApp: @MainActor () -> Void
    private var hasCentered = false

    public init(
        model: SettingsModel,
        activateApp: (@MainActor () -> Void)? = nil
    ) {
        self.model = model
        self.activateApp = activateApp ?? { NSApp.activate(ignoringOtherApps: true) }

        let hostingView = NSHostingView(rootView: SettingsView(model: model))
        let fittingSize = hostingView.fittingSize
        let window = SettingsWindow(
            contentRect: NSRect(origin: .zero, size: fittingSize),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Settings"
        window.contentView = hostingView
        window.isReleasedWhenClosed = false
        window.setContentSize(fittingSize)

        super.init(window: window)
        window.delegate = self
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func showSettings() {
        model.refresh()
        guard let window else { return }
        if !hasCentered {
            window.center()
            hasCentered = true
        }
        activateApp()
        window.makeKeyAndOrderFront(nil)
    }

    public func windowWillClose(_ notification: Notification) {
        model.resumeGlobalHotkeyAfterRecording()
    }
}
