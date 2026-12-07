import AppKit
import Sparkle

/// Owns Sparkle's updater and turns scheduled update alerts into a quiet menu bar reminder,
/// so a background check never takes focus away from the Note being written.
@MainActor
final class AppUpdater: NSObject {
    /// Called with the new version when a scheduled check finds an update, and with `nil` once it has been handled.
    var onAvailableVersionChanged: ((String?) -> Void)?

    private var controller: SPUStandardUpdaterController?

    /// Returns `nil` for local builds, which are packaged without an update feed and must not update themselves.
    init?(bundle: Bundle = .main) {
        guard bundle.object(forInfoDictionaryKey: "SUFeedURL") != nil,
              bundle.object(forInfoDictionaryKey: "SUPublicEDKey") != nil
        else { return nil }
        super.init()
    }

    func start() {
        guard controller == nil else { return }
        controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: self
        )
    }

    /// Starts a check, or brings an update that was already found to the front.
    func checkForUpdates() {
        controller?.checkForUpdates(nil)
    }
}

extension AppUpdater: @preconcurrency SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem,
        andInImmediateFocus immediateFocus: Bool
    ) -> Bool {
        false
    }

    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool,
        forUpdate update: SUAppcastItem,
        state: SPUUserUpdateState
    ) {
        guard !handleShowingUpdate else { return }
        onAvailableVersionChanged?(update.displayVersionString)
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        onAvailableVersionChanged?(nil)
    }

    func standardUserDriverWillFinishUpdateSession() {
        onAvailableVersionChanged?(nil)
    }
}
