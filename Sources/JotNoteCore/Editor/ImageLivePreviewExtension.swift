import AppKit
import Foundation

/// Live-preview extension that parses `![alt](path)` spans, resolves local/remote images,
/// and attaches inline rendering metadata without mutating `NSTextStorage.string`.
@MainActor
public final class ImageLivePreviewExtension: LivePreviewExtension {
    public struct ImageSpan: Equatable, Sendable {
        public let fullRange: NSRange
        public let lineRange: NSRange
        public let altText: String
        public let sourceString: String
        public let isStandaloneLine: Bool
    }

    public enum ImageSource: Equatable, Sendable {
        case localFile(URL)
        case remoteHTTPS(URL)
    }

    private static let verticalPadding: CGFloat = 8

    private let noteFolderURLProvider: () -> URL
    private let availableWidthProvider: () -> CGFloat
    private let urlSession: URLSession
    private let remoteImageCache = NSCache<NSURL, NSImage>()
    private var inFlightRemoteURLs: Set<URL> = []
    private var failedRemoteURLs: Set<URL> = []
    private var hadImageAttributesInLastPass = false
    public var onRemoteImageLoaded: (() -> Void)?

    public init(
        noteFolderURLProvider: @escaping () -> URL,
        availableWidthProvider: @escaping () -> CGFloat = { 480 },
        urlSession: URLSession = .shared,
        onRemoteImageLoaded: (() -> Void)? = nil
    ) {
        self.noteFolderURLProvider = noteFolderURLProvider
        self.availableWidthProvider = availableWidthProvider
        self.urlSession = urlSession
        self.onRemoteImageLoaded = onRemoteImageLoaded
        self.remoteImageCache.countLimit = 64
    }

    public func applyAdditionalPreview(
        to textStorage: NSTextStorage,
        note: ParsedMarkdownNote,
        activeRange: NSRange,
        baseFontSize: CGFloat
    ) {
        let fullRange = NSRange(location: 0, length: textStorage.length)
        guard fullRange.length > 0 else {
            hadImageAttributesInLastPass = false
            return
        }

        let spans = Self.parseImageSpans(in: note)
        if spans.isEmpty {
            if hadImageAttributesInLastPass {
                LivePreviewStyler.invalidateLayout(in: textStorage, range: fullRange)
                hadImageAttributesInLastPass = false
            }
            return
        }

        let noteFolderURL = noteFolderURLProvider()
        let availableWidth = max(120, availableWidthProvider())
        var appliedAnyImage = false

        for span in spans {
            guard !LivePreviewStyler.isRangeActive(span.lineRange, activeRange: activeRange) else {
                continue
            }
            guard let source = Self.resolveImageSource(span.sourceString, noteFolderURL: noteFolderURL) else {
                continue
            }

            let resolvedImage: NSImage?
            switch source {
            case let .localFile(fileURL):
                resolvedImage = loadLocalImage(at: fileURL)
            case let .remoteHTTPS(remoteURL):
                resolvedImage = resolveOrFetchRemoteImage(at: remoteURL)
            }

            guard let image = resolvedImage,
                  image.size.width > 0,
                  image.size.height > 0 else {
                continue
            }

            applyRenderedImage(
                image,
                for: span,
                availableWidth: availableWidth,
                to: textStorage
            )
            appliedAnyImage = true
        }

        if appliedAnyImage || hadImageAttributesInLastPass {
            LivePreviewStyler.invalidateLayout(in: textStorage, range: fullRange)
        }
        hadImageAttributesInLastPass = appliedAnyImage
    }

    private func loadLocalImage(at fileURL: URL) -> NSImage? {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return nil }
        return NSImage(contentsOf: fileURL)
    }

    private func resolveOrFetchRemoteImage(at url: URL) -> NSImage? {
        if let cached = remoteImageCache.object(forKey: url as NSURL) {
            return cached
        }
        guard !failedRemoteURLs.contains(url), !inFlightRemoteURLs.contains(url) else {
            return nil
        }

        inFlightRemoteURLs.insert(url)
        let session = urlSession
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.inFlightRemoteURLs.remove(url) }

            do {
                let (data, response) = try await session.data(from: url)
                if let httpResponse = response as? HTTPURLResponse,
                   !(200..<300).contains(httpResponse.statusCode) {
                    self.failedRemoteURLs.insert(url)
                    return
                }
                guard !data.isEmpty,
                      let image = NSImage(data: data),
                      image.size.width > 0,
                      image.size.height > 0 else {
                    self.failedRemoteURLs.insert(url)
                    return
                }
                self.remoteImageCache.setObject(image, forKey: url as NSURL)
                self.onRemoteImageLoaded?()
            } catch {
                self.failedRemoteURLs.insert(url)
            }
        }
        return nil
    }

    private func applyRenderedImage(
        _ image: NSImage,
        for span: ImageSpan,
        availableWidth: CGFloat,
        to textStorage: NSTextStorage
    ) {
        let displaySize = Self.fittedSize(for: image.size, maxWidth: availableWidth)
        let metadata = JotImageMetadata(
            fullRange: span.fullRange,
            lineRange: span.lineRange,
            altText: span.altText,
            sourceString: span.sourceString,
            image: image,
            displaySize: displaySize
        )

        LivePreviewStyler.hideSyntax(in: span.fullRange, of: textStorage)
        textStorage.addAttribute(.jotImage, value: metadata, range: span.fullRange)

        let existingStyle = (textStorage.attribute(.paragraphStyle, at: span.lineRange.location, effectiveRange: nil) as? NSParagraphStyle)
        let mutableStyle = (existingStyle?.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
        let targetHeight = displaySize.height + Self.verticalPadding
        mutableStyle.minimumLineHeight = max(mutableStyle.minimumLineHeight, targetHeight)
        if span.isStandaloneLine {
            mutableStyle.maximumLineHeight = targetHeight
        }
        textStorage.addAttribute(.paragraphStyle, value: mutableStyle, range: span.lineRange)
    }

    private static func fittedSize(for imageSize: NSSize, maxWidth: CGFloat) -> NSSize {
        guard imageSize.width > 0, imageSize.height > 0 else {
            return NSSize(width: 1, height: 1)
        }
        let targetWidth = min(imageSize.width, maxWidth)
        let scale = targetWidth / imageSize.width
        return NSSize(
            width: max(1, targetWidth.rounded()),
            height: max(1, (imageSize.height * scale).rounded())
        )
    }

    /// Parses `![alt](path)` spans across `note`, ignoring fenced code blocks and inline code spans.
    public static func parseImageSpans(in note: ParsedMarkdownNote) -> [ImageSpan] {
        let nsText = note.text as NSString
        guard nsText.length > 0 else { return [] }

        let utf16 = Array(note.text.utf16)
        let fencedRanges = MarkdownCodeExclusion.fencedCodeRanges(in: note)
        let inlineCodeRanges = MarkdownCodeExclusion.inlineCodeRanges(in: note)

        var spans: [ImageSpan] = []

        for lineRange in note.lines where lineRange.length >= 5 {
            if MarkdownCodeExclusion.overlapsAny(lineRange, in: fencedRanges) {
                continue
            }

            let lineEnd = NSMaxRange(lineRange)
            var i = lineRange.location

            while i + 1 < lineEnd {
                if let codeEnd = MarkdownCodeExclusion.skipEndIfExcluded(at: i, excluded: inlineCodeRanges) {
                    i = codeEnd
                    continue
                }

                if utf16[i] == 0x21, utf16[i + 1] == 0x5B, !isEscaped(at: i, lineStart: lineRange.location, utf16: utf16) {
                    if let span = matchImageSpan(
                        in: utf16,
                        nsText: nsText,
                        bangIndex: i,
                        lineRange: lineRange,
                        inlineCodeRanges: inlineCodeRanges
                    ) {
                        spans.append(span)
                        i = NSMaxRange(span.fullRange)
                        continue
                    }
                }
                i += 1
            }
        }

        return spans
    }

    /// Resolves a Markdown image destination into a local file URL (relative to `noteFolderURL` or absolute)
    /// or an `https://` remote URL. Unsupported schemes or extensions return `nil`.
    public static func resolveImageSource(_ rawSource: String, noteFolderURL: URL) -> ImageSource? {
        let trimmed = rawSource.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let lowercased = trimmed.lowercased()
        if lowercased.hasPrefix("https://") {
            guard let url = URL(string: trimmed), url.host != nil else { return nil }
            return .remoteHTTPS(url)
        }
        if lowercased.hasPrefix("http://") {
            return nil
        }
        if lowercased.hasPrefix("file://") {
            guard let url = URL(string: trimmed),
                  url.isFileURL,
                  AssetManager.isSupportedImageExtension(url.pathExtension) else {
                return nil
            }
            return .localFile(url.standardizedFileURL)
        }
        if let schemeRange = trimmed.range(of: "://"), !trimmed[..<schemeRange.lowerBound].contains("/") {
            return nil
        }

        let expandedPath = (trimmed as NSString).expandingTildeInPath
        let candidateURL = localFileURL(for: expandedPath, noteFolderURL: noteFolderURL)
        if !FileManager.default.fileExists(atPath: candidateURL.path),
           let decoded = expandedPath.removingPercentEncoding,
           decoded != expandedPath {
            let decodedURL = localFileURL(for: decoded, noteFolderURL: noteFolderURL)
            if FileManager.default.fileExists(atPath: decodedURL.path),
               AssetManager.isSupportedImageExtension(decodedURL.pathExtension) {
                return .localFile(decodedURL)
            }
        }

        guard AssetManager.isSupportedImageExtension(candidateURL.pathExtension) else {
            return nil
        }
        return .localFile(candidateURL)
    }

    private static func localFileURL(for path: String, noteFolderURL: URL) -> URL {
        if path.hasPrefix("/") {
            return URL(fileURLWithPath: path, isDirectory: false).standardizedFileURL
        }
        return noteFolderURL.appendingPathComponent(path, isDirectory: false).standardizedFileURL
    }

    private static func matchImageSpan(
        in utf16: [UInt16],
        nsText: NSString,
        bangIndex: Int,
        lineRange: NSRange,
        inlineCodeRanges: [NSRange]
    ) -> ImageSpan? {
        let lineEnd = NSMaxRange(lineRange)
        let openBracket = bangIndex + 1
        var i = openBracket + 1
        var bracketDepth = 1
        var closeBracket: Int?

        while i < lineEnd {
            if let codeEnd = MarkdownCodeExclusion.skipEndIfExcluded(at: i, excluded: inlineCodeRanges) {
                i = codeEnd
                continue
            }
            if utf16[i] == 0x5C {
                i += 2
                continue
            }
            if utf16[i] == 0x5B {
                bracketDepth += 1
            } else if utf16[i] == 0x5D {
                bracketDepth -= 1
                if bracketDepth == 0 {
                    closeBracket = i
                    break
                }
            }
            i += 1
        }

        guard let closeBracket, closeBracket + 1 < lineEnd, utf16[closeBracket + 1] == 0x28 else {
            return nil
        }

        var j = closeBracket + 2
        var parenDepth = 1
        var closeParen: Int?
        while j < lineEnd {
            if utf16[j] == 0x5C {
                j += 2
                continue
            }
            if utf16[j] == 0x28 {
                parenDepth += 1
            } else if utf16[j] == 0x29 {
                parenDepth -= 1
                if parenDepth == 0 {
                    closeParen = j
                    break
                }
            }
            j += 1
        }

        guard let closeParen else { return nil }

        let altRange = NSRange(location: openBracket + 1, length: closeBracket - (openBracket + 1))
        let altText = altRange.length > 0 ? nsText.substring(with: altRange) : ""

        let destRange = NSRange(location: closeBracket + 2, length: closeParen - (closeBracket + 2))
        let rawDestination = destRange.length > 0 ? nsText.substring(with: destRange) : ""
        guard let sourceString = extractDestinationPath(from: rawDestination) else {
            return nil
        }

        let fullRange = NSRange(location: bangIndex, length: closeParen + 1 - bangIndex)
        let lineText = nsText.substring(with: lineRange)
        let fullSpanText = nsText.substring(with: fullRange)
        let isStandalone = lineText.trimmingCharacters(in: .whitespaces) == fullSpanText

        return ImageSpan(
            fullRange: fullRange,
            lineRange: lineRange,
            altText: altText,
            sourceString: sourceString,
            isStandaloneLine: isStandalone
        )
    }

    private static func extractDestinationPath(from rawDestination: String) -> String? {
        var working = rawDestination.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !working.isEmpty else { return nil }

        if working.hasPrefix("<"), let closingAngle = working.firstIndex(of: ">") {
            let inner = String(working[working.index(after: working.startIndex)..<closingAngle])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return inner.isEmpty ? nil : inner
        }

        // Strip optional trailing "title" or 'title' separated by whitespace.
        if let lastChar = working.last, lastChar == "\"" || lastChar == "'" {
            let withoutClosing = working.dropLast()
            if let openQuote = withoutClosing.lastIndex(of: lastChar),
               openQuote > working.startIndex {
                let beforeQuote = working[..<openQuote]
                if let lastBefore = beforeQuote.last, lastBefore == " " || lastBefore == "\t" {
                    working = String(beforeQuote).trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
        }

        return working.isEmpty ? nil : working
    }

    private static func isEscaped(at index: Int, lineStart: Int, utf16: [UInt16]) -> Bool {
        var backslashes = 0
        var cursor = index - 1
        while cursor >= lineStart, utf16[cursor] == 0x5C {
            backslashes += 1
            cursor -= 1
        }
        return backslashes % 2 == 1
    }
}
