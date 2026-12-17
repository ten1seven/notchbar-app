import AppKit
import EventKit

/// One calendar event, reduced to what the widget shows. Separate from EKEvent so the readout can
/// be worked out, and drawn in a snapshot, without a calendar.
struct CalendarEvent: Identifiable, Equatable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    var location: String?
    /// A video-call link found on the event.
    var join: URL?
    /// The colour of the calendar it is on.
    var color: CGColor?
}

/// The built-in Calendar widget: the next event as a published item, made inside Notchbar instead
/// of read from a file. Off until switched on in Settings, which is also when it asks for access.
@MainActor
final class CalendarWidget: ObservableObject {
    static let shared = CalendarWidget()
    /// The published name. Alerts are muted, and remembered as seen, under it.
    static let name = "calendar"

    @Published private(set) var isEnabled = UserDefaults.standard.bool(forKey: "widget.calendar")
    @Published private(set) var access = EKEventStore.authorizationStatus(for: .event)
    /// Called with the widget's items (one, or none) whenever they change.
    var onChange: ([PublishedItem]) -> Void = { _ in }

    private var store = EKEventStore()
    private var timer: Timer?
    private var observer: NSObjectProtocol?

    private init() {}

    var hasAccess: Bool { access == .fullAccess }

    /// Begins publishing if the widget is on and allowed. Safe to call again.
    func start() {
        access = EKEventStore.authorizationStatus(for: .event)
        stop()
        guard isEnabled, hasAccess else { onChange([]); return }
        // A store made before access was granted goes on returning nothing, so start from a new one.
        store = EKEventStore()
        observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.publish() }
        }
        // Often enough for "in 12m" to stay right and for the two-minute moment to land on time.
        timer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.publish() }
        }
        publish()
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }

    /// Switching on asks macOS for calendar access the first time.
    func setEnabled(_ on: Bool) {
        isEnabled = on
        UserDefaults.standard.set(on, forKey: "widget.calendar")
        guard on, EKEventStore.authorizationStatus(for: .event) == .notDetermined else { start(); return }
        store.requestFullAccessToEvents { [weak self] _, _ in
            Task { @MainActor in self?.start() }
        }
    }

    private func publish() {
        let now = Date()
        let calendar = Calendar.current
        let dayEnd = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(86_400)
        let predicate = store.predicateForEvents(withStart: now.addingTimeInterval(-86_400), end: dayEnd, calendars: nil)
        let events = store.events(matching: predicate).filter { event in
            guard !event.isAllDay, event.status != .canceled else { return false }
            let mine = event.attendees?.first(where: \.isCurrentUser)
            return mine?.participantStatus != .declined
        }.map { event in
            // A repeating event keeps one identifier, so the start time tells its occurrences apart.
            CalendarEvent(id: "\(event.eventIdentifier ?? event.title ?? "")-\(Int(event.startDate.timeIntervalSince1970))",
                          title: event.title ?? "Event",
                          start: event.startDate, end: event.endDate,
                          location: event.location.flatMap { $0.isEmpty ? nil : $0 },
                          join: Self.joinLink(url: event.url, texts: [event.location, event.notes]),
                          color: event.calendar?.cgColor)
        }
        onChange([Self.item(for: events, now: now)])
    }

    // MARK: - The readout

    private static let hosts = ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com",
                                "webex.com", "whereby.com", "facetime.apple.com", "meet.jit.si", "gotomeeting.com"]

    /// The first https link to a known video-call service, from the event's URL, location or notes.
    static func joinLink(url: URL?, texts: [String?]) -> URL? {
        func isCall(_ url: URL) -> Bool {
            guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { return false }
            return hosts.contains { host == $0 || host.hasSuffix("." + $0) }
        }
        if let url, isCall(url) { return url }
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        for text in texts.compactMap({ $0 }) {
            let found = detector?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? []
            if let hit = found.compactMap(\.url).first(where: isCall) { return hit }
        }
        return nil
    }

    /// How long before an event it sits beside the notch, and how long before it raises a moment.
    static let liveLead: TimeInterval = 15 * 60
    static let alertLead: TimeInterval = 2 * 60

    /// The item for today's remaining events: the one about to start, else the one under way, else
    /// the next one.
    static func item(for events: [CalendarEvent], now: Date) -> PublishedItem {
        let today = events.filter { $0.end > now }.sorted { $0.start < $1.start }
        let current = today.first { $0.start <= now }
        let next = today.first { $0.start > now }
        let soon = next.flatMap { $0.start.timeIntervalSince(now) <= liveLead ? $0 : nil }

        func make(text: String, detail: String?, progress: Double? = nil, join: URL? = nil,
                  live: String? = nil, alert: PublishedAlert? = nil) -> PublishedItem {
            PublishedItem(name: name, bundleId: nil, title: "Calendar", text: text, detail: detail,
                          action: URL(string: "ical://"), progress: progress, tint: "red",
                          buttons: join.map { [PublishedButton(title: "Join", url: $0)] } ?? [],
                          // Beside the notch, words that change once a minute, not a ticking clock.
                          glyph: .date, live: live != nil, liveText: live, liveClock: nil,
                          clock: nil, alert: alert, expires: nil, agenda: today)
        }
        let times = Date.IntervalFormatStyle(date: .omitted, time: .shortened)
        func later(after event: CalendarEvent) -> String? {
            let count = today.filter { $0.start > event.start }.count
            return count == 0 ? nil : "\(count) more today"
        }
        func line(_ parts: [String?]) -> String { parts.compactMap { $0 }.joined(separator: " · ") }

        if let event = soon ?? (current == nil ? next : nil) {
            let wait = event.start.timeIntervalSince(now)
            var alert: PublishedAlert?
            if wait <= alertLead {
                alert = PublishedAlert(id: event.id,
                                       text: "\(event.title) is about to start",
                                       detail: line([times.format(event.start..<event.end), event.location]),
                                       buttons: event.join.map { [PublishedButton(title: "Not Now", url: nil),
                                                                  PublishedButton(title: "Join", url: $0)] }
                                           ?? [PublishedButton(title: "OK", url: nil)],
                                       sticky: false)
            }
            return make(text: "\(short(event.title)) \(until(wait, start: event.start))",
                        detail: line([times.format(event.start..<event.end), event.location, later(after: event)]),
                        join: wait <= liveLead ? event.join : nil,
                        live: wait <= liveLead ? (wait < 60 ? "now" : until(wait, start: event.start)) : nil, alert: alert)
        }
        if let event = current {
            let length = max(event.end.timeIntervalSince(event.start), 1)
            let nextUp = next.map { "next \(short($0.title)) at \($0.start.formatted(date: .omitted, time: .shortened))" }
            return make(text: "\(short(event.title)) now",
                        detail: line(["until \(event.end.formatted(date: .omitted, time: .shortened))", event.location, nextUp]),
                        progress: min(max(now.timeIntervalSince(event.start) / length, 0), 1), join: event.join)
        }
        return make(text: "Free", detail: "Nothing else on your calendar today")
    }

    /// Event titles run long; the chip has room for a few words.
    private static func short(_ title: String) -> String {
        title.count <= 18 ? title : title.prefix(17).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// "in 12m", "in 1h 5m", or the time of day once it is hours off.
    static func until(_ wait: TimeInterval, start: Date) -> String {
        let minutes = max(Int((wait / 60).rounded(.up)), 1)
        if minutes < 60 { return "in \(minutes)m" }
        if minutes < 180 { return minutes % 60 == 0 ? "in \(minutes / 60)h" : "in \(minutes / 60)h \(minutes % 60)m" }
        return "at \(start.formatted(date: .omitted, time: .shortened))"
    }
}
