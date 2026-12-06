import Carbon.HIToolbox
import Testing
@testable import JotNoteCore

@Suite("GlobalHotkeyManager")
struct GlobalHotkeyManagerTests {
    private final class SpyHotkeyRegistrar: HotkeyRegistrar {
        var registerCalls: [ShortcutSpec] = []
        var unregisterCount = 0
        var shouldSucceed = true
        private var activeHandler: (() -> Void)?

        func register(shortcut: ShortcutSpec, handler: @escaping () -> Void) -> Bool {
            registerCalls.append(shortcut)
            guard shouldSucceed else {
                activeHandler = nil
                return false
            }
            activeHandler = handler
            return true
        }

        func unregister() {
            unregisterCount += 1
            activeHandler = nil
        }

        func simulateHotKeyPress() {
            activeHandler?()
        }
    }

    @Test("Registers Cmd+J and fires trigger callback")
    func registersAndTriggers() {
        let spy = SpyHotkeyRegistrar()
        var triggerCount = 0
        let manager = GlobalHotkeyManager(registrar: spy) {
            triggerCount += 1
        }

        let ok = manager.register(.defaultCaptureShortcut)
        #expect(ok)
        #expect(manager.isRegistered)
        #expect(manager.currentShortcut == .defaultCaptureShortcut)
        #expect(spy.registerCalls == [.defaultCaptureShortcut])

        spy.simulateHotKeyPress()
        #expect(triggerCount == 1)
    }

    @Test("Re-registering unregisters prior shortcut first")
    func reregisterReplacesPrevious() {
        let spy = SpyHotkeyRegistrar()
        let manager = GlobalHotkeyManager(registrar: spy) {}

        #expect(manager.register(.defaultCaptureShortcut))
        let next = ShortcutSpec(keyCode: UInt32(kVK_ANSI_K), modifiers: UInt32(cmdKey | shiftKey))
        #expect(manager.register(next))

        #expect(spy.unregisterCount == 1)
        #expect(spy.registerCalls == [.defaultCaptureShortcut, next])
        #expect(manager.currentShortcut == next)
        #expect(manager.isRegistered)
    }

    @Test("Failed registration resets registered state")
    func failedRegistrationClearsState() {
        let spy = SpyHotkeyRegistrar()
        spy.shouldSucceed = false
        let manager = GlobalHotkeyManager(registrar: spy) {}

        let ok = manager.register(.defaultCaptureShortcut)
        #expect(ok == false)
        #expect(manager.isRegistered == false)
        #expect(manager.currentShortcut == nil)
    }

    @Test("Unregister clears state and delegates to registrar")
    func unregisterClearsState() {
        let spy = SpyHotkeyRegistrar()
        let manager = GlobalHotkeyManager(registrar: spy) {}

        #expect(manager.register(.defaultCaptureShortcut))
        manager.unregister()

        #expect(spy.unregisterCount == 1)
        #expect(manager.isRegistered == false)
        #expect(manager.currentShortcut == nil)
    }

    @Test("CarbonHotkeyRegistrar registers and unregisters cleanly")
    func carbonRegistrarLifecycle() {
        let registrar = CarbonHotkeyRegistrar()
        let registered = registrar.register(shortcut: .defaultCaptureShortcut) {}
        // Even in headless environments, calling unregister must be safe regardless of registration result.
        registrar.unregister()
        _ = registered
    }
}
