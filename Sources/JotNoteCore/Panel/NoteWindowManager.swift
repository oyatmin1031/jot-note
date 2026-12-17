import AppKit
import UniformTypeIdentifiers

/// Brings Jot Note forward or hides it, so the global shortcut can be tested without a running app.
@MainActor
public protocol AppActivating: AnyObject {
    /// True while Jot Note is the frontmost app.
    var isActive: Bool { get }
    /// Brings every Jot Note window forward. (`NSApp.activate` would raise only the key and main windows.)
    func activateAllWindows()
    /// Hides Jot Note, which returns focus to the app used before it.
    func hide()
}

@MainActor
public final class SystemAppActivation: AppActivating {
    public init() {}

    public var isActive: Bool { NSApp.isActive }

    public func activateAllWindows() {
        NSRunningApplication.current.activate(options: [.activateAllWindows])
    }

    public func hide() {
        NSApp.hide(nil)
    }
}

/// Creates, opens, restores and closes Note Windows, keeps one window per Note,
/// persists their records, and fans app-wide editor settings out to all of them.
@MainActor
public final class NoteWindowManager {
    public typealias FilePicker = (_ initialDirectory: URL) -> URL?
    public typealias MessagePresenter = (_ message: String) -> Void
    public typealias NoteControllerFactory = (_ locationStore: NoteLocationStore) -> NoteController

    public static let defaultWindowSize = NSSize(width: 520, height: 560)

    public private(set) var windows: [NoteWindowController] = []

    /// Window list or titles changed (menu bar menu refresh).
    public var onWindowsChanged: (() -> Void)?
    public var onOpenNoteFolderRequested: (() -> Void)?
    public var onOpenSettingsRequested: (() -> Void)?

    private let preferences: PreferencesStore
    private let folderManager: NoteFolderManager
    private let makeNoteController: NoteControllerFactory
    private let filePicker: FilePicker
    private let presentMessage: MessagePresenter
    private let screenFrameProvider: () -> CGRect
    private let appActivation: AppActivating
    private var isPersistenceSuspended = false
    /// Note Windows in the order they last became key, most recent last.
    private var recentlyFocused: [NoteWindowController] = []

    public init(
        preferences: PreferencesStore,
        folderManager: NoteFolderManager,
        makeNoteController: NoteControllerFactory? = nil,
        filePicker: FilePicker? = nil,
        presentMessage: MessagePresenter? = nil,
        screenFrameProvider: (() -> CGRect)? = nil,
        appActivation: AppActivating? = nil
    ) {
        self.preferences = preferences
        self.folderManager = folderManager
        self.makeNoteController = makeNoteController ?? { store in
            NoteController(preferences: preferences, folderManager: folderManager, locationStore: store)
        }
        self.filePicker = filePicker ?? Self.defaultFilePicker
        self.presentMessage = presentMessage ?? Self.defaultMessagePresenter
        self.screenFrameProvider = screenFrameProvider ?? {
            NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        }
        self.appActivation = appActivation ?? SystemAppActivation()
    }

    // MARK: Global shortcut

    /// Hides Jot Note when one of its Note Windows is in front. Otherwise brings every Note Window forward and focuses
    /// the one used last; with none open, reopens the Note closed last, or an empty Note if that file is gone.
    public func toggleFromGlobalShortcut() {
        if appActivation.isActive, windows.contains(where: { $0.window.isKeyWindow }) {
            appActivation.hide()
            return
        }
        guard !windows.isEmpty else {
            reopenLastClosedNote()
            return
        }
        appActivation.activateAllWindows()
        let mostRecent = recentlyFocused.last ?? windows.last
        mostRecent?.show()
    }

    private func reopenLastClosedNote() {
        if let path = preferences.lastClosedNotePath,
           FileManager.default.fileExists(atPath: path),
           openNote(at: URL(fileURLWithPath: path)) != nil {
            return
        }
        newNoteWindow()
    }

    // MARK: Creating and opening

    /// Opens an empty Note Window; its file is created on first input.
    @discardableResult
    public func newNoteWindow() -> NoteWindowController {
        let controller = makeWindow(frame: nextWindowFrame(), isPinned: false, locationStore: ObservableNoteLocationStore())
        controller.show()
        return controller
    }

    /// Shows the file dialog (starting in the Note Folder) and opens the chosen Note.
    /// `requester` is the Note Window that asked; it is reused if it is still untouched.
    public func presentOpenPanel(requester: NoteWindowController? = nil) {
        guard let url = filePicker(folderManager.noteFolderURL) else { return }
        openNote(at: url, reusing: requester)
    }

    /// Opens `url` in a Note Window, focusing the existing window if it is already open.
    @discardableResult
    public func openNote(at url: URL, reusing requester: NoteWindowController? = nil) -> NoteWindowController? {
        let target = url.standardizedFileURL
        if let existing = window(showing: target) {
            existing.show()
            return existing
        }

        let controller: NoteWindowController
        if let requester, requester.isUntouched, windows.contains(where: { $0 === requester }) {
            controller = requester
        } else {
            controller = makeWindow(frame: nextWindowFrame(), isPinned: false, locationStore: ObservableNoteLocationStore())
        }
        do {
            try controller.noteController.open(url: target)
        } catch {
            if controller !== requester { discard(controller) }
            presentMessage(error.localizedDescription)
            return nil
        }
        persistRecords()
        controller.show()
        return controller
    }

    public func window(showing url: URL) -> NoteWindowController? {
        windows.first { controller in
            guard let noteURL = controller.noteController.noteURL else { return false }
            return sameFile(noteURL, url)
        }
    }

    // MARK: Lifecycle

    /// Reopens Note Windows saved at last quit, skipping windows whose file is gone or that never had content.
    public func restoreWindows() {
        isPersistenceSuspended = true
        defer {
            isPersistenceSuspended = false
            persistRecords()
        }
        for record in preferences.noteWindowRecords {
            guard let path = record.notePath else { continue }
            let url = URL(fileURLWithPath: path).standardizedFileURL
            guard FileManager.default.fileExists(atPath: url.path),
                  window(showing: url) == nil else { continue }
            let controller = makeWindow(
                frame: record.frame,
                isPinned: record.isPinned,
                isTranslucentWhenInactive: record.isTranslucentWhenInactive,
                locationStore: ObservableNoteLocationStore()
            )
            do {
                try controller.noteController.open(url: url, isTitleExplicit: record.isTitleExplicit)
                controller.window.orderFront(nil)
            } catch {
                discard(controller)
            }
        }
        adoptCapturePanelNote()
    }

    /// Reopens the Note the removed Capture Panel was editing (ADR 0006) in a Note Window where the panel was,
    /// once, then forgets the panel's state.
    private func adoptCapturePanelNote() {
        guard let path = preferences.activeNotePath else { return }
        defer {
            preferences.activeNotePath = nil
            preferences.capturePanelFrame = nil
        }
        let url = URL(fileURLWithPath: path).standardizedFileURL
        guard FileManager.default.fileExists(atPath: url.path), window(showing: url) == nil else { return }
        let screen = screenFrameProvider()
        let frame = preferences.capturePanelFrame.map {
            CapturePanelLayout.resolveFrame(savedFrame: $0, activeScreenFrame: screen, visibleScreenFrames: [screen])
        } ?? nextWindowFrame()
        let controller = makeWindow(
            frame: frame,
            isPinned: preferences.isPinned,
            isTranslucentWhenInactive: preferences.isCapturePanelTranslucentWhenInactive,
            locationStore: ObservableNoteLocationStore()
        )
        do {
            try controller.noteController.open(url: url, isTitleExplicit: preferences.isActiveNoteTitleExplicit)
            controller.window.orderFront(nil)
        } catch {
            discard(controller)
        }
    }

    /// Flushes every Note Window and keeps their records for restore (app termination).
    public func flushForTermination() {
        // Flush first so windows whose first edit was still pending get a file path in their record.
        for controller in windows {
            controller.flush()
        }
        persistRecords()
        isPersistenceSuspended = true
    }

    /// Flushes and closes every Note Window and forgets them (Note Folder change).
    public func closeAll() {
        for controller in windows {
            controller.close()
        }
        windows.removeAll()
        recentlyFocused.removeAll()
        // Its Note is in the old Note Folder.
        preferences.lastClosedNotePath = nil
        persistRecords()
        onWindowsChanged?()
    }

    // MARK: App-wide settings

    public func applyTheme(_ theme: AppTheme) {
        windows.forEach { $0.applyTheme(theme) }
    }

    public func applyEditorFonts(_ fonts: EditorFontSelection) {
        windows.forEach { $0.applyEditorFonts(fonts) }
    }

    public func zoomIn() {
        setEditorFontSize(preferences.editorFontSize + PreferencesDefaults.editorFontZoomStep)
    }

    public func zoomOut() {
        setEditorFontSize(preferences.editorFontSize - PreferencesDefaults.editorFontZoomStep)
    }

    public func resetZoom() {
        setEditorFontSize(PreferencesDefaults.editorFontSize)
    }

    /// Sets the editor font size of every Note Window, within the allowed range (persisted).
    public func setEditorFontSize(_ size: CGFloat) {
        let clamped = max(PreferencesDefaults.minEditorFontSize, min(PreferencesDefaults.maxEditorFontSize, size))
        preferences.editorFontSize = clamped
        windows.forEach { $0.applyEditorFontSize(clamped) }
    }

    public func applyInactiveOpacity(_ opacity: CGFloat) {
        windows.forEach { $0.applyInactiveOpacity(opacity) }
    }

    // MARK: Private

    private func makeWindow(
        frame: NSRect,
        isPinned: Bool,
        isTranslucentWhenInactive: Bool = false,
        locationStore: ObservableNoteLocationStore
    ) -> NoteWindowController {
        let noteController = makeNoteController(locationStore)
        let controller = NoteWindowController(
            frame: frame,
            fontSize: preferences.editorFontSize,
            isPinned: isPinned,
            isTranslucentWhenInactive: isTranslucentWhenInactive,
            inactiveOpacity: preferences.inactiveWindowOpacity,
            theme: preferences.theme,
            locationStore: locationStore,
            noteController: noteController
        )
        controller.onRecordChanged = { [weak self] _ in self?.persistRecords() }
        controller.onStateChanged = { [weak self] _ in self?.onWindowsChanged?() }
        controller.onDidClose = { [weak self] closed in self?.handleClosed(closed) }
        controller.onDidBecomeKey = { [weak self] focused in
            self?.recentlyFocused.removeAll { $0 === focused }
            self?.recentlyFocused.append(focused)
        }
        controller.onNewNoteWindowRequested = { [weak self] in self?.newNoteWindow() }
        controller.onOpenNoteRequested = { [weak self] requester in self?.presentOpenPanel(requester: requester) }
        controller.onZoomIn = { [weak self] in self?.zoomIn() }
        controller.onZoomOut = { [weak self] in self?.zoomOut() }
        controller.onResetZoom = { [weak self] in self?.resetZoom() }
        controller.onOpenNoteFolderRequested = { [weak self] in self?.onOpenNoteFolderRequested?() }
        controller.onOpenSettingsRequested = { [weak self] in self?.onOpenSettingsRequested?() }
        windows.append(controller)
        persistRecords()
        onWindowsChanged?()
        return controller
    }

    private func handleClosed(_ controller: NoteWindowController) {
        if let noteURL = controller.noteController.noteURL {
            preferences.lastClosedNotePath = noteURL.path
        }
        windows.removeAll { $0 === controller }
        recentlyFocused.removeAll { $0 === controller }
        persistRecords()
        onWindowsChanged?()
    }

    private func discard(_ controller: NoteWindowController) {
        windows.removeAll { $0 === controller }
        recentlyFocused.removeAll { $0 === controller }
        controller.window.orderOut(nil)
        persistRecords()
        onWindowsChanged?()
    }

    private func persistRecords() {
        guard !isPersistenceSuspended else { return }
        preferences.noteWindowRecords = windows.map(\.record)
    }

    private func nextWindowFrame() -> NSRect {
        if let last = windows.last?.window.frame {
            return last.offsetBy(dx: 24, dy: -24)
        }
        let screen = screenFrameProvider()
        let size = Self.defaultWindowSize
        return NSRect(
            x: screen.midX - size.width / 2,
            y: screen.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

    private func sameFile(_ lhs: URL, _ rhs: URL) -> Bool {
        lhs.standardizedFileURL.resolvingSymlinksInPath().path == rhs.standardizedFileURL.resolvingSymlinksInPath().path
    }

    private static func defaultFilePicker(initialDirectory: URL) -> URL? {
        let panel = NSOpenPanel()
        panel.title = "Open Note"
        panel.prompt = "Open"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = initialDirectory
        if let markdown = UTType(filenameExtension: "md") {
            panel.allowedContentTypes = [markdown]
        }
        NSApp.activate(ignoringOtherApps: true)
        return panel.runModal() == .OK ? panel.url : nil
    }

    private static func defaultMessagePresenter(message: String) {
        let alert = NSAlert()
        alert.messageText = "Can't Open Note"
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.runModal()
    }
}
