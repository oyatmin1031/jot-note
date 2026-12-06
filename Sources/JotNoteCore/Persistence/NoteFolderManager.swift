import AppKit
import Foundation

/// Manages the local Note Folder directory and plain `.md` Note file operations on disk.
public final class NoteFolderManager {
    private let preferences: PreferencesStore
    private let fileManager: FileManager
    private let defaultFolderURL: URL

    private static let fallbackTimestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH-mm-ss"
        return formatter
    }()

    public init(
        preferences: PreferencesStore,
        fileManager: FileManager = .default,
        defaultFolderURL: URL? = nil
    ) {
        self.preferences = preferences
        self.fileManager = fileManager
        if let defaultFolderURL {
            self.defaultFolderURL = defaultFolderURL.resolvingSymlinksInPath().standardizedFileURL
        } else {
            let documentsURL = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Documents", isDirectory: true)
            self.defaultFolderURL = documentsURL
                .appendingPathComponent("JotNote", isDirectory: true)
                .resolvingSymlinksInPath()
                .standardizedFileURL
        }
    }

    /// Current Note Folder URL resolved from preferences or the default `~/Documents/JotNote` location.
    public var noteFolderURL: URL {
        if let configuredPath = preferences.noteFolderPath, !configuredPath.isEmpty {
            return canonicalURL(for: URL(fileURLWithPath: configuredPath, isDirectory: true))
        }
        return canonicalURL(for: defaultFolderURL)
    }

    /// Ensures the active Note Folder exists on disk and returns its URL.
    @discardableResult
    public func ensureNoteFolderExists() throws -> URL {
        let folderURL = noteFolderURL
        if !fileManager.fileExists(atPath: folderURL.path) {
            try fileManager.createDirectory(at: folderURL, withIntermediateDirectories: true)
        }
        return canonicalURL(for: folderURL)
    }

    /// Ensures the active Note Folder exists on disk and reveals it in Finder (or via injected opener).
    @discardableResult
    public func openInFinder(using opener: (URL) -> Bool = { NSWorkspace.shared.open($0) }) throws -> Bool {
        let folderURL = try ensureNoteFolderExists()
        return opener(folderURL)
    }

    /// Returns true if `url` resides inside the current Note Folder.
    public func contains(_ url: URL) -> Bool {
        let folderPath = canonicalURL(for: noteFolderURL).path
        let candidateParent = canonicalURL(for: url.deletingLastPathComponent()).path
        return candidateParent == folderPath
    }

    private func canonicalURL(for url: URL) -> URL {
        let standardized = url.standardizedFileURL
        if let resolvedCString = realpath(standardized.path, nil) {
            defer { free(resolvedCString) }
            let resolvedPath = String(cString: resolvedCString)
            return URL(fileURLWithPath: resolvedPath, isDirectory: standardized.hasDirectoryPath).standardizedFileURL
        }
        let parent = standardized.deletingLastPathComponent()
        if parent.path != standardized.path,
           let parentResolvedCString = realpath(parent.path, nil) {
            defer { free(parentResolvedCString) }
            let parentPath = String(cString: parentResolvedCString)
            return URL(fileURLWithPath: parentPath, isDirectory: true)
                .appendingPathComponent(standardized.lastPathComponent, isDirectory: standardized.hasDirectoryPath)
                .standardizedFileURL
        }
        return standardized
    }

    /// Allocates a collision-free `.md` URL inside the Note Folder for a newly created Note.
    public func allocateNewNoteURL(at date: Date = Date()) throws -> URL {
        let folderURL = try ensureNoteFolderExists()
        let baseName = "Untitled \(Self.fallbackTimestampFormatter.string(from: date))"
        return uniqueNoteURL(baseName: baseName, in: folderURL)
    }

    /// Writes UTF-8 Note text atomically to `url`.
    public func writeAtomically(_ content: String, to url: URL) throws {
        try ensureNoteFolderExists()
        let data = Data(content.utf8)
        try data.write(to: url, options: .atomic)
    }

    /// Reads UTF-8 Note text from `url`.
    public func readNote(at url: URL) throws -> String {
        try String(contentsOf: url, encoding: .utf8)
    }

    /// Deletes the `.md` file at `url` if it exists on disk.
    public func deleteNoteIfExists(at url: URL) throws {
        guard fileManager.fileExists(atPath: url.path) else { return }
        try fileManager.removeItem(at: url)
    }

    private func uniqueNoteURL(baseName: String, in folderURL: URL) -> URL {
        let firstCandidate = folderURL.appendingPathComponent("\(baseName).md", isDirectory: false)
        if !fileManager.fileExists(atPath: firstCandidate.path) {
            return firstCandidate
        }

        var suffix = 2
        while true {
            let candidate = folderURL.appendingPathComponent("\(baseName) \(suffix).md", isDirectory: false)
            if !fileManager.fileExists(atPath: candidate.path) {
                return candidate
            }
            suffix += 1
        }
    }
}
