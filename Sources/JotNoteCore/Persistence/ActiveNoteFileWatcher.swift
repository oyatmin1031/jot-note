import Foundation

/// Abstracts watching the Active Note file on disk so external edits and deletions are detected.
@MainActor
public protocol ActiveNoteFileWatching: AnyObject {
    func startWatching(url: URL, onEvent: @escaping @MainActor () -> Void)
    func stopWatching()
}

/// Watches both the Active Note file and its parent Note Folder via `DispatchSourceFileSystemObject`
/// so both in-place writes and atomic temp-file replacements are observed reliably.
@MainActor
public final class ActiveNoteFileWatcher: ActiveNoteFileWatching {
    private final class SourceHolder {
        var fileSource: DispatchSourceFileSystemObject?
        var directorySource: DispatchSourceFileSystemObject?

        func cancelAll() {
            fileSource?.cancel()
            fileSource = nil
            directorySource?.cancel()
            directorySource = nil
        }

        deinit {
            cancelAll()
        }
    }

    private let holder = SourceHolder()
    private var watchedURL: URL?
    private var onEvent: (@MainActor () -> Void)?
    private var generation: UInt64 = 0

    public init() {}

    public func startWatching(url: URL, onEvent: @escaping @MainActor () -> Void) {
        let standardized = url.standardizedFileURL
        if watchedURL == standardized, holder.directorySource != nil {
            self.onEvent = onEvent
            if holder.fileSource == nil {
                installFileSource(for: standardized, generation: generation)
            }
            return
        }

        stopWatching()
        generation &+= 1
        let currentGeneration = generation
        watchedURL = standardized
        self.onEvent = onEvent

        installDirectorySource(for: standardized.deletingLastPathComponent(), generation: currentGeneration)
        installFileSource(for: standardized, generation: currentGeneration)
    }

    public func stopWatching() {
        generation &+= 1
        watchedURL = nil
        onEvent = nil
        holder.cancelAll()
    }

    private func installDirectorySource(for directoryURL: URL, generation currentGeneration: UInt64) {
        let fd = open(directoryURL.path, O_EVTONLY)
        guard fd >= 0 else { return }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .delete, .rename],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.handleSourceEvent(generation: currentGeneration, reattachFileSource: true)
            }
        }
        source.setCancelHandler {
            close(fd)
        }
        holder.directorySource = source
        source.resume()
    }

    private func installFileSource(for fileURL: URL, generation currentGeneration: UInt64) {
        holder.fileSource?.cancel()
        holder.fileSource = nil

        let fd = open(fileURL.path, O_EVTONLY)
        guard fd >= 0 else { return }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .delete, .rename, .attrib],
            queue: .main
        )
        source.setEventHandler { [weak self, weak source] in
            MainActor.assumeIsolated {
                let flags = source?.data ?? []
                let needsReattach = flags.contains(.delete) || flags.contains(.rename)
                self?.handleSourceEvent(generation: currentGeneration, reattachFileSource: needsReattach)
            }
        }
        source.setCancelHandler {
            close(fd)
        }
        holder.fileSource = source
        source.resume()
    }

    private func handleSourceEvent(generation eventGeneration: UInt64, reattachFileSource: Bool) {
        guard eventGeneration == generation, let watchedURL else { return }
        if reattachFileSource {
            installFileSource(for: watchedURL, generation: eventGeneration)
        }
        onEvent?()
    }
}
