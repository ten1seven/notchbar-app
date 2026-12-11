import AppKit
import Combine
import Sparkle

/// Sparkle auto-updates. Checks daily against the appcast on the project's GitHub Pages site
/// (SUFeedURL in Info.plist) and installs only updates signed with the project's EdDSA key.
@MainActor
final class Updater: NSObject, ObservableObject, SPUStandardUserDriverDelegate {
    static let shared = Updater()

    /// A version the daily check found that hasn't been looked at yet. Notchbar has no Dock icon,
    /// so Sparkle's window could open unseen behind other apps; the panel and Settings offer it
    /// instead.
    @Published private(set) var availableVersion: String?
    private var controller: SPUStandardUpdaterController?

    override private init() {
        super.init()
        // Copies run from the project's build folder never update themselves.
        guard Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil,
              !Bundle.main.bundlePath.contains("/build/") else { return }
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: self)
    }

    var isAvailable: Bool { controller != nil }

    func checkForUpdates() {
        NSApp.activate(ignoringOtherApps: true)
        controller?.checkForUpdates(nil)
    }

    // MARK: Gentle reminders for a background app

    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem,
                                                                          andInImmediateFocus immediateFocus: Bool) -> Bool {
        immediateFocus
    }

    nonisolated func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool,
                                                               forUpdate update: SUAppcastItem,
                                                               state: SPUUserUpdateState) {
        guard !state.userInitiated else { return }
        let version = update.displayVersionString
        Task { @MainActor in self.availableVersion = version }
    }

    nonisolated func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        Task { @MainActor in self.availableVersion = nil }
    }

    nonisolated func standardUserDriverWillFinishUpdateSession() {
        Task { @MainActor in self.availableVersion = nil }
    }
}
