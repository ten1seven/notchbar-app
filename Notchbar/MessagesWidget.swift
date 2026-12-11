import AppKit
import ApplicationServices
import os
import SQLite3

/// The built-in Messages widget: how many messages are unread, and a nudge while they stay unread.
///
/// Two ways to count. By default, the badge on Messages' Dock icon, read through the Accessibility
/// access Notchbar already has; the badge exists only while Messages runs, so Notchbar keeps it
/// open in the background, hidden. Opted into in Settings, a count of unread incoming messages in
/// Messages' own database, which needs Full Disk Access but works with Messages closed. Either way
/// only a number is read: no senders, no text. Off until switched on in Settings.
@MainActor
final class MessagesWidget: ObservableObject {
    static let shared = MessagesWidget()
    /// The published name. Alerts are muted, and remembered as seen, under it.
    nonisolated static let name = "messages"
    static let bundleId = "com.apple.MobileSMS"
    /// How long messages sit unread before the first nudge, and between nudges after it.
    static let nagEvery: TimeInterval = 10 * 60

    @Published private(set) var isEnabled = UserDefaults.standard.bool(forKey: "widget.messages")
    /// Count from the database rather than the Dock badge.
    @Published private(set) var readsDatabase = UserDefaults.standard.bool(forKey: "widget.messages.database")
    /// Whether the database could be read at the last look: nil before the first.
    @Published private(set) var databaseAccess: Bool?
    /// Called with the widget's items (one, or none) whenever they change.
    var onChange: ([PublishedItem]) -> Void = { _ in }

    nonisolated private static let log = Logger(subsystem: "com.jeremyfields.Notchbar", category: "messages")
    private var timer: Timer?
    private var count = -1
    /// When the current run of unread messages began, or last grew.
    private var unreadSince: Date?
    private var nags = 0
    private var lastLaunch: Date?
    private var loggedQuery = false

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

    func setReadsDatabase(_ on: Bool) {
        readsDatabase = on
        databaseAccess = nil
        UserDefaults.standard.set(on, forKey: "widget.messages.database")
        start()
    }

    private func check() {
        let now = Date()
        let unread: Int
        if readsDatabase {
            let started = Date()
            let counted = Self.databaseCount()
            databaseAccess = counted != nil
            unread = counted?.recent ?? 0
            if !loggedQuery, let counted {
                loggedQuery = true
                Self.log.info("database: \(counted.recent) unread in 30 days, \(counted.all) in all, in \(Int(Date().timeIntervalSince(started) * 1000))ms")
            }
        } else {
            keepMessagesOpen()
            unread = Self.unreadCount() ?? 0
        }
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

    /// Opens Messages in the background, hidden, when it isn't running: its Dock badge is the count.
    /// At most once a minute, so quitting it isn't fought over.
    private func keepMessagesOpen() {
        guard NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleId).isEmpty,
              lastLaunch.map({ Date().timeIntervalSince($0) > 60 }) ?? true, let url = Self.appURL else { return }
        lastLaunch = Date()
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.hides = true
        configuration.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
            Self.log.info("opened Messages in the background\(error.map { ": \($0.localizedDescription)" } ?? "", privacy: .public)")
        }
    }

    /// Unread incoming messages in Messages' database: those from the last 30 days, which is what the
    /// widget shows, and all of them. Nil when the database can't be read, which without Full Disk
    /// Access it can't. Only counts are asked for.
    nonisolated static func databaseCount() -> (recent: Int, all: Int)? {
        let path = NSHomeDirectory() + "/Library/Messages/chat.db"
        // Opening it as a file is the plain test of Full Disk Access.
        guard let probe = FileHandle(forReadingAtPath: path) else { return nil }
        try? probe.close()
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2("file:\(path)?mode=ro", &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else { return nil }
        sqlite3_busy_timeout(db, 500)
        func rows(_ sql: String) -> [String] {
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
                log.error("query failed: \(String(cString: sqlite3_errmsg(db)), privacy: .public)")
                return []
            }
            var result: [String] = []
            while sqlite3_step(statement) == SQLITE_ROW {
                result.append(sqlite3_column_text(statement, 0).map { String(cString: $0) } ?? "")
            }
            return result
        }
        // The schema is Apple's and undocumented, so each filter is used only if its column exists.
        let columns = Set(rows("SELECT name FROM pragma_table_info('message')"))
        guard columns.contains("is_read"), columns.contains("is_from_me") else { return nil }
        var conditions = ["m.is_read = 0", "m.is_from_me = 0"]
        for (column, condition) in [("item_type", "m.item_type = 0"), ("is_finished", "m.is_finished = 1"),
                                    // Reactions are messages of their own; the badge doesn't count them.
                                    ("associated_message_type", "m.associated_message_type = 0"),
                                    ("is_system_message", "m.is_system_message = 0"), ("is_service_message", "m.is_service_message = 0"),
                                    ("is_spam", "m.is_spam = 0"), ("is_empty", "m.is_empty = 0")] where columns.contains(column) {
            conditions.append(condition)
        }
        conditions.append("EXISTS (SELECT 1 FROM chat_message_join j WHERE j.message_id = m.ROWID)")
        let base = "SELECT COUNT(*) FROM message m WHERE " + conditions.joined(separator: " AND ")
        // Dates count from 2001, in nanoseconds (or seconds, in old databases).
        let cutoff = Date().addingTimeInterval(-30 * 86_400).timeIntervalSinceReferenceDate
        let recentSQL = columns.contains("date")
            ? base + " AND (m.date > \(Int64(cutoff * 1e9)) OR (m.date < 100000000000 AND m.date > \(Int64(cutoff))))" : base
        guard let all = rows(base).first.flatMap({ Int($0) }) else { return (0, 0) }
        return (rows(recentSQL).first.flatMap { Int($0) } ?? all, all)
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
