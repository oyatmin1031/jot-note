import Carbon.HIToolbox
import Foundation

/// Abstracts OS global hotkey registration so `GlobalHotkeyManager` can be unit tested without Carbon side effects.
public protocol HotkeyRegistrar: AnyObject {
    func register(shortcut: ShortcutSpec, handler: @escaping () -> Void) -> Bool
    func unregister()
}

/// Carbon `RegisterEventHotKey` / `InstallEventHandler` implementation (requires no Accessibility permissions).
public final class CarbonHotkeyRegistrar: HotkeyRegistrar {
    private static let hotKeySignature: OSType = 0x4A4F544E // 'JOTN'
    private static let hotKeyID: UInt32 = 1

    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRef: EventHotKeyRef?
    private var handler: (() -> Void)?

    public init() {}

    deinit {
        unregister()
    }

    public func register(shortcut: ShortcutSpec, handler: @escaping () -> Void) -> Bool {
        unregister()
        self.handler = handler

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let userData = Unmanaged.passUnretained(self).toOpaque()
        let installStatus = InstallEventHandler(
            GetEventDispatcherTarget(),
            carbonHotKeyCallback,
            1,
            &eventSpec,
            userData,
            &eventHandlerRef
        )

        guard installStatus == noErr else {
            unregister()
            return false
        }

        let id = EventHotKeyID(signature: Self.hotKeySignature, id: Self.hotKeyID)
        let registerStatus = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.modifiers,
            id,
            GetEventDispatcherTarget(),
            0,
            &hotKeyRef
        )

        guard registerStatus == noErr, hotKeyRef != nil else {
            unregister()
            return false
        }

        return true
    }

    public func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
        handler = nil
    }

    fileprivate func handleCarbonEvent(_ event: EventRef?) -> OSStatus {
        guard let event else { return OSStatus(eventNotHandledErr) }

        var incomingID = EventHotKeyID()
        let status = GetEventParameter(
            event,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &incomingID
        )

        guard
            status == noErr,
            incomingID.signature == Self.hotKeySignature,
            incomingID.id == Self.hotKeyID
        else {
            return OSStatus(eventNotHandledErr)
        }

        if Thread.isMainThread {
            handler?()
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.handler?()
            }
        }
        return noErr
    }
}

private func carbonHotKeyCallback(
    nextHandler: EventHandlerCallRef?,
    event: EventRef?,
    userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let userData else { return OSStatus(eventNotHandledErr) }
    let registrar = Unmanaged<CarbonHotkeyRegistrar>.fromOpaque(userData).takeUnretainedValue()
    return registrar.handleCarbonEvent(event)
}

/// Manages registration lifecycle for the active global Capture Panel shortcut.
public final class GlobalHotkeyManager {
    private let registrar: HotkeyRegistrar
    private let onTrigger: () -> Void

    public private(set) var currentShortcut: ShortcutSpec?
    public private(set) var isRegistered = false

    public init(
        registrar: HotkeyRegistrar = CarbonHotkeyRegistrar(),
        onTrigger: @escaping () -> Void
    ) {
        self.registrar = registrar
        self.onTrigger = onTrigger
    }

    deinit {
        unregister()
    }

    @discardableResult
    public func register(_ shortcut: ShortcutSpec) -> Bool {
        if isRegistered {
            registrar.unregister()
        }

        let success = registrar.register(shortcut: shortcut) { [weak self] in
            self?.onTrigger()
        }

        if success {
            currentShortcut = shortcut
            isRegistered = true
        } else {
            currentShortcut = nil
            isRegistered = false
        }
        return success
    }

    public func unregister() {
        guard isRegistered || currentShortcut != nil else { return }
        registrar.unregister()
        currentShortcut = nil
        isRegistered = false
    }
}
