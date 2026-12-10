import AppKit
import Foundation

/// Manages the local Note Folder directory and plain `.md` Note file operations on disk.
public final class NoteFolderManager {
    private let preferences: PreferencesStore
    private let fileManager: FileManager
    private let defaultFolderURL: URL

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

    private func canonicalFileURL(for url: URL) -> URL {
        let standardized = url.standardizedFileURL
        let parent = canonicalURL(for: standardized.deletingLastPathComponent())
        return parent
            .appendingPathComponent(standardized.lastPathComponent, isDirectory: standardized.hasDirectoryPath)
            .standardizedFileURL
    }

    /// Allocates a collision-free `.md` URL inside the Note Folder for a newly created Note.
    public func allocateNewNoteURL(at date: Date = Date()) throws -> URL {
        let baseName = NoteFilenameDeriver.fallbackBaseName(for: date)
        return try resolveUniqueNoteURL(baseName: baseName, excluding: nil)
    }

    /// Resolves a collision-free `.md` URL for `baseName`: next to `currentURL` when renaming (a Note stays in its own
    /// folder, even outside the Note Folder), otherwise in the Note Folder. `currentURL` itself (including case-only
    /// variants on APFS) is never a collision.
    public func resolveUniqueNoteURL(baseName: String, excluding currentURL: URL? = nil) throws -> URL {
        let folderURL = try currentURL?.deletingLastPathComponent() ?? ensureNoteFolderExists()
        return uniqueNoteURL(baseName: baseName, in: folderURL, excluding: currentURL)
    }

    /// Renames an existing Note `.md` file from `sourceURL` to `destinationURL`, supporting case-only renames.
    public func renameNote(from sourceURL: URL, to destinationURL: URL) throws {
        try ensureNoteFolderExists()
        let canonicalSource = canonicalFileURL(for: sourceURL)
        let canonicalDestination = canonicalFileURL(for: destinationURL)
        guard canonicalSource.path != canonicalDestination.path else { return }

        if fileManager.fileExists(atPath: canonicalDestination.path),
           !isSameFile(canonicalSource, canonicalDestination) {
            throw CocoaError(.fileWriteFileExists)
        }

        if Darwin.rename(canonicalSource.path, canonicalDestination.path) != 0 {
            let code = POSIXErrorCode(rawValue: errno) ?? .EIO
            throw POSIXError(code)
        }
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

    private func uniqueNoteURL(baseName: String, in folderURL: URL, excluding currentURL: URL?) -> URL {
        let firstCandidate = folderURL.appendingPathComponent("\(baseName).md", isDirectory: false)
        if isCandidateAvailable(firstCandidate, excluding: currentURL) {
            return firstCandidate
        }

        var suffix = 2
        while true {
            let candidate = folderURL.appendingPathComponent("\(baseName) \(suffix).md", isDirectory: false)
            if isCandidateAvailable(candidate, excluding: currentURL) {
                return candidate
            }
            suffix += 1
        }
    }

    private func isCandidateAvailable(_ candidate: URL, excluding currentURL: URL?) -> Bool {
        if !fileManager.fileExists(atPath: candidate.path) {
            return true
        }
        guard let currentURL else {
            return false
        }
        return isSameFile(candidate, currentURL)
    }

    private func isSameFile(_ lhs: URL, _ rhs: URL) -> Bool {
        let canonicalLHS = canonicalFileURL(for: lhs)
        let canonicalRHS = canonicalFileURL(for: rhs)
        if canonicalLHS.path == canonicalRHS.path {
            return true
        }
        guard
            let lhsAttrs = try? fileManager.attributesOfItem(atPath: canonicalLHS.path),
            let rhsAttrs = try? fileManager.attributesOfItem(atPath: canonicalRHS.path),
            let lhsDev = lhsAttrs[.systemNumber] as? NSNumber,
            let rhsDev = rhsAttrs[.systemNumber] as? NSNumber,
            let lhsIno = lhsAttrs[.systemFileNumber] as? NSNumber,
            let rhsIno = rhsAttrs[.systemFileNumber] as? NSNumber
        else {
            return false
        }
        return lhsDev == rhsDev && lhsIno == rhsIno
    }
}
