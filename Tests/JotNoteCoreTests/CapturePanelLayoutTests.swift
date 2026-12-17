import AppKit
import Testing
@testable import JotNoteCore

@Suite("CapturePanelLayout")
@MainActor
struct CapturePanelLayoutTests {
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
}
