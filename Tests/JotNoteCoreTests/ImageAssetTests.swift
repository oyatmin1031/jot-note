import AppKit
import Foundation
import Testing
@testable import JotNoteCore

@Suite("Images & Asset Auto-Save")
@MainActor
struct ImageAssetTests {
    private func makeTempDirectory() throws -> URL {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("jotnote-image-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.resolvingSymlinksInPath().standardizedFileURL
    }

    private func makeSolidImage(width: Int, height: Int, color: NSColor = .systemBlue) throws -> NSImage {
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        color.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        NSGraphicsContext.restoreGraphicsState()

        let image = NSImage(size: NSSize(width: width, height: height))
        image.addRepresentation(rep)
        return image
    }

    @Test("Slice 1: AssetManager lazily creates assets/ and saves raw image data with sequential collision avoidance")
    func assetManagerLazyFolderAndCollisions() throws {
        let noteFolder = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: noteFolder) }

        let preferences = InMemoryPreferencesStore(noteFolderPath: noteFolder.path)
        let folderManager = NoteFolderManager(preferences: preferences)
        let assetManager = AssetManager(folderManager: folderManager)

        let assetsDir = noteFolder.appendingPathComponent("assets", isDirectory: true)
        #expect(FileManager.default.fileExists(atPath: assetsDir.path) == false)

        let pngBytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let firstRef = try assetManager.saveImageData(pngBytes, fileExtension: "png")
        #expect(firstRef == "![](assets/image.png)")
        #expect(FileManager.default.fileExists(atPath: assetsDir.appendingPathComponent("image.png").path))
        #expect(try Data(contentsOf: assetsDir.appendingPathComponent("image.png")) == pngBytes)

        let secondRef = try assetManager.saveImageData(pngBytes, fileExtension: "PNG")
        #expect(secondRef == "![](assets/image 2.png)")
        #expect(FileManager.default.fileExists(atPath: assetsDir.appendingPathComponent("image 2.png").path))

        let thirdRef = try assetManager.saveImageData(pngBytes, fileExtension: "png")
        #expect(thirdRef == "![](assets/image 3.png)")

        let jpgBytes = Data([0xFF, 0xD8, 0xFF, 0xE0])
        let jpgRef = try assetManager.saveImageData(jpgBytes, fileExtension: "jpg", preferredBaseName: "shot")
        #expect(jpgRef == "![](assets/shot.jpg)")
        #expect(try Data(contentsOf: assetsDir.appendingPathComponent("shot.jpg")) == jpgBytes)

        let webpRef = try assetManager.saveImageData(Data([0x52, 0x49, 0x46, 0x46]), fileExtension: "webp", preferredBaseName: "clip")
        #expect(webpRef == "![](assets/clip.webp)")

        let heicRef = try assetManager.saveImageData(Data([0x00, 0x00, 0x00, 0x18]), fileExtension: "heic", preferredBaseName: "photo")
        #expect(heicRef == "![](assets/photo.heic)")
    }

    @Test("Slice 2: AssetManager saves NSImage, CGImage, and supported image files while rejecting unsupported types")
    func assetManagerImagesAndFiles() throws {
        let noteFolder = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: noteFolder) }

        let externalDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: externalDir) }

        let assetManager = AssetManager(noteFolderURL: noteFolder)
        let image = try makeSolidImage(width: 64, height: 32)
        let imageRef = try assetManager.saveImage(image)
        #expect(imageRef == "![](assets/image.png)")

        let savedNSImage = try #require(NSImage(contentsOf: noteFolder.appendingPathComponent("assets/image.png")))
        #expect(savedNSImage.size.width == 64)
        #expect(savedNSImage.size.height == 32)

        let cgImage = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let cgRef = try assetManager.saveCGImage(cgImage, preferredBaseName: "cg-shot")
        #expect(cgRef == "![](assets/cg-shot.png)")

        // Save an external file URL (.jpeg) twice to verify original bytes & collision avoidance
        let sourceJPG = externalDir.appendingPathComponent("diagram.jpeg")
        let rawJPG = Data([0xFF, 0xD8, 0xFF, 0xDB, 0x01, 0x02])
        try rawJPG.write(to: sourceJPG)

        let fileRef1 = try assetManager.saveImageFile(at: sourceJPG)
        #expect(fileRef1 == "![](assets/diagram.jpeg)")
        #expect(try Data(contentsOf: noteFolder.appendingPathComponent("assets/diagram.jpeg")) == rawJPG)

        let fileRef2 = try assetManager.saveImageFile(at: sourceJPG)
        #expect(fileRef2 == "![](assets/diagram 2.jpeg)")

        // Reject unsupported non-image file
        let txtFile = externalDir.appendingPathComponent("readme.txt")
        try Data("hello".utf8).write(to: txtFile)
        #expect(throws: AssetManagerError.unsupportedImageExtension("txt")) {
            try assetManager.saveImageFile(at: txtFile)
        }
    }

    @Test("Slice 3: NoteEditorView paste handles NSImage data and image file URLs while preserving plain-text paste")
    func clipboardPasteImagesAndPlainText() throws {
        let noteFolder = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: noteFolder) }

        let externalDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: externalDir) }

        let assetManager = AssetManager(noteFolderURL: noteFolder)
        let editor = NoteEditorView(frame: NSRect(x: 0, y: 0, width: 520, height: 360))
        editor.assetManager = assetManager
        editor.string = "Hello \nTail"
        editor.setSelectedRange(NSRange(location: 6, length: 0))

        var textUpdates: [String] = []
        editor.onTextChanged = { textUpdates.append($0) }

        // 1. Paste raw NSImage via pasteboard
        let imagePasteboard = NSPasteboard.withUniqueName()
        imagePasteboard.clearContents()
        let img = try makeSolidImage(width: 80, height: 40)
        imagePasteboard.writeObjects([img])

        #expect(editor.handlePaste(from: imagePasteboard) == true)
        #expect(editor.string == "Hello ![](assets/image.png)\nTail")
        #expect(FileManager.default.fileExists(atPath: noteFolder.appendingPathComponent("assets/image.png").path))
        #expect(textUpdates.last == "Hello ![](assets/image.png)\nTail")

        // 2. Paste image file URL (e.g., copied from Finder, which may also include string filename)
        let sourceFile = externalDir.appendingPathComponent("finder-shot.webp")
        try Data([0x52, 0x49, 0x46, 0x46, 0x01]).write(to: sourceFile)

        let filePasteboard = NSPasteboard.withUniqueName()
        filePasteboard.clearContents()
        filePasteboard.writeObjects([sourceFile as NSURL])
        filePasteboard.setString("finder-shot.webp", forType: .string)

        editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0))
        #expect(editor.handlePaste(from: filePasteboard) == true)
        #expect(editor.string == "Hello ![](assets/image.png)\nTail![](assets/finder-shot.webp)")
        #expect(FileManager.default.fileExists(atPath: noteFolder.appendingPathComponent("assets/finder-shot.webp").path))

        // 3. Plain-text pasteboard is NOT intercepted as an image
        let textPasteboard = NSPasteboard.withUniqueName()
        textPasteboard.clearContents()
        textPasteboard.setString("**plain markdown**", forType: .string)
        #expect(editor.handlePaste(from: textPasteboard) == false)
    }

    @Test("Slice 4: NoteEditorView drag-and-drop accepts image file URLs, saves Assets, and inserts relative Markdown")
    func dragAndDropImageFiles() throws {
        final class StubDraggingInfo: NSObject, NSDraggingInfo {
            let pasteboard: NSPasteboard
            let location: NSPoint
            init(pasteboard: NSPasteboard, location: NSPoint = NSPoint(x: 20, y: 20)) {
                self.pasteboard = pasteboard
                self.location = location
            }
            var draggingDestinationWindow: NSWindow? { nil }
            var draggingSourceOperationMask: NSDragOperation { .copy }
            var draggingLocation: NSPoint { location }
            var draggedImageLocation: NSPoint { location }
            var draggedImage: NSImage? { nil }
            var draggingPasteboard: NSPasteboard { pasteboard }
            var draggingSource: Any? { nil }
            var draggingSequenceNumber: Int { 1 }
            func slideDraggedImage(to screenPoint: NSPoint) {}
            var draggingFormation: NSDraggingFormation { get { .default } set {} }
            var animatesToDestination: Bool { get { false } set {} }
            var numberOfValidItemsForDrop: Int { get { 1 } set {} }
            func enumerateDraggingItems(
                options enumOpts: NSDraggingItemEnumerationOptions,
                for view: NSView?,
                classes classArray: [AnyClass],
                searchOptions: [NSPasteboard.ReadingOptionKey: Any],
                using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
            ) {}
            var springLoadingHighlight: NSSpringLoadingHighlight { .none }
            func resetSpringLoading() {}
        }

        let noteFolder = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: noteFolder) }

        let externalDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: externalDir) }

        let droppedPNG = externalDir.appendingPathComponent("dropped.png")
        try Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]).write(to: droppedPNG)

        let editor = NoteEditorView(frame: NSRect(x: 0, y: 0, width: 520, height: 360))
        editor.assetManager = AssetManager(noteFolderURL: noteFolder)
        editor.string = "Line 1\n"
        editor.setSelectedRange(NSRange(location: 7, length: 0))

        let dragPasteboard = NSPasteboard.withUniqueName()
        dragPasteboard.clearContents()
        dragPasteboard.writeObjects([droppedPNG as NSURL])

        let dragInfo = StubDraggingInfo(pasteboard: dragPasteboard)
        #expect(editor.draggingEntered(dragInfo) == .copy)
        #expect(editor.performDragOperation(dragInfo) == true)
        #expect(editor.string == "Line 1\n![](assets/dropped.png)")
        #expect(FileManager.default.fileExists(atPath: noteFolder.appendingPathComponent("assets/dropped.png").path))

        // Non-image file drop is not handled as an Asset
        let nonImageURL = externalDir.appendingPathComponent("notes.md")
        try Data("# hi".utf8).write(to: nonImageURL)
        let nonImagePasteboard = NSPasteboard.withUniqueName()
        nonImagePasteboard.clearContents()
        nonImagePasteboard.writeObjects([nonImageURL as NSURL])
        #expect(editor.handleImageDrop(from: nonImagePasteboard) == false)
    }

    @Test("Slice 5: ImageLivePreviewExtension parses image spans excluding code and resolves relative/absolute local paths")
    func parseAndResolveImagePaths() throws {
        let noteFolder = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: noteFolder) }

        let externalDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: externalDir) }

        let markdown = """
        ![local](assets/image 2.png)
        `![inlineCode](assets/ignored.png)`
        ```
        ![fenced](assets/ignored2.png)
        ```
        \\![escaped](assets/ignored3.png)
        ![abs](\(externalDir.path)/photo.heic)
        ![remote](https://example.com/pic.png "title")
        """

        let document = MarkdownNoteParser.parse(markdown)
        let spans = ImageLivePreviewExtension.parseImageSpans(in: document)
        #expect(spans.count == 3)
        #expect(spans[0].altText == "local")
        #expect(spans[0].sourceString == "assets/image 2.png")
        #expect(spans[1].altText == "abs")
        #expect(spans[1].sourceString == "\(externalDir.path)/photo.heic")
        #expect(spans[2].altText == "remote")
        #expect(spans[2].sourceString == "https://example.com/pic.png")

        // Create actual local files and verify resolution
        let assetsDir = noteFolder.appendingPathComponent("assets", isDirectory: true)
        try FileManager.default.createDirectory(at: assetsDir, withIntermediateDirectories: true)
        let localFile = assetsDir.appendingPathComponent("image 2.png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: localFile)

        let absFile = externalDir.appendingPathComponent("photo.heic")
        try Data([0x00, 0x00]).write(to: absFile)

        let badExtFile = assetsDir.appendingPathComponent("doc.pdf")
        try Data([0x25, 0x50, 0x44, 0x46]).write(to: badExtFile)

        #expect(ImageLivePreviewExtension.resolveImageSource(spans[0].sourceString, noteFolderURL: noteFolder) == .localFile(localFile))
        #expect(ImageLivePreviewExtension.resolveImageSource(spans[1].sourceString, noteFolderURL: noteFolder) == .localFile(absFile))
        #expect(ImageLivePreviewExtension.resolveImageSource(spans[2].sourceString, noteFolderURL: noteFolder) == .remoteHTTPS(URL(string: "https://example.com/pic.png")!))
        #expect(ImageLivePreviewExtension.resolveImageSource("assets/doc.pdf", noteFolderURL: noteFolder) == nil)
        #expect(ImageLivePreviewExtension.resolveImageSource("http://insecure.example.com/a.png", noteFolderURL: noteFolder) == nil)
    }

    @Test("Slice 6: Inactive local image renders scaled to panel width with pure Markdown storage and reveals raw Markdown on cursor or click")
    func inactiveLocalImageRenderAndReveal() throws {
        let noteFolder = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: noteFolder) }

        let assetManager = AssetManager(noteFolderURL: noteFolder)
        let wideImage = try makeSolidImage(width: 1000, height: 500, color: .systemGreen)
        let ref = try assetManager.saveImage(wideImage, preferredBaseName: "wide")
        #expect(ref == "![](assets/wide.png)")

        let (_, editor) = NoteEditorView.makeScrollView(fontSize: 15)
        editor.frame = NSRect(x: 0, y: 0, width: 520, height: 480)
        editor.textContainer?.containerSize = NSSize(width: 488, height: CGFloat.greatestFiniteMagnitude)
        editor.configureImageLivePreview(noteFolderURLProvider: { noteFolder })

        let markdown = "\(ref)\nTail line"
        editor.string = markdown
        let ns = markdown as NSString
        editor.setSelectedRange(NSRange(location: ns.range(of: "Tail line").location, length: 0))

        // Backing text must stay 100% pure Markdown (no NSTextAttachment \u{FFFC} object replacement characters)
        #expect(editor.string == markdown)
        #expect(!editor.string.contains("\u{FFFC}"))

        let storage = try #require(editor.textStorage)
        // Image syntax hidden when inactive
        #expect((storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize ?? 99 < 0.1)
        #expect(storage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == NSColor.clear)

        // Image metadata attached and scaled proportionally to fit panel width
        let imageMeta = try #require(storage.attribute(.jotImage, at: 0, effectiveRange: nil) as? JotImageMetadata)
        #expect(imageMeta.image != nil)
        #expect(imageMeta.displaySize.width > 100)
        #expect(imageMeta.displaySize.width <= 488)
        let aspectRatio = imageMeta.displaySize.height / imageMeta.displaySize.width
        #expect(abs(aspectRatio - 0.5) < 0.03)

        let para = try #require(storage.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
        #expect(para.minimumLineHeight >= imageMeta.displaySize.height)

        // Offscreen layout & draw pass exercises LivePreviewLayoutManager image rendering without error
        if let layoutManager = editor.layoutManager, let textContainer = editor.textContainer {
            layoutManager.ensureLayout(for: textContainer)
            let rep = try #require(NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: 520,
                pixelsHigh: 480,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ))
            let ctx = try #require(NSGraphicsContext(bitmapImageRep: rep))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = ctx
            editor.draw(editor.bounds)
            NSGraphicsContext.restoreGraphicsState()
        }

        // Clicking rendered image moves cursor onto its line and reveals raw Markdown
        let clicked = editor.handleInteractionClick(at: 0, modifierFlags: [])
        #expect(clicked)
        #expect(storage.attribute(.jotImage, at: 0, effectiveRange: nil) == nil)
        let revealedFont = try #require(storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        #expect(revealedFont.pointSize == 15)
        #expect(storage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == NSColor.textColor)
        #expect(editor.string == markdown)

        // Move cursor away -> renders inline again; move cursor onto line -> reveals raw again
        editor.setSelectedRange(NSRange(location: ns.range(of: "Tail line").location, length: 0))
        #expect(storage.attribute(.jotImage, at: 0, effectiveRange: nil) != nil)
        editor.setSelectedRange(NSRange(location: 4, length: 0))
        #expect(storage.attribute(.jotImage, at: 0, effectiveRange: nil) == nil)
    }

    @Test("Slice 7: Remote https:// images load asynchronously via URLSession, cache in NSCache, respect IME guard, and degrade gracefully on failure")
    func remoteHTTPSImageLoadingAndCaching() async throws {
        final class StubURLProtocol: URLProtocol, @unchecked Sendable {
            nonisolated(unsafe) static var handler: ((URL) -> (Int, Data))?
            nonisolated(unsafe) static var requestCountByURL: [URL: Int] = [:]

            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

            override func startLoading() {
                guard let url = request.url else {
                    client?.urlProtocol(self, didFailWithError: URLError(.badURL))
                    return
                }
                Self.requestCountByURL[url, default: 0] += 1
                let (statusCode, data) = Self.handler?(url) ?? (404, Data())
                let response = HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: nil, headerFields: nil)!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
            }

            override func stopLoading() {}
        }

        let noteFolder = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: noteFolder) }

        let remoteImg = try makeSolidImage(width: 240, height: 120, color: .systemOrange)
        let cg = try #require(remoteImg.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let pngData = try #require(NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]))

        let okURL = URL(string: "https://example.com/remote.png")!
        let failURL = URL(string: "https://example.com/missing.png")!

        StubURLProtocol.requestCountByURL = [:]
        StubURLProtocol.handler = { url in
            if url == okURL {
                return (200, pngData)
            }
            return (404, Data())
        }

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        let stubSession = URLSession(configuration: config)

        let (_, editor) = NoteEditorView.makeScrollView(fontSize: 15)
        editor.frame = NSRect(x: 0, y: 0, width: 520, height: 360)
        editor.textContainer?.containerSize = NSSize(width: 488, height: CGFloat.greatestFiniteMagnitude)
        editor.configureImageLivePreview(noteFolderURLProvider: { noteFolder }, urlSession: stubSession)

        let markdown = "![ok](\(okURL.absoluteString))\n![bad](\(failURL.absoluteString))\nCursor"
        editor.string = markdown
        let ns = markdown as NSString
        editor.setSelectedRange(NSRange(location: ns.range(of: "Cursor").location, length: 0))

        // Wait briefly for async URLSession fetch + MainActor preview refresh
        let storage = try #require(editor.textStorage)
        for _ in 0..<50 {
            if storage.attribute(.jotImage, at: 0, effectiveRange: nil) != nil {
                break
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }

        let remoteMeta = try #require(storage.attribute(.jotImage, at: 0, effectiveRange: nil) as? JotImageMetadata)
        #expect(remoteMeta.displaySize == NSSize(width: 240, height: 120))
        #expect(StubURLProtocol.requestCountByURL[okURL] == 1)

        // Failed URL degrades gracefully: no crash, no hidden blank line, no infinite retry
        let badStart = ns.range(of: "![bad]").location
        #expect(storage.attribute(.jotImage, at: badStart, effectiveRange: nil) == nil)
        #expect((storage.attribute(.font, at: badStart, effectiveRange: nil) as? NSFont)?.pointSize == 15)

        // Triggering another preview pass hits NSCache without re-fetching okURL or badURL
        editor.requestLivePreviewPassIfAllowed()
        try await Task.sleep(nanoseconds: 40_000_000)
        #expect(StubURLProtocol.requestCountByURL[okURL] == 1)
        #expect(StubURLProtocol.requestCountByURL[failURL] == 1)

        // IME marked text guard: when hasMarkedText() is active, onRemoteImageLoaded does not mutate attributes until unmarkText()
        editor.setMarkedText(
            "한",
            selectedRange: NSRange(location: 1, length: 0),
            replacementRange: NSRange(location: (editor.string as NSString).length, length: 0)
        )
        #expect(editor.hasMarkedText())
        editor.imageLivePreviewExtension?.onRemoteImageLoaded?()
        #expect(storage.attribute(.jotImage, at: 0, effectiveRange: nil) != nil)
        editor.unmarkText()
        #expect(editor.hasMarkedText() == false)
        #expect(storage.attribute(.jotImage, at: 0, effectiveRange: nil) != nil)
    }

    @Test("Slice 8: CapturePanelController wires AssetManager and ImageLivePreviewExtension end-to-end and real mouseDown on image reveals raw Markdown")
    func capturePanelWiringAndMouseClickReveal() throws {
        final class StubFocusAdapter: WorkspaceFocusAdapter {
            func frontmostApplicationPID() -> pid_t? { nil }
            func ownProcessIdentifier() -> pid_t { ProcessInfo.processInfo.processIdentifier }
            func activateOwnApplication() {}
            func activateApplication(pid: pid_t) {}
        }

        let noteFolder = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: noteFolder) }

        let preferences = InMemoryPreferencesStore(noteFolderPath: noteFolder.path)
        let folderManager = NoteFolderManager(preferences: preferences)
        let activeController = ActiveNoteController(preferences: preferences, folderManager: folderManager)
        let panelController = CapturePanelController(
            preferences: preferences,
            workspaceFocus: StubFocusAdapter(),
            screenProvider: { (CGRect(x: 0, y: 0, width: 1440, height: 900), [CGRect(x: 0, y: 0, width: 1440, height: 900)]) },
            activeNoteController: activeController
        )

        let editor = panelController.editorView
        #expect(editor.assetManager != nil)
        #expect(editor.imageLivePreviewExtension != nil)

        // Paste an image via CapturePanelController's editor -> creates Asset + triggers ActiveNoteController autosave flush on hide
        let pasteboard = NSPasteboard.withUniqueName()
        pasteboard.clearContents()
        pasteboard.writeObjects([try makeSolidImage(width: 200, height: 100, color: .systemPurple)])

        #expect(editor.handlePaste(from: pasteboard) == true)
        #expect(editor.string == "![](assets/image.png)")
        #expect(FileManager.default.fileExists(atPath: noteFolder.appendingPathComponent("assets/image.png").path))

        activeController.handlePanelWillHide()
        let savedNoteURL = try #require(activeController.activeNoteURL)
        #expect(try String(contentsOf: savedNoteURL, encoding: .utf8) == "![](assets/image.png)")

        // Append second line and move cursor there so the image renders inline
        let updatedMarkdown = "![](assets/image.png)\nSecond line"
        editor.string = updatedMarkdown
        let ns = updatedMarkdown as NSString
        editor.setSelectedRange(NSRange(location: ns.range(of: "Second line").location, length: 0))

        // Lay out in panel and simulate a real mouseDown click inside the rendered image area
        panelController.panel.layoutIfNeeded()
        if let layoutManager = editor.layoutManager, let textContainer = editor.textContainer {
            layoutManager.ensureLayout(for: textContainer)
        }
        let storage = try #require(editor.textStorage)
        #expect(storage.attribute(.jotImage, at: 0, effectiveRange: nil) != nil)

        let pointInEditor = NSPoint(x: 80, y: 50)
        let pointInWindow = editor.convert(pointInEditor, to: nil)
        let mouseEvent = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: pointInWindow,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: panelController.panel.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 1.0
        ))
        editor.mouseDown(with: mouseEvent)

        // Clicking rendered image reveals raw Markdown
        #expect(storage.attribute(.jotImage, at: 0, effectiveRange: nil) == nil)
        #expect((storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize == 15)
        #expect(editor.string == updatedMarkdown)
    }

    @Test("Inline image on non-standalone line renders after prefix text without overlapping and hit-tests both standalone and inline clicks")
    func inlineNonStandaloneImageDrawingAndHitTesting() throws {
        let noteFolder = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: noteFolder) }

        let assetManager = AssetManager(noteFolderURL: noteFolder)
        let smallImage = try makeSolidImage(width: 80, height: 40, color: .systemTeal)
        let ref = try assetManager.saveImage(smallImage, preferredBaseName: "inline")

        let (_, editor) = NoteEditorView.makeScrollView(fontSize: 15)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 400),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView = editor.enclosingScrollView
        editor.frame = NSRect(x: 0, y: 0, width: 560, height: 400)
        editor.textContainer?.containerSize = NSSize(width: 528, height: CGFloat.greatestFiniteMagnitude)
        editor.configureImageLivePreview(noteFolderURLProvider: { noteFolder })

        let markdown = "prefix text \(ref) suffix\n\(ref)\nTail line"
        editor.string = markdown
        let ns = markdown as NSString
        let tailLoc = ns.range(of: "Tail line").location
        editor.setSelectedRange(NSRange(location: tailLoc, length: 0))

        let layoutManager = try #require(editor.layoutManager)
        let textContainer = try #require(editor.textContainer)
        let storage = try #require(editor.textStorage)
        layoutManager.ensureLayout(for: textContainer)

        // 1. IME guard blocks handleInteractionClick on image
        let inlineImgRange = ns.range(of: ref)
        editor.setMarkedText("한", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: tailLoc, length: 0))
        #expect(editor.handleInteractionClick(at: inlineImgRange.location, modifierFlags: []) == false)
        editor.unmarkText()
        editor.setSelectedRange(NSRange(location: tailLoc, length: 0))

        let inlineMeta = try #require(storage.attribute(.jotImage, at: inlineImgRange.location, effectiveRange: nil) as? JotImageMetadata)
        #expect(inlineMeta.displaySize == NSSize(width: 80, height: 40))

        // Verify prefix text ends before image starts, and suffix text starts after image ends (no overlap).
        let prefixEndGlyph = layoutManager.glyphIndexForCharacter(at: inlineImgRange.location - 1)
        let prefixEndRect = layoutManager.boundingRect(forGlyphRange: NSRange(location: prefixEndGlyph, length: 1), in: textContainer)
        let imageGlyph = layoutManager.glyphIndexForCharacter(at: inlineImgRange.location)
        let imageGlyphLocation = layoutManager.location(forGlyphAt: imageGlyph)
        let suffixLoc = ns.range(of: " suffix").location + 1
        let suffixGlyph = layoutManager.glyphIndexForCharacter(at: suffixLoc)
        let suffixGlyphLocation = layoutManager.location(forGlyphAt: suffixGlyph)

        #expect(imageGlyphLocation.x >= prefixEndRect.maxX - 1)
        #expect(suffixGlyphLocation.x >= imageGlyphLocation.x + inlineMeta.displaySize.width - 1)

        // Exercise offscreen draw
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 560,
            pixelsHigh: 400,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        let ctx = try #require(NSGraphicsContext(bitmapImageRep: rep))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        editor.draw(editor.bounds)
        NSGraphicsContext.restoreGraphicsState()

        // 2. Clicking on "prefix" does NOT hit the inline image
        let lineRect = layoutManager.lineFragmentRect(forGlyphAt: imageGlyph, effectiveRange: nil)
        let origin = editor.textContainerOrigin
        let prefixClickInEditor = NSPoint(x: origin.x + textContainer.lineFragmentPadding + 8, y: origin.y + lineRect.midY)
        let prefixEvent = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: editor.convert(prefixClickInEditor, to: nil),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 1.0
        ))
        if let prefixHit = editor.interactionCharacterIndex(forMouseEvent: prefixEvent) {
            #expect(prefixHit < inlineImgRange.location)
            #expect(editor.handleInteractionClick(at: prefixHit, modifierFlags: []) == false)
        }
        #expect(storage.attribute(.jotImage, at: inlineImgRange.location, effectiveRange: nil) != nil)

        // 3. Clicking on the rendered inline image area (after "prefix text ") hits the image and moves caret to NSMaxRange
        let inlineImageClickX = origin.x + lineRect.minX + imageGlyphLocation.x + inlineMeta.displaySize.width / 2
        let inlineImageClickY = origin.y + lineRect.midY
        let inlineImgEvent = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: editor.convert(NSPoint(x: inlineImageClickX, y: inlineImageClickY), to: nil),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 2,
            clickCount: 1,
            pressure: 1.0
        ))
        editor.mouseDown(with: inlineImgEvent)
        #expect(editor.selectedRange().location == NSMaxRange(inlineImgRange))
        #expect(storage.attribute(.jotImage, at: inlineImgRange.location, effectiveRange: nil) == nil)

        // 4. Standalone image line click hits standalone image and misses outside its right edge
        editor.setSelectedRange(NSRange(location: tailLoc, length: 0))
        layoutManager.ensureLayout(for: textContainer)
        let standaloneRange = ns.range(of: ref, options: [], range: NSRange(location: NSMaxRange(inlineImgRange), length: ns.length - NSMaxRange(inlineImgRange)))
        let standaloneGlyph = layoutManager.glyphIndexForCharacter(at: standaloneRange.location)
        let standaloneLineRect = layoutManager.lineFragmentRect(forGlyphAt: standaloneGlyph, effectiveRange: nil)
        let standaloneLoc = layoutManager.location(forGlyphAt: standaloneGlyph)

        let outsideStandaloneClick = NSPoint(
            x: origin.x + standaloneLineRect.minX + standaloneLoc.x + 200,
            y: origin.y + standaloneLineRect.midY
        )
        let outsideStandaloneEvent = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: editor.convert(outsideStandaloneClick, to: nil),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 3,
            clickCount: 1,
            pressure: 1.0
        ))
        #expect(editor.interactionCharacterIndex(forMouseEvent: outsideStandaloneEvent) == nil)

        let standaloneClick = NSPoint(
            x: origin.x + standaloneLineRect.minX + standaloneLoc.x + 40,
            y: origin.y + standaloneLineRect.midY
        )
        let standaloneEvent = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: editor.convert(standaloneClick, to: nil),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 4,
            clickCount: 1,
            pressure: 1.0
        ))
        editor.mouseDown(with: standaloneEvent)
        #expect(editor.selectedRange().location == NSMaxRange(standaloneRange))
        #expect(storage.attribute(.jotImage, at: standaloneRange.location, effectiveRange: nil) == nil)
    }
}
