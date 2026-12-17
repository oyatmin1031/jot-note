import AppKit
import Testing
@testable import JotNoteCore

@Suite("Note Window header buttons, key shortcuts and zoom")
@MainActor
struct NoteWindowControllerTests {
    private func makeTempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("jotnote-window-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url.resolvingSymlinksInPath().standardizedFileURL
    }

    private func makeManager(_ preferences: PreferencesStore) -> NoteWindowManager {
        NoteWindowManager(
            preferences: preferences,
            folderManager: NoteFolderManager(preferences: preferences),
            filePicker: { _ in nil },
            presentMessage: { _ in },
            screenFrameProvider: { CGRect(x: 0, y: 0, width: 1440, height: 900) }
        )
    }

    private func keyEvent(
        _ characters: String,
        ignoringModifiers: String? = nil,
        modifiers: NSEvent.ModifierFlags,
        keyCode: UInt16,
        in window: NSWindow
    ) throws -> NSEvent {
        try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: ignoringModifiers ?? characters,
            isARepeat: false,
            keyCode: keyCode
        ))
    }

    @Test("Header bar buttons request a new Note Window and toggle the Pinned State")
    func headerButtonsTriggerCallbacks() throws {
        let folder = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let preferences = InMemoryPreferencesStore(noteFolderPath: folder.path)
        let controller = makeNoteWindowController(
            preferences: preferences,
            noteController: NoteController(preferences: preferences, folderManager: NoteFolderManager(preferences: preferences))
        )
        defer { controller.tearDownForTest() }

        var newNoteCount = 0
        controller.onNewNoteWindowRequested = { newNoteCount += 1 }

        let newNoteButton = controller.headerView.newNoteButton
        #expect(newNoteButton.sendAction(newNoteButton.action, to: newNoteButton.target))
        #expect(newNoteCount == 1)

        #expect(controller.isPinned == false)
        let pinButton = controller.headerView.pinButton
        #expect(pinButton.sendAction(pinButton.action, to: pinButton.target))
        #expect(controller.isPinned)
        #expect(controller.record.isPinned)
    }

    @Test("Cmd+Shift+P toggles Pinned State, visual pin indicator, and floating window level")
    func cmdShiftPTogglesPinnedState() throws {
        let folder = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let preferences = InMemoryPreferencesStore(noteFolderPath: folder.path)
        let controller = makeNoteWindowController(
            preferences: preferences,
            noteController: NoteController(preferences: preferences, folderManager: NoteFolderManager(preferences: preferences))
        )
        defer { controller.tearDownForTest() }

        #expect(controller.isPinned == false)
        #expect((controller.headerView.pinButton.accessibilityValue() as? String) == "Unpinned")

        let event = try keyEvent("P", ignoringModifiers: "p", modifiers: [.command, .shift], keyCode: 35, in: controller.window)
        #expect(controller.window.performKeyEquivalent(with: event))

        #expect(controller.isPinned)
        #expect((controller.headerView.pinButton.accessibilityValue() as? String) == "Pinned")
        #expect(controller.window.level == .floating)
        #expect(controller.window.hidesOnDeactivate == false)

        // Pressing Cmd+Shift+P again unpins
        #expect(controller.window.performKeyEquivalent(with: event))
        #expect(controller.isPinned == false)
        #expect(controller.window.level == .normal)
        #expect((controller.headerView.pinButton.accessibilityValue() as? String) == "Unpinned")
    }

    @Test("Cmd+Shift+O triggers Open Note Folder and Cmd+, triggers Open Settings")
    func openFolderAndSettingsShortcuts() throws {
        let folder = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let preferences = InMemoryPreferencesStore(noteFolderPath: folder.path)
        let controller = makeNoteWindowController(
            preferences: preferences,
            noteController: NoteController(preferences: preferences, folderManager: NoteFolderManager(preferences: preferences))
        )
        defer { controller.tearDownForTest() }

        var openFolderCount = 0
        var openSettingsCount = 0
        controller.onOpenNoteFolderRequested = { openFolderCount += 1 }
        controller.onOpenSettingsRequested = { openSettingsCount += 1 }

        let openFolderEvent = try keyEvent("O", ignoringModifiers: "o", modifiers: [.command, .shift], keyCode: 31, in: controller.window)
        let settingsEvent = try keyEvent(",", modifiers: [.command], keyCode: 43, in: controller.window)

        #expect(controller.window.performKeyEquivalent(with: openFolderEvent))
        #expect(openFolderCount == 1)

        #expect(controller.window.performKeyEquivalent(with: settingsEvent))
        #expect(openSettingsCount == 1)
    }

    @Test("Cmd+=, Cmd+Shift++, Cmd+- and Cmd+0 zoom editor font size, persist preference, and update live preview baseFontSize")
    func editorFontZoomShortcuts() throws {
        let folder = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let suiteName = "com.jotnote.zoomtests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let prefs = UserDefaultsPreferencesStore(defaults: defaults)
        prefs.noteFolderPath = folder.path
        let manager = makeManager(prefs)
        let controller = manager.newNoteWindow()
        defer { manager.closeAll() }
        let editor = controller.editorView
        let window = controller.window

        editor.string = "# Heading\nBody"
        editor.setSelectedRange(NSRange(location: 10, length: 0))

        #expect((editor.typingAttributes[.font] as? NSFont)?.pointSize == PreferencesDefaults.editorFontSize)
        #expect(editor.livePreviewController.baseFontSize == PreferencesDefaults.editorFontSize)

        let zoomInEqual = try keyEvent("=", modifiers: [.command], keyCode: 24, in: window)
        let zoomInShiftPlus = try keyEvent("+", modifiers: [.command, .shift], keyCode: 24, in: window)
        let zoomOut = try keyEvent("-", modifiers: [.command], keyCode: 27, in: window)
        let zoomReset = try keyEvent("0", modifiers: [.command], keyCode: 29, in: window)

        #expect(window.performKeyEquivalent(with: zoomInEqual))
        let afterFirstZoomIn = editor.livePreviewController.baseFontSize
        #expect(afterFirstZoomIn == PreferencesDefaults.editorFontSize + PreferencesDefaults.editorFontZoomStep)
        #expect(prefs.editorFontSize == afterFirstZoomIn)
        #expect((editor.typingAttributes[.font] as? NSFont)?.pointSize == afterFirstZoomIn)
        let bodyFontAfterZoom = editor.textStorage?.attribute(.font, at: 10, effectiveRange: nil) as? NSFont
        #expect(bodyFontAfterZoom?.pointSize == afterFirstZoomIn)

        #expect(window.performKeyEquivalent(with: zoomInShiftPlus))
        let afterSecondZoomIn = editor.livePreviewController.baseFontSize
        #expect(afterSecondZoomIn == afterFirstZoomIn + PreferencesDefaults.editorFontZoomStep)
        #expect(prefs.editorFontSize == afterSecondZoomIn)

        // Relaunch opens Note Windows at the zoomed font size
        let relaunchedPrefs = UserDefaultsPreferencesStore(defaults: defaults)
        let relaunchedManager = makeManager(relaunchedPrefs)
        let relaunched = relaunchedManager.newNoteWindow()
        defer { relaunchedManager.closeAll() }
        #expect(relaunched.editorView.font?.pointSize == afterSecondZoomIn)
        #expect(relaunched.editorView.livePreviewController.baseFontSize == afterSecondZoomIn)

        // Zoom out and reset
        #expect(window.performKeyEquivalent(with: zoomOut))
        #expect(editor.livePreviewController.baseFontSize == afterFirstZoomIn)
        #expect(prefs.editorFontSize == afterFirstZoomIn)

        #expect(window.performKeyEquivalent(with: zoomReset))
        #expect((editor.typingAttributes[.font] as? NSFont)?.pointSize == PreferencesDefaults.editorFontSize)
        #expect(editor.livePreviewController.baseFontSize == PreferencesDefaults.editorFontSize)
        #expect(prefs.editorFontSize == PreferencesDefaults.editorFontSize)
        #expect(editor.string == "# Heading\nBody")
    }

    @Test("Font zoom rescales headings, LaTeX math, GFM table overlays, and preserves images")
    func fontZoomRescalesAllLivePreviewElements() throws {
        let tempRoot = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let prefs = InMemoryPreferencesStore(noteFolderPath: tempRoot.path)
        let manager = makeManager(prefs)
        let controller = manager.newNoteWindow()
        defer { manager.closeAll() }
        let editor = controller.editorView

        let assetManager = try #require(editor.assetManager)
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
        editor.string = markdown
        let endLocation = (markdown as NSString).length
        editor.setSelectedRange(NSRange(location: endLocation, length: 0))

        let storage = try #require(editor.textStorage)
        let headingOffset = 2
        let mathRange = (markdown as NSString).range(of: "$x^2$")
        let imgRange = (markdown as NSString).range(of: imgRef)

        let initialHeadingSize = try #require((storage.attribute(.font, at: headingOffset, effectiveRange: nil) as? NSFont)?.pointSize)
        let initialMathAttr = try #require(storage.attribute(.jotMathExpression, at: mathRange.location, effectiveRange: nil) as? JotMathExpressionAttribute)
        let initialTableOverlay = try #require(editor.subviews.compactMap { $0 as? TableOverlayView }.first)
        let initialTableHeight = initialTableOverlay.frame.height
        let initialImageAttr = try #require(storage.attribute(.jotImage, at: imgRange.location, effectiveRange: nil) as? JotImageMetadata)
        #expect(initialImageAttr.image != nil)

        manager.zoomIn()
        manager.zoomIn()

        let zoomedHeadingSize = try #require((storage.attribute(.font, at: headingOffset, effectiveRange: nil) as? NSFont)?.pointSize)
        let zoomedMathAttr = try #require(storage.attribute(.jotMathExpression, at: mathRange.location, effectiveRange: nil) as? JotMathExpressionAttribute)
        let zoomedTableOverlay = try #require(editor.subviews.compactMap { $0 as? TableOverlayView }.first)
        let zoomedImageAttr = try #require(storage.attribute(.jotImage, at: imgRange.location, effectiveRange: nil) as? JotImageMetadata)

        #expect(zoomedHeadingSize > initialHeadingSize)
        #expect(zoomedMathAttr.layout.size.height > initialMathAttr.layout.size.height)
        #expect(zoomedTableOverlay.frame.height > initialTableHeight)
        #expect(zoomedImageAttr.image != nil)
        #expect(editor.string == markdown)

        manager.resetZoom()
        let resetHeadingSize = try #require((storage.attribute(.font, at: headingOffset, effectiveRange: nil) as? NSFont)?.pointSize)
        #expect(resetHeadingSize == initialHeadingSize)
    }
}
