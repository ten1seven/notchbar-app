import AppKit
import EventKit
import os

/// One reminder, reduced to what the widget shows. Separate from EKReminder so the readout can be
/// worked out, and drawn in a snapshot, without Reminders.
struct ReminderEntry: Identifiable, Equatable {
    let id: String
    let title: String
    var due: Date?
    /// Whether it is due at a time of day, not just on a day.
    var timed = false
    var list: String?
    /// The colour of the list it is on.
    var color: CGColor?
}

/// The built-in Reminders widget: what is due today or overdue, as a published item made inside
/// Notchbar. Off until switched on in Settings, which is also when it asks for access.
@MainActor
final class RemindersWidget: ObservableObject {
    static let shared = RemindersWidget()
    /// The published name. Alerts are muted, and remembered as seen, under it.
    nonisolated static let name = "reminders"
    /// Ticking a reminder off is a URL in this scheme, handled inside Notchbar. Never opened, and
    /// refused in published files.
    nonisolated static let scheme = "notchbar-reminders"

    @Published private(set) var isEnabled = UserDefaults.standard.bool(forKey: "widget.reminders")
    @Published private(set) var access = EKEventStore.authorizationStatus(for: .reminder)
    /// Called with the widget's items (one, or none) whenever they change.
    var onChange: ([PublishedItem]) -> Void = { _ in }

    private var store = EKEventStore()
    private var timer: Timer?
    private var observer: NSObjectProtocol?
    private var entries: [ReminderEntry] = []

    private init() {}

    var hasAccess: Bool { access == .fullAccess }

    /// Begins publishing if the widget is on and allowed. Safe to call again.
    func start() {
        access = EKEventStore.authorizationStatus(for: .reminder)
        stop()
        guard isEnabled, hasAccess else { onChange([]); return }
        // A store made before access was granted goes on returning nothing, so start from a new one.
        store = EKEventStore()
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.fetch() }
        }
        // Often enough for a reminder's moment to land close to its time.
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.fetch() }
        }
        fetch()
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }

    /// Switching on asks macOS for access to Reminders the first time.
    func setEnabled(_ on: Bool) {
        isEnabled = on
        UserDefaults.standard.set(on, forKey: "widget.reminders")
        guard on, EKEventStore.authorizationStatus(for: .reminder) == .notDetermined else { start(); return }
        store.requestFullAccessToReminders { [weak self] _, _ in
            Task { @MainActor in self?.start() }
        }
    }

    private func fetch() {
        let calendar = Calendar.current
        let dayEnd = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date())) ?? Date().addingTimeInterval(86_400)
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: dayEnd, calendars: nil)
        store.fetchReminders(matching: predicate) { [weak self] found in
            let entries = (found ?? []).map { reminder in
                ReminderEntry(id: reminder.calendarItemIdentifier, title: reminder.title ?? "Reminder",
                              due: reminder.dueDateComponents.flatMap { calendar.date(from: $0) },
                              timed: reminder.dueDateComponents?.hour != nil,
                              list: reminder.calendar?.title, color: reminder.calendar?.cgColor)
            }
            Logger(subsystem: "com.jeremyfields.Notchbar", category: "reminders")
                .notice("\(found == nil ? "fetch failed" : "fetched", privacy: .public): \(entries.count) due today or overdue")
            Task { @MainActor in
                self?.entries = entries
                self?.publish()
            }
        }
    }

    private func publish() {
        onChange([Self.item(for: entries, now: Date())])
    }

    // MARK: - Ticking one off

    /// Completes the reminder a URL in the widget's scheme names. True if the URL was one of ours.
    func perform(_ url: URL) -> Bool {
        guard url.scheme == Self.scheme else { return false }
        let id = url.lastPathComponent
        if url.host == "complete", let reminder = store.calendarItem(withIdentifier: id) as? EKReminder {
            reminder.isCompleted = true
            try? store.save(reminder, commit: true)
            // Gone from the card at once; the store's own change notice follows.
            entries.removeAll { $0.id == id }
            publish()
        }
        return true
    }

    static func completeURL(_ entry: ReminderEntry) -> URL? {
        var parts = URLComponents()
        parts.scheme = scheme
        parts.host = "complete"
        parts.path = "/" + entry.id
        return parts.url
    }

    // MARK: - The readout

    /// How long after its time a reminder still raises a moment. Past that it is simply overdue.
    static let alertWindow: TimeInterval = 10 * 60

    /// Overdue first, then by time; those due some time today, with no time, last.
    static func ordered(_ entries: [ReminderEntry]) -> [ReminderEntry] {
        entries.sorted { a, b in
            switch (a.due, b.due) {
            case let (x?, y?): a.timed != b.timed && Calendar.current.isDate(x, inSameDayAs: y) ? a.timed : x < y
            case (_?, nil): true
            default: false
            }
        }
    }

    static func isOverdue(_ entry: ReminderEntry, now: Date) -> Bool {
        guard let due = entry.due else { return false }
        return entry.timed ? due < now : due < Calendar.current.startOfDay(for: now)
    }

    /// The item for what is due: a count, and the first one's title.
    static func item(for entries: [ReminderEntry], now: Date) -> PublishedItem {
        let due = ordered(entries)
        let overdue = due.filter { isOverdue($0, now: now) }.count
        // The one whose time has just come, if any, is announced once.
        let ringing = due.last { entry in
            guard entry.timed, let time = entry.due else { return false }
            return time <= now && now.timeIntervalSince(time) < alertWindow
        }
        let alert = ringing.map { entry in
            PublishedAlert(id: "\(entry.id)-\(Int(entry.due?.timeIntervalSince1970 ?? 0))", text: entry.title,
                           detail: [entry.due.map { "due \($0.formatted(date: .omitted, time: .shortened))" }, entry.list]
                               .compactMap { $0 }.joined(separator: " · "),
                           buttons: [PublishedButton(title: "Later", url: nil),
                                     PublishedButton(title: "Done", url: completeURL(entry))],
                           sticky: false)
        }
        let text = due.isEmpty ? "All done" : "\(due.count) to do"
        let detail = due.isEmpty ? "Nothing due today"
            : [due.first?.title, overdue > 0 ? "\(overdue) overdue" : nil].compactMap { $0 }.joined(separator: " · ")
        return PublishedItem(name: name, bundleId: nil, title: "Reminders", text: text, detail: detail,
                             action: URL(string: "x-apple-reminderkit://"), progress: nil, tint: "#0A84FF",
                             buttons: [], glyph: .symbol(due.isEmpty ? "checkmark.circle" : "checklist"),
                             live: false, liveText: nil, liveClock: nil, clock: nil, alert: alert, expires: nil,
                             reminders: due)
    }
}
