import AppKit
import ApplicationServices
import os

/// The built-in Messages widget: how many messages are unread, and a nudge while they stay unread.
///
/// The count is the badge on Messages' Dock icon, read through the Accessibility access Notchbar
/// already has. Nothing in Messages itself is read: no senders, no text. It follows that the
/// widget sees a count only while Messages is in the Dock, which it is whenever it is running.
/// Off until switched on in Settings.
@MainActor
final class MessagesWidget: ObservableObject {
    static let shared = MessagesWidget()
    /// The published name. Alerts are muted, and remembered as seen, under it.
    nonisolated static let name = "messages"
    static let bundleId = "com.apple.MobileSMS"
    /// How long messages sit unread before the first nudge, and between nudges after it.
    static let nagEvery: TimeInterval = 10 * 60

    @Published private(set) var isEnabled = UserDefaults.standard.bool(forKey: "widget.messages")
    /// Called with the widget's items (one, or none) whenever they change.
    var onChange: ([PublishedItem]) -> Void = { _ in }

    private static let log = Logger(subsystem: "com.jeremyfields.Notchbar", category: "messages")
    private var timer: Timer?
    private var count = -1
    /// When the current run of unread messages began, or last grew.
    private var unreadSince: Date?
    private var nags = 0

    private init() {}

    /// Begins publishing if the widget is on. Safe to call again.
    func start() {
        timer?.invalidate()
        timer = nil
        count = -1
        guard isEnabled else { onChange([]); return }
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.check() }
        }
        check()
    }

    func setEnabled(_ on: Bool) {
        isEnabled = on
        UserDefaults.standard.set(on, forKey: "widget.messages")
        start()
    }

    private func check() {
        let now = Date()
        let unread = Self.unreadCount() ?? 0
        if unread != count {
            Self.log.info("unread: \(unread)")
            // More than before restarts the wait: the system has just announced the new one itself.
            if unread > max(count, 0) { unreadSince = now; nags = 0 }
            if unread == 0 { unreadSince = nil; nags = 0 }
            count = unread
            publish(alert: nil)
        } else if unread > 0, let since = unreadSince,
                  now.timeIntervalSince(since) >= Self.nagEvery * Double(nags + 1) {
            nags += 1
            publish(alert: Self.nag(unread, id: "\(Int(since.timeIntervalSince1970))-\(nags)"))
        }
    }

    private func publish(alert: PublishedAlert?) {
        onChange(count > 0 ? [Self.item(unread: count, alert: alert)] : [])
    }

    /// The badge on Messages' Dock icon as a number: nil when Messages isn't in the Dock or has no
    /// badge. A badge that isn't a number counts as one.
    static func unreadCount() -> Int? {
        guard let text = dockBadge(of: bundleId).text, !text.isEmpty else { return nil }
        return Int(text.filter(\.isNumber)) ?? 1
    }

    /// The Dock icon standing for an app, and the text of the badge on it, if any.
    static func dockBadge(of bundleId: String) -> (found: Bool, text: String?) {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return (false, nil) }
        let app = AXUIElementCreateApplication(dock.processIdentifier)
        func children(_ element: AXUIElement) -> [AXUIElement] {
            var value: CFTypeRef?
            AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value)
            return value as? [AXUIElement] ?? []
        }
        for list in children(app) {
            for item in children(list) {
                var url: CFTypeRef?
                AXUIElementCopyAttributeValue(item, kAXURLAttribute as CFString, &url)
                // Matched by the app the icon stands for, so it works in any language.
                guard let url = url as? URL, Bundle(url: url)?.bundleIdentifier == bundleId else { continue }
                var badge: CFTypeRef?
                AXUIElementCopyAttributeValue(item, "AXStatusLabel" as CFString, &badge)
                return (true, badge as? String)
            }
        }
        return (false, nil)
    }

    // MARK: - The readout

    private static var appURL: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) }

    static func nag(_ unread: Int, id: String) -> PublishedAlert {
        PublishedAlert(id: id, text: unread == 1 ? "1 unread message" : "\(unread) unread messages", detail: "Still waiting in Messages",
                       buttons: [PublishedButton(title: "Later", url: nil), PublishedButton(title: "Open", url: appURL)], sticky: false)
    }

    static func item(unread: Int, alert: PublishedAlert? = nil) -> PublishedItem {
        PublishedItem(name: name, bundleId: nil, title: "Messages", text: "\(unread) unread",
                      detail: unread == 1 ? "One message is waiting" : "\(unread) messages are waiting", action: appURL,
                      progress: nil, tint: "green", buttons: [], glyph: .symbol("message.fill"),
                      // Beside the notch for as long as anything is unread: the bubble and the count.
                      live: true, liveText: "\(unread)", liveClock: nil, clock: nil, alert: alert, expires: nil)
    }
}
