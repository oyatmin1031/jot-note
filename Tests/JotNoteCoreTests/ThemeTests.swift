import AppKit
import Foundation
import Testing
@testable import JotNoteCore

@Suite("Theme System")
@MainActor
struct ThemeTests {
    private final class StubFocusAdapter: WorkspaceFocusAdapter {
        func frontmostApplicationPID() -> pid_t? { nil }
        func ownProcessIdentifier() -> pid_t { 101 }
        func activateOwnApplication() {}
        func activateApplication(pid: pid_t) {}
    }

    @Test("AppTheme cases expose expected display names, appearances, and distinct palettes")
    func appThemeDefinitions() {
        #expect(AppTheme.allCases == [.system, .catppuccinMocha, .flexokiLight])

        #expect(AppTheme.system.displayName == "System")
        #expect(AppTheme.system.preferredAppearance == nil)
        #expect(AppTheme.system.palette.usesVibrancyBackground == true)

        #expect(AppTheme.catppuccinMocha.displayName == "Catppuccin Mocha")
        #expect(AppTheme.catppuccinMocha.preferredAppearance?.name == .darkAqua)
        #expect(AppTheme.catppuccinMocha.palette.usesVibrancyBackground == false)

        #expect(AppTheme.flexokiLight.displayName == "Flexoki Light")
        #expect(AppTheme.flexokiLight.preferredAppearance?.name == .aqua)
        #expect(AppTheme.flexokiLight.palette.usesVibrancyBackground == false)

        #expect(AppTheme.catppuccinMocha.palette.windowBackground != AppTheme.flexokiLight.palette.windowBackground)
        #expect(AppTheme.catppuccinMocha.palette.text != AppTheme.flexokiLight.palette.text)
    }

    @Test("CapturePanelController applies saved theme and updates panel, header, and editor live preview")
    func capturePanelAppliesTheme() throws {
        let preferences = InMemoryPreferencesStore(theme: .catppuccinMocha)
        let controller = CapturePanelController(
            preferences: preferences,
            workspaceFocus: StubFocusAdapter(),
            screenProvider: { (CGRect(x: 0, y: 0, width: 1440, height: 900), [CGRect(x: 0, y: 0, width: 1440, height: 900)]) }
        )
        defer {
            controller.panel.delegate = nil
            controller.panel.close()
        }

        #expect(controller.panel.appearance?.name == .darkAqua)
        #expect(controller.editorView.currentTheme == .catppuccinMocha)
        #expect(controller.editorView.insertionPointColor == AppTheme.catppuccinMocha.palette.insertionPoint)

        controller.editorView.string = "# Heading\n\n`code` and [link](https://example.com)\n\ncaret"
        let end = (controller.editorView.string as NSString).length
        controller.editorView.setSelectedRange(NSRange(location: end, length: 0))

        let storage = try #require(controller.editorView.textStorage)
        let headingColor = storage.attribute(.foregroundColor, at: 2, effectiveRange: nil) as? NSColor
        #expect(headingColor == AppTheme.catppuccinMocha.palette.headingColor(level: 1))

        controller.applyTheme(.flexokiLight)

        #expect(controller.panel.appearance?.name == .aqua)
        #expect(controller.editorView.currentTheme == .flexokiLight)
        #expect(controller.editorView.insertionPointColor == AppTheme.flexokiLight.palette.insertionPoint)

        let updatedHeadingColor = storage.attribute(.foregroundColor, at: 2, effectiveRange: nil) as? NSColor
        #expect(updatedHeadingColor == AppTheme.flexokiLight.palette.headingColor(level: 1))

        let inlineCodeLoc = (controller.editorView.string as NSString).range(of: "code").location
        let inlineCodeColor = storage.attribute(.foregroundColor, at: inlineCodeLoc, effectiveRange: nil) as? NSColor
        #expect(inlineCodeColor == AppTheme.flexokiLight.palette.inlineCodeText)

        controller.applyTheme(.system)
        #expect(controller.panel.appearance == nil)
        #expect(controller.editorView.currentTheme == .system)
    }

    @Test("SettingsModel persists theme changes and notifies CapturePanelController")
    func settingsModelThemePersistenceAndNotification() {
        let suiteName = "com.jotnote.themetests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let preferences = UserDefaultsPreferencesStore(defaults: defaults)
        #expect(preferences.theme == .system)

        let folderManager = NoteFolderManager(preferences: preferences)
        let activeNote = ActiveNoteController(preferences: preferences, folderManager: folderManager)
        let hotkeyManager = GlobalHotkeyManager {}
        let model = SettingsModel(
            preferences: preferences,
            folderManager: folderManager,
            activeNoteController: activeNote,
            hotkeyManager: hotkeyManager,
            launchAtLoginService: InMemoryLaunchAtLoginService()
        )

        var notified: [AppTheme] = []
        model.onThemeChanged = { notified.append($0) }

        model.setTheme(.catppuccinMocha)
        #expect(model.theme == .catppuccinMocha)
        #expect(preferences.theme == .catppuccinMocha)
        #expect(notified == [.catppuccinMocha])

        let reloadedStore = UserDefaultsPreferencesStore(defaults: defaults)
        #expect(reloadedStore.theme == .catppuccinMocha)

        model.setTheme(.flexokiLight)
        #expect(reloadedStore.theme == .flexokiLight)
        #expect(notified == [.catppuccinMocha, .flexokiLight])
    }
}
