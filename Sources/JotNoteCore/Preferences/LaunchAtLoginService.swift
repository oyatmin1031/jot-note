import Foundation
import ServiceManagement

/// Abstracts Launch at Login registration so Settings and menu bar toggles are testable without modifying OS login items.
public protocol LaunchAtLoginService: AnyObject {
    var isEnabled: Bool { get }
    func setEnabled(_ enabled: Bool) throws
}

/// Production `LaunchAtLoginService` backed by `SMAppService.mainApp`.
public final class SystemLaunchAtLoginService: LaunchAtLoginService {
    public init() {}

    public var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    public func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}

/// Deterministic in-memory `LaunchAtLoginService` for unit tests and previews.
public final class InMemoryLaunchAtLoginService: LaunchAtLoginService {
    public private(set) var isEnabled: Bool
    public var nextError: Error?

    public init(isEnabled: Bool = false) {
        self.isEnabled = isEnabled
    }

    public func setEnabled(_ enabled: Bool) throws {
        if let error = nextError {
            nextError = nil
            throw error
        }
        isEnabled = enabled
    }
}
