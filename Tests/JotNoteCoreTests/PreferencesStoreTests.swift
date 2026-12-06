import Carbon.HIToolbox
import CoreGraphics
import Foundation
import Testing
@testable import JotNoteCore

@Suite("PreferencesStore & ShortcutSpec")
struct PreferencesStoreTests {
    @Test("Default capture shortcut is Cmd+J")
    func defaultCaptureShortcut() {
        let shortcut = ShortcutSpec.defaultCaptureShortcut
        #expect(shortcut.keyCode == UInt32(kVK_ANSI_J))
        #expect(shortcut.modifiers == UInt32(cmdKey))
        #expect(shortcut.displayString == "⌘J")
        #expect(shortcut.menuKeyEquivalent == "j")
        #expect(shortcut.cocoaModifierFlags == [.command])
    }

    @Test("ShortcutSpec formats modifier symbols and key labels")
    func shortcutFormatting() {
        let cmdShiftP = ShortcutSpec(
            keyCode: UInt32(kVK_ANSI_P),
            modifiers: UInt32(cmdKey | shiftKey)
        )
        #expect(cmdShiftP.displayString == "⇧⌘P")

        let ctrlOptJ = ShortcutSpec(
            keyCode: UInt32(kVK_ANSI_J),
            modifiers: UInt32(controlKey | optionKey)
        )
        #expect(ctrlOptJ.displayString == "⌃⌥J")
    }

    @Test("InMemoryPreferencesStore starts with expected defaults and mutates")
    func inMemoryDefaultsAndMutation() {
        let store = InMemoryPreferencesStore()
        #expect(store.globalShortcut == .defaultCaptureShortcut)
        #expect(store.noteFolderPath == nil)
        #expect(store.activeNotePath == nil)
        #expect(store.capturePanelFrame == nil)
        #expect(store.editorFontSize == 15)
        #expect(store.isPinned == false)
        #expect(store.theme == .system)

        let customFrame = CGRect(x: 120, y: 240, width: 600, height: 480)
        let customShortcut = ShortcutSpec(keyCode: UInt32(kVK_ANSI_K), modifiers: UInt32(cmdKey | shiftKey))
        store.globalShortcut = customShortcut
        store.noteFolderPath = "/tmp/Notes"
        store.activeNotePath = "/tmp/Notes/Hello.md"
        store.capturePanelFrame = customFrame
        store.editorFontSize = 18
        store.isPinned = true
        store.theme = .catppuccinMocha

        #expect(store.globalShortcut == customShortcut)
        #expect(store.noteFolderPath == "/tmp/Notes")
        #expect(store.activeNotePath == "/tmp/Notes/Hello.md")
        #expect(store.capturePanelFrame == customFrame)
        #expect(store.editorFontSize == 18)
        #expect(store.isPinned == true)
        #expect(store.theme == .catppuccinMocha)
    }

    @Test("UserDefaultsPreferencesStore persists and reloads all settings")
    func userDefaultsRoundTrip() {
        let suiteName = "com.jotnote.tests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            Issue.record("Failed to create isolated UserDefaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let writer = UserDefaultsPreferencesStore(defaults: defaults)
        #expect(writer.globalShortcut == .defaultCaptureShortcut)
        #expect(writer.isPinned == false)
        #expect(writer.editorFontSize == 15)

        let customShortcut = ShortcutSpec(keyCode: UInt32(kVK_ANSI_M), modifiers: UInt32(cmdKey | optionKey))
        let frame = CGRect(x: 100, y: 150, width: 560, height: 420)
        writer.globalShortcut = customShortcut
        writer.noteFolderPath = "/Users/test/Documents/JotNote"
        writer.activeNotePath = "/Users/test/Documents/JotNote/Draft.md"
        writer.capturePanelFrame = frame
        writer.editorFontSize = 17
        writer.isPinned = true
        writer.theme = .flexokiLight

        let reader = UserDefaultsPreferencesStore(defaults: defaults)
        #expect(reader.globalShortcut == customShortcut)
        #expect(reader.noteFolderPath == "/Users/test/Documents/JotNote")
        #expect(reader.activeNotePath == "/Users/test/Documents/JotNote/Draft.md")
        #expect(reader.capturePanelFrame == frame)
        #expect(reader.editorFontSize == 17)
        #expect(reader.isPinned == true)
        #expect(reader.theme == .flexokiLight)

        reader.noteFolderPath = nil
        reader.activeNotePath = nil
        reader.capturePanelFrame = nil

        let reloaded = UserDefaultsPreferencesStore(defaults: defaults)
        #expect(reloaded.noteFolderPath == nil)
        #expect(reloaded.activeNotePath == nil)
        #expect(reloaded.capturePanelFrame == nil)
    }
}
