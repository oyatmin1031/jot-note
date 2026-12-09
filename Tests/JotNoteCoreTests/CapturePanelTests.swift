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

    @Test("The Capture Panel becomes the main window, so showing it does not raise the last Note Window too")
    func capturePanelCanBecomeMain() {
        let controller = CapturePanelController(preferences: InMemoryPreferencesStore(), workspaceFocus: SpyWorkspaceFocusAdapter())
        // Activating the app brings its key and main windows forward; a Note Window left as main would come along.
        #expect(controller.panel.canBecomeMain)
    }

    @Test("Hiding focuses a remaining Jot Note window instead of the previous app when one is open", arguments: [false, true])
    func hideFocusesRemainingWindow(hasRemainingWindow: Bool) {
        let focus = SpyWorkspaceFocusAdapter()
        let controller = CapturePanelController(
            preferences: InMemoryPreferencesStore(),
            workspaceFocus: focus,
            screenProvider: { (CGRect(x: 0, y: 0, width: 1440, height: 900), [CGRect(x: 0, y: 0, width: 1440, height: 900)]) }
        )
        var focusRequests = 0
        controller.focusRemainingWindow = {
            focusRequests += 1
            return hasRemainingWindow
        }

        controller.show()
        controller.closeNote()

        #expect(!controller.isVisible)
        #expect(focusRequests == 1)
        #expect(focus.activatedPIDs == (hasRemainingWindow ? [] : [4242]))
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

        let newNoteButton = controller.headerView.newNoteButton
        #expect(newNoteButton.sendAction(newNoteButton.action, to: newNoteButton.target))
        #expect(newNoteCount == 1)

        #expect(controller.isPinned == false)
        let pinButton = controller.headerView.pinButton
        #expect(pinButton.sendAction(pinButton.action, to: pinButton.target))
        #expect(controller.isPinned)
        #expect(prefs.isPinned)
    }

    @Test("Cmd+Shift+P toggles Pinned State, visual pin indicator, and floating panel level")
    func cmdShiftPTogglesPinnedState() throws {
        let prefs = InMemoryPreferencesStore()
        let focus = SpyWorkspaceFocusAdapter()
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let controller = CapturePanelController(
            preferences: prefs,
            workspaceFocus: focus,
            screenProvider: { (screen, [screen]) }
        )

        controller.show()
        #expect(controller.isPinned == false)
        #expect((controller.headerView.pinButton.accessibilityValue() as? String) == "Unpinned")

        let event = try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command, .shift],
            timestamp: 0,
            windowNumber: controller.panel.windowNumber,
            context: nil,
            characters: "P",
            charactersIgnoringModifiers: "p",
            isARepeat: false,
            keyCode: 35
        ))
        #expect(controller.panel.performKeyEquivalent(with: event))

        #expect(controller.isPinned)
        #expect(prefs.isPinned)
        #expect((controller.headerView.pinButton.accessibilityValue() as? String) == "Pinned")
        #expect(controller.panel.isFloatingPanel)
        #expect(controller.panel.level == .floating)
        #expect(controller.panel.hidesOnDeactivate == false)

        // Focus loss must keep pinned panel visible above other apps
        controller.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: controller.panel))
        #expect(controller.isVisible)

        // Pressing Cmd+Shift+P again unpins
        #expect(controller.panel.performKeyEquivalent(with: event))
        #expect(controller.isPinned == false)
        #expect(prefs.isPinned == false)
        #expect((controller.headerView.pinButton.accessibilityValue() as? String) == "Unpinned")
    }

    @Test("Moved and resized frame persists across hide/show and relaunch, and clamps when display disconnects")
    func framePersistsAndClampsOnDisplayDisconnect() {
        let primaryScreen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let externalScreen = CGRect(x: 1440, y: 0, width: 1920, height: 1080)

        let suiteName = "com.jotnote.paneltests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let prefs = UserDefaultsPreferencesStore(defaults: defaults)
        let focus = SpyWorkspaceFocusAdapter()

        let firstController = CapturePanelController(
            preferences: prefs,
            workspaceFocus: focus,
            screenProvider: { (primaryScreen, [primaryScreen]) }
        )
        firstController.show()

        let movedFrame = CGRect(x: 120, y: 140, width: 680, height: 500)
        firstController.panel.setFrame(movedFrame, display: true)
        firstController.windowDidMove(Notification(name: NSWindow.didMoveNotification, object: firstController.panel))
        firstController.windowDidResize(Notification(name: NSWindow.didResizeNotification, object: firstController.panel))
        firstController.hide(restorePreviousApp: false)

        #expect(prefs.capturePanelFrame == movedFrame)

        // Reopen on same screen -> restores exact movedFrame
        firstController.show()
        #expect(firstController.panel.frame == movedFrame)
        firstController.hide(restorePreviousApp: false)

        // Simulate relaunch with frame previously saved on a now-disconnected external monitor
        let externalSavedFrame = CGRect(x: 2200, y: 220, width: 680, height: 500)
        let multiMonitorResolved = CapturePanelLayout.resolveFrame(
            savedFrame: externalSavedFrame,
            activeScreenFrame: primaryScreen,
            visibleScreenFrames: [primaryScreen, externalScreen]
        )
        #expect(multiMonitorResolved == externalSavedFrame)

        prefs.capturePanelFrame = externalSavedFrame
        let relaunchedPrefs = UserDefaultsPreferencesStore(defaults: defaults)
        let relaunchedController = CapturePanelController(
            preferences: relaunchedPrefs,
            workspaceFocus: focus,
            screenProvider: { (primaryScreen, [primaryScreen]) }
        )
        relaunchedController.show()

        #expect(primaryScreen.contains(relaunchedController.panel.frame))
        #expect(relaunchedController.panel.frame.size == CGSize(width: 680, height: 500))
    }

    @Test("Cmd+, Cmd-, and Cmd+0 zoom editor font size, persist preference, and update live preview baseFontSize")
    func editorFontZoomShortcuts() throws {
        let suiteName = "com.jotnote.zoomtests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let prefs = UserDefaultsPreferencesStore(defaults: defaults)
        let focus = SpyWorkspaceFocusAdapter()
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let controller = CapturePanelController(
            preferences: prefs,
            workspaceFocus: focus,
            screenProvider: { (screen, [screen]) }
        )

        controller.show()
        controller.editorView.string = "# Heading\nBody"
        controller.editorView.setSelectedRange(NSRange(location: 10, length: 0))

        #expect((controller.editorView.typingAttributes[.font] as? NSFont)?.pointSize == PreferencesDefaults.editorFontSize)
        #expect(controller.editorView.livePreviewController.baseFontSize == PreferencesDefaults.editorFontSize)

        let zoomInEqual = try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command],
            timestamp: 0,
            windowNumber: controller.panel.windowNumber,
            context: nil,
            characters: "=",
            charactersIgnoringModifiers: "=",
            isARepeat: false,
            keyCode: 24
        ))
        let zoomInShiftPlus = try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command, .shift],
            timestamp: 0,
            windowNumber: controller.panel.windowNumber,
            context: nil,
            characters: "+",
            charactersIgnoringModifiers: "+",
            isARepeat: false,
            keyCode: 24
        ))
        let zoomOut = try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command],
            timestamp: 0,
            windowNumber: controller.panel.windowNumber,
            context: nil,
            characters: "-",
            charactersIgnoringModifiers: "-",
            isARepeat: false,
            keyCode: 27
        ))
        let zoomReset = try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command],
            timestamp: 0,
            windowNumber: controller.panel.windowNumber,
            context: nil,
            characters: "0",
            charactersIgnoringModifiers: "0",
            isARepeat: false,
            keyCode: 29
        ))

        #expect(controller.panel.performKeyEquivalent(with: zoomInEqual))
        let afterFirstZoomIn = controller.editorView.livePreviewController.baseFontSize
        #expect(afterFirstZoomIn == PreferencesDefaults.editorFontSize + PreferencesDefaults.editorFontZoomStep)
        #expect(prefs.editorFontSize == afterFirstZoomIn)
        #expect((controller.editorView.typingAttributes[.font] as? NSFont)?.pointSize == afterFirstZoomIn)
        let bodyFontAfterZoom = controller.editorView.textStorage?.attribute(.font, at: 10, effectiveRange: nil) as? NSFont
        #expect(bodyFontAfterZoom?.pointSize == afterFirstZoomIn)

        #expect(controller.panel.performKeyEquivalent(with: zoomInShiftPlus))
        let afterSecondZoomIn = controller.editorView.livePreviewController.baseFontSize
        #expect(afterSecondZoomIn == afterFirstZoomIn + PreferencesDefaults.editorFontZoomStep)
        #expect(prefs.editorFontSize == afterSecondZoomIn)

        // Relaunch restores zoomed font size
        let relaunchedPrefs = UserDefaultsPreferencesStore(defaults: defaults)
        let relaunchedController = CapturePanelController(
            preferences: relaunchedPrefs,
            workspaceFocus: focus,
            screenProvider: { (screen, [screen]) }
        )
        #expect(relaunchedController.editorView.font?.pointSize == afterSecondZoomIn)
        #expect(relaunchedController.editorView.livePreviewController.baseFontSize == afterSecondZoomIn)

        // Zoom out and reset
        #expect(controller.panel.performKeyEquivalent(with: zoomOut))
        #expect(controller.editorView.livePreviewController.baseFontSize == afterFirstZoomIn)
        #expect(prefs.editorFontSize == afterFirstZoomIn)

        #expect(controller.panel.performKeyEquivalent(with: zoomReset))
        #expect((controller.editorView.typingAttributes[.font] as? NSFont)?.pointSize == PreferencesDefaults.editorFontSize)
        #expect(controller.editorView.livePreviewController.baseFontSize == PreferencesDefaults.editorFontSize)
        #expect(prefs.editorFontSize == PreferencesDefaults.editorFontSize)
        #expect(controller.editorView.string == "# Heading\nBody")
    }

    @Test("Cmd+Shift+O triggers Open Note Folder and Cmd+, triggers Open Settings")
    func openFolderAndSettingsShortcuts() throws {
        let prefs = InMemoryPreferencesStore()
        let focus = SpyWorkspaceFocusAdapter()
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let controller = CapturePanelController(
            preferences: prefs,
            workspaceFocus: focus,
            screenProvider: { (screen, [screen]) }
        )

        var openFolderCount = 0
        var openSettingsCount = 0
        controller.onOpenNoteFolderRequested = { openFolderCount += 1 }
        controller.onOpenSettingsRequested = { openSettingsCount += 1 }

        let openFolderEvent = try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command, .shift],
            timestamp: 0,
            windowNumber: controller.panel.windowNumber,
            context: nil,
            characters: "O",
            charactersIgnoringModifiers: "o",
            isARepeat: false,
            keyCode: 31
        ))
        let settingsEvent = try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command],
            timestamp: 0,
            windowNumber: controller.panel.windowNumber,
            context: nil,
            characters: ",",
            charactersIgnoringModifiers: ",",
            isARepeat: false,
            keyCode: 43
        ))

        #expect(controller.panel.performKeyEquivalent(with: openFolderEvent))
        #expect(openFolderCount == 1)

        #expect(controller.panel.performKeyEquivalent(with: settingsEvent))
        #expect(openSettingsCount == 1)
    }

    @Test("Font zoom rescales headings, LaTeX math, GFM table overlays, and preserves images")
    func fontZoomRescalesAllLivePreviewElements() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("jotnote-zoom-preview-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let prefs = InMemoryPreferencesStore(noteFolderPath: tempRoot.path)
        let folderManager = NoteFolderManager(preferences: prefs, defaultFolderURL: tempRoot)
        let activeNote = NoteController(preferences: prefs, folderManager: folderManager)
        try activeNote.restore()

        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let controller = CapturePanelController(
            preferences: prefs,
            workspaceFocus: SpyWorkspaceFocusAdapter(),
            screenProvider: { (screen, [screen]) },
            activeNoteController: activeNote
        )

        let assetManager = try #require(controller.editorView.assetManager)
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 24,
            pixelsHigh: 16,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        let image = NSImage(size: NSSize(width: 24, height: 16))
        image.addRepresentation(rep)
        let imgRef = try assetManager.saveImage(image, preferredBaseName: "zoom")

        let markdown = """
        # Heading
        Inline $x^2$ math
        | A | B |
        |---|---|
        | 1 | 2 |
        \(imgRef)

        caret
        """
        controller.show()
        controller.editorView.string = markdown
        let endLocation = (markdown as NSString).length
        controller.editorView.setSelectedRange(NSRange(location: endLocation, length: 0))

        let storage = try #require(controller.editorView.textStorage)
        let headingOffset = 2
        let mathRange = (markdown as NSString).range(of: "$x^2$")
        let imgRange = (markdown as NSString).range(of: imgRef)

        let initialHeadingSize = try #require((storage.attribute(.font, at: headingOffset, effectiveRange: nil) as? NSFont)?.pointSize)
        let initialMathAttr = try #require(storage.attribute(.jotMathExpression, at: mathRange.location, effectiveRange: nil) as? JotMathExpressionAttribute)
        let initialTableOverlay = try #require(controller.editorView.subviews.compactMap { $0 as? TableOverlayView }.first)
        let initialTableHeight = initialTableOverlay.frame.height
        let initialImageAttr = try #require(storage.attribute(.jotImage, at: imgRange.location, effectiveRange: nil) as? JotImageMetadata)
        #expect(initialImageAttr.image != nil)

        let zoomInEvent = try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command],
            timestamp: 0,
            windowNumber: controller.panel.windowNumber,
            context: nil,
            characters: "=",
            charactersIgnoringModifiers: "=",
            isARepeat: false,
            keyCode: 24
        ))
        let zoomResetEvent = try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command],
            timestamp: 0,
            windowNumber: controller.panel.windowNumber,
            context: nil,
            characters: "0",
            charactersIgnoringModifiers: "0",
            isARepeat: false,
            keyCode: 29
        ))

        #expect(controller.panel.performKeyEquivalent(with: zoomInEvent))
        #expect(controller.panel.performKeyEquivalent(with: zoomInEvent))

        let zoomedHeadingSize = try #require((storage.attribute(.font, at: headingOffset, effectiveRange: nil) as? NSFont)?.pointSize)
        let zoomedMathAttr = try #require(storage.attribute(.jotMathExpression, at: mathRange.location, effectiveRange: nil) as? JotMathExpressionAttribute)
        let zoomedTableOverlay = try #require(controller.editorView.subviews.compactMap { $0 as? TableOverlayView }.first)
        let zoomedImageAttr = try #require(storage.attribute(.jotImage, at: imgRange.location, effectiveRange: nil) as? JotImageMetadata)

        #expect(zoomedHeadingSize > initialHeadingSize)
        #expect(zoomedMathAttr.layout.size.height > initialMathAttr.layout.size.height)
        #expect(zoomedTableOverlay.frame.height > initialTableHeight)
        #expect(zoomedImageAttr.image != nil)
        #expect(controller.editorView.string == markdown)

        #expect(controller.panel.performKeyEquivalent(with: zoomResetEvent))
        let resetHeadingSize = try #require((storage.attribute(.font, at: headingOffset, effectiveRange: nil) as? NSFont)?.pointSize)
        #expect(resetHeadingSize == initialHeadingSize)

        controller.hide(restorePreviousApp: false)
        controller.panel.delegate = nil
        controller.panel.close()
    }
}
