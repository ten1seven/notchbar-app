import AppKit
import ApplicationServices

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: NotchPanelController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Shows the system prompt once if we aren't trusted yet; the drawer also explains what to do.
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        controller = NotchPanelController()
    }
}

@main
enum Main {
    static func main() {
        let app = NSApplication.shared
        if Snapshot.runIfRequested() { return }
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}
