import AppKit
import Testing
@testable import JotNoteCore

@Suite("CapturePanelLayout & CapturePanelController")
@MainActor
struct CapturePanelTests {
    private final class SpyWorkspaceFocusAdapter: WorkspaceFocusAdapter {
        var frontmostPID: pid_t? = 4242
        let ownPID: pid_t = 9999
        var activatedOwnAppCount = 0
        var activatedPIDs: [pid_t] = []

        func frontmostApplicationPID() -> pid_t? {
            frontmostPID
        }

        func ownProcessIdentifier() -> pid_t {
            ownPID
        }

        func activateOwnApplication() {
            activatedOwnAppCount += 1
        }

        func activateApplication(pid: pid_t) {
            activatedPIDs.append(pid)
        }
    }

    @Test("CapturePanelLayout centers 560x420 on active screen on first launch")
    func firstLaunchCenteredFrame() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let frame = CapturePanelLayout.resolveFrame(
            savedFrame: nil,
            activeScreenFrame: screen,
            visibleScreenFrames: [screen]
        )

        #expect(frame.size == CGSize(width: 560, height: 420))
        #expect(frame.origin.x == 440)
        #expect(frame.origin.y == 240)
    }

    @Test("CapturePanelLayout clamps disconnected off-screen saved frame back onto active screen")
    func offScreenFrameClampsToActiveScreen() {
        let mainScreen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let disconnectedFrame = CGRect(x: 3200, y: 1200, width: 560, height: 420)

        let resolved = CapturePanelLayout.resolveFrame(
            savedFrame: disconnectedFrame,
            activeScreenFrame: mainScreen,
            visibleScreenFrames: [mainScreen]
        )

        #expect(mainScreen.contains(resolved))
        #expect(resolved.size == CGSize(width: 560, height: 420))
    }

    @Test("CapturePanelLayout preserves valid saved frame inside visible screen")
    func validSavedFramePreserved() {
        let mainScreen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let saved = CGRect(x: 180, y: 200, width: 640, height: 480)

        let resolved = CapturePanelLayout.resolveFrame(
            savedFrame: saved,
            activeScreenFrame: mainScreen,
            visibleScreenFrames: [mainScreen]
        )

        #expect(resolved == saved)
    }

    @Test("Show focuses editor, saves frame, and hide restores previous app")
    func showToggleAndRestoreFocus() {
        let prefs = InMemoryPreferencesStore()
        let focus = SpyWorkspaceFocusAdapter()
        let controller = CapturePanelController(
            preferences: prefs,
            workspaceFocus: focus,
            screenProvider: { (CGRect(x: 0, y: 0, width: 1440, height: 900), [CGRect(x: 0, y: 0, width: 1440, height: 900)]) }
        )

        #expect(controller.isVisible == false)
        #expect(controller.panel.styleMask.contains(.resizable))
        #expect(controller.panel.appearance == nil)

        controller.toggle()
        #expect(controller.isVisible)
        #expect(controller.panel.frame.size == CGSize(width: 560, height: 420))
        #expect(controller.panel.firstResponder === controller.editorView)
        #expect(focus.activatedOwnAppCount == 1)

        controller.toggle()
        #expect(controller.isVisible == false)
        #expect(focus.activatedPIDs == [4242])
        #expect(prefs.capturePanelFrame == controller.panel.frame)
    }

    @Test("Esc hides panel and restores previous app unless IME marked text is active")
    func escapeHidesPanelRespectingIME() {
        let prefs = InMemoryPreferencesStore()
        let focus = SpyWorkspaceFocusAdapter()
        let controller = CapturePanelController(
            preferences: prefs,
            workspaceFocus: focus,
            screenProvider: { (CGRect(x: 0, y: 0, width: 1440, height: 900), [CGRect(x: 0, y: 0, width: 1440, height: 900)]) }
        )

        controller.show()
        #expect(controller.isVisible)

        controller.editorView.setMarkedText(
            "하",
            selectedRange: NSRange(location: 1, length: 0),
            replacementRange: NSRange(location: 0, length: 0)
        )
        controller.editorView.cancelOperation(nil)
        #expect(controller.isVisible)

        controller.editorView.unmarkText()
        controller.editorView.cancelOperation(nil)
        #expect(controller.isVisible == false)
        #expect(focus.activatedPIDs == [4242])
    }

    @Test("Resign key hides unpinned panel but keeps pinned panel visible")
    func resignKeyRespectsPinnedState() {
        let prefs = InMemoryPreferencesStore()
        let focus = SpyWorkspaceFocusAdapter()
        let controller = CapturePanelController(
            preferences: prefs,
            workspaceFocus: focus,
            screenProvider: { (CGRect(x: 0, y: 0, width: 1440, height: 900), [CGRect(x: 0, y: 0, width: 1440, height: 900)]) }
        )

        controller.show()
        controller.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: controller.panel))
        #expect(controller.isVisible == false)
        // Focus loss means user already clicked elsewhere; do not yank focus back to previous app.
        #expect(focus.activatedPIDs.isEmpty)

        controller.togglePinned()
        #expect(controller.isPinned)
        #expect(prefs.isPinned)

        controller.show()
        controller.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: controller.panel))
        #expect(controller.isVisible)
    }

    @Test("Header bar buttons trigger New Note hook and Pin toggle")
    func headerButtonsTriggerCallbacks() {
        let prefs = InMemoryPreferencesStore()
        let focus = SpyWorkspaceFocusAdapter()
        let controller = CapturePanelController(
            preferences: prefs,
            workspaceFocus: focus,
            screenProvider: { (CGRect(x: 0, y: 0, width: 1440, height: 900), [CGRect(x: 0, y: 0, width: 1440, height: 900)]) }
        )

        var newNoteCount = 0
        controller.onNewNoteRequested = {
            newNoteCount += 1
        }

        controller.headerView.newNoteButton.performClick(nil)
        #expect(newNoteCount == 1)

        #expect(controller.isPinned == false)
        controller.headerView.pinButton.performClick(nil)
        #expect(controller.isPinned)
        #expect(prefs.isPinned)
    }
}
