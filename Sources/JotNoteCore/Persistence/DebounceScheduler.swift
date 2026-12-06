import Foundation

/// Schedules a single debounced action on the main actor, replacing any prior pending action.
@MainActor
public protocol DebounceScheduler: AnyObject {
    func schedule(after delay: TimeInterval, action: @escaping @MainActor () -> Void)
    func cancel()
}

/// Live `DispatchQueue.main`-backed `DebounceScheduler`.
@MainActor
public final class DispatchDebounceScheduler: DebounceScheduler {
    private var pendingWorkItem: DispatchWorkItem?

    public init() {}

    public func schedule(after delay: TimeInterval, action: @escaping @MainActor () -> Void) {
        cancel()
        var workItem: DispatchWorkItem?
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let workItem, self.pendingWorkItem === workItem, !workItem.isCancelled else {
                    return
                }
                self.pendingWorkItem = nil
                action()
            }
        }
        workItem = item
        pendingWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, delay), execute: item)
    }

    public func cancel() {
        pendingWorkItem?.cancel()
        pendingWorkItem = nil
    }
}

/// Deterministic test `DebounceScheduler` that captures the latest pending closure for manual firing.
@MainActor
public final class ManualDebounceScheduler: DebounceScheduler {
    private var pendingAction: (@MainActor () -> Void)?
    public private(set) var lastScheduledDelay: TimeInterval?
    public private(set) var scheduledCount = 0
    public private(set) var cancelledCount = 0

    public init() {}

    public var hasPendingAction: Bool {
        pendingAction != nil
    }

    public func schedule(after delay: TimeInterval, action: @escaping @MainActor () -> Void) {
        lastScheduledDelay = delay
        scheduledCount += 1
        pendingAction = action
    }

    public func cancel() {
        if pendingAction != nil {
            cancelledCount += 1
        }
        pendingAction = nil
    }

    public func firePending() {
        guard let action = pendingAction else { return }
        pendingAction = nil
        action()
    }
}
