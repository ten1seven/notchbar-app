import AppKit
import ApplicationServices

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: NotchPanelController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Shows the system prompt once if we aren't trusted yet; the drawer also explains what to do.
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        controller = NotchPanelController()
        // Starts the daily update check.
        _ = Updater.shared
    }

    /// Opening the app while it is already running: with no Dock icon or menu bar item, this is
    /// the way in from Finder or Spotlight.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        SettingsWindow.shared.show()
        return false
    }
}

@main
enum Main {
    static func main() {
        let app = NSApplication.shared
        if OhmDebug.runIfRequested() || Snapshot.runIfRequested() || NowPlayingWidget.runKeyIfRequested() { return }
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}
