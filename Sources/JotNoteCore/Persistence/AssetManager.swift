import AppKit
import CoreGraphics
import Foundation

public enum AssetManagerError: Error, LocalizedError, Equatable {
    case unsupportedImageExtension(String)
    case emptyImageData
    case imageEncodingFailed
    case unreadableSourceFile(URL)

    public var errorDescription: String? {
        switch self {
        case let .unsupportedImageExtension(ext):
            return "Unsupported image extension: \(ext)"
        case .emptyImageData:
            return "Image data is empty."
        case .imageEncodingFailed:
            return "Failed to encode image as PNG."
        case let .unreadableSourceFile(url):
            return "Unable to read image Asset at \(url.path)."
        }
    }
}

/// Manages saving pasted or dropped image Assets under `<Note Folder>/assets/`.
public final class AssetManager {
    public static let assetsDirectoryName = "assets"
    public static let defaultBaseName = "image"
    public static let supportedExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic"]

    private let noteFolderURLProvider: () -> URL
    private let ensureNoteFolderExistsProvider: (() throws -> URL)?
    private let fileManager: FileManager

    public init(folderManager: NoteFolderManager, fileManager: FileManager = .default) {
        self.noteFolderURLProvider = { folderManager.noteFolderURL }
        self.ensureNoteFolderExistsProvider = { try folderManager.ensureNoteFolderExists() }
        self.fileManager = fileManager
    }

    public init(noteFolderURL: URL, fileManager: FileManager = .default) {
        let normalized = noteFolderURL.standardizedFileURL
        self.noteFolderURLProvider = { normalized }
        self.ensureNoteFolderExistsProvider = nil
        self.fileManager = fileManager
    }

    public var noteFolderURL: URL {
        noteFolderURLProvider()
    }

    public var assetsDirectoryURL: URL {
        noteFolderURL.appendingPathComponent(Self.assetsDirectoryName, isDirectory: true)
    }

    public static func isSupportedImageExtension(_ ext: String) -> Bool {
        supportedExtensions.contains(ext.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    /// Saves an `NSImage` as PNG into `<Note Folder>/assets/` and returns `![](assets/<filename>)`.
    @discardableResult
    public func saveImage(_ image: NSImage, preferredBaseName: String? = nil) throws -> String {
        guard let pngData = Self.pngData(from: image) else {
            throw AssetManagerError.imageEncodingFailed
        }
        return try saveImageData(pngData, fileExtension: "png", preferredBaseName: preferredBaseName)
    }

    /// Saves a `CGImage` as PNG into `<Note Folder>/assets/` and returns `![](assets/<filename>)`.
    @discardableResult
    public func saveCGImage(_ cgImage: CGImage, preferredBaseName: String? = nil) throws -> String {
        let rep = NSBitmapImageRep(cgImage: cgImage)
        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            throw AssetManagerError.imageEncodingFailed
        }
        return try saveImageData(pngData, fileExtension: "png", preferredBaseName: preferredBaseName)
    }

    /// Copies a supported local image file (`png`, `jpg`, `jpeg`, `gif`, `webp`, `heic`) into `<Note Folder>/assets/`.
    @discardableResult
    public func saveImageFile(at sourceURL: URL) throws -> String {
        let ext = sourceURL.pathExtension
        guard Self.isSupportedImageExtension(ext) else {
            throw AssetManagerError.unsupportedImageExtension(ext)
        }
        let data: Data
        do {
            data = try Data(contentsOf: sourceURL)
        } catch {
            throw AssetManagerError.unreadableSourceFile(sourceURL)
        }
        let baseName = sourceURL.deletingPathExtension().lastPathComponent
        return try saveImageData(data, fileExtension: ext, preferredBaseName: baseName)
    }

    /// Saves raw image bytes into `<Note Folder>/assets/` (creating `assets/` lazily) and returns `![](assets/<filename>)`.
    @discardableResult
    public func saveImageData(
        _ data: Data,
        fileExtension: String = "png",
        preferredBaseName: String? = nil
    ) throws -> String {
        guard !data.isEmpty else {
            throw AssetManagerError.emptyImageData
        }
        let normalizedExtension = fileExtension.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard Self.isSupportedImageExtension(normalizedExtension) else {
            throw AssetManagerError.unsupportedImageExtension(fileExtension)
        }

        let assetsDir = try ensureAssetsDirectoryExists()
        let baseName = sanitizeBaseName(preferredBaseName)
        let destinationURL = uniqueAssetURL(baseName: baseName, fileExtension: normalizedExtension, in: assetsDir)
        try data.write(to: destinationURL, options: .atomic)
        return "![](assets/\(destinationURL.lastPathComponent))"
    }

    private static func pngData(from image: NSImage) -> Data? {
        if let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            let rep = NSBitmapImageRep(cgImage: cgImage)
            if let data = rep.representation(using: .png, properties: [:]) {
                return data
            }
        }
        if let tiffData = image.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiffData),
           let data = rep.representation(using: .png, properties: [:]) {
            return data
        }
        return nil
    }

    private func ensureAssetsDirectoryExists() throws -> URL {
        if let ensureNoteFolderExistsProvider {
            _ = try ensureNoteFolderExistsProvider()
        } else if !fileManager.fileExists(atPath: noteFolderURL.path) {
            try fileManager.createDirectory(at: noteFolderURL, withIntermediateDirectories: true)
        }

        let assetsDir = assetsDirectoryURL
        if !fileManager.fileExists(atPath: assetsDir.path) {
            try fileManager.createDirectory(at: assetsDir, withIntermediateDirectories: true)
        }
        return assetsDir
    }

    private func sanitizeBaseName(_ rawName: String?) -> String {
        guard let rawName else { return Self.defaultBaseName }
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return Self.defaultBaseName }

        let forbidden = CharacterSet(charactersIn: "/:\\*?\"<>|\0")
        let cleaned = trimmed.unicodeScalars.map { forbidden.contains($0) ? "-" : Character($0) }
        let result = String(cleaned).trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return result.isEmpty ? Self.defaultBaseName : result
    }

    private func uniqueAssetURL(baseName: String, fileExtension: String, in directoryURL: URL) -> URL {
        let firstCandidate = directoryURL.appendingPathComponent("\(baseName).\(fileExtension)", isDirectory: false)
        if !fileManager.fileExists(atPath: firstCandidate.path) {
            return firstCandidate
        }

        var suffix = 2
        while true {
            let candidate = directoryURL.appendingPathComponent("\(baseName) \(suffix).\(fileExtension)", isDirectory: false)
            if !fileManager.fileExists(atPath: candidate.path) {
                return candidate
            }
            suffix += 1
        }
    }
}
