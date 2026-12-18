import AppKit
import Observation

/// Whether Ohm is out, and which publishers it pays attention to.
@MainActor
@Observable
final class PetSettings {
    static let shared = PetSettings()
    /// `--ohm` runs Ohm without the notch.
    static let runsAlone = CommandLine.arguments.contains("--ohm")
    private static let onKey = "showPet", ignoredKey = "petIgnored", characterKey = "petCharacter"

    var isOn: Bool {
        didSet {
            UserDefaults.standard.set(isOn, forKey: Self.onKey)
            PetController.shared.setVisible(isOn)
        }
    }
    /// Published names Ohm takes no notice of.
    private(set) var ignored: [String]
    /// Who's out: Ohm, or one of the others.
    var character: PetCharacter {
        didSet { UserDefaults.standard.set(character.rawValue, forKey: Self.characterKey) }
    }

    private init() {
        Self.adoptFromClaudeUsage()
        isOn = UserDefaults.standard.bool(forKey: Self.onKey)
        ignored = UserDefaults.standard.stringArray(forKey: Self.ignoredKey) ?? []
        character = UserDefaults.standard.string(forKey: Self.characterKey).flatMap(PetCharacter.init(rawValue:)) ?? .ohm
    }

    func toggle(_ name: String) {
        if let index = ignored.firstIndex(of: name) { ignored.remove(at: index) } else { ignored.append(name) }
        UserDefaults.standard.set(ignored, forKey: Self.ignoredKey)
        PetController.shared.sync()
    }

    /// Ohm used to live in Claude Usage. The first time, it keeps the spot and zone it had there, and
    /// stays out if it was out.
    private static func adoptFromClaudeUsage() {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: onKey) == nil, let old = UserDefaults(suiteName: "com.jeremyfields.ClaudeUsage"),
              old.object(forKey: onKey) != nil else { return }
        for key in [onKey, "petHome", "petZone"] where defaults.object(forKey: key) == nil {
            if let value = old.object(forKey: key) { defaults.set(value, forKey: key) }
        }
    }
}

/// Reads published items as things for Ohm to act out. An item's `activity` says it outright; for one
/// without, its alerts count as news and its spot beside the notch as a sign of life.
@MainActor
struct PetFeed {
    private(set) var activities: [PetActivity] = []
    private(set) var music = false
    /// Something is going on that nobody has described.
    private(set) var awake = false

    private static let widgets: [String: PetNews] = [
        CalendarWidget.name: .alarm, RemindersWidget.name: .alarm, MessagesWidget.name: .message, BatteryWidget.name: .power,
    ]

    init(items: [PublishedItem], ignoring ignored: [String] = [], muted: [String] = [], now: Date = Date()) {
        for item in items where !ignored.contains(item.name) && Self.isCurrent(item, now: now) {
            activities += item.activity.map {
                PetActivity(source: item.name, id: $0.id, state: $0.state, kind: $0.kind, title: $0.title, helpers: $0.helpers, url: $0.url)
            }
            // An alert about something in `activity` has its id, and needn't be acted out twice.
            if let alert = item.alert, !muted.contains(item.name), !item.activity.contains(where: { $0.id == alert.id }) {
                let kind = Self.widgets[item.name] ?? (alert.sticky ? .alarm : .plain)
                // The item's own action, not a button's: a click on Ohm mustn't answer the alert.
                activities.append(PetActivity(source: item.name, id: "alert \(alert.id)", state: .news, kind: kind.rawValue,
                                              title: alert.text, url: item.action))
            }
            if let media = item.media { music = music || media.playing }
            guard item.live, item.activity.isEmpty, item.media == nil, Self.widgets[item.name] == nil else { continue }
            if Self.isCountdown(item.liveClock ?? item.clock) {
                activities.append(PetActivity(source: item.name, id: "countdown", state: .working, kind: PetTool.timer.rawValue, url: item.action))
            } else {
                awake = true
            }
        }
    }

    private static func isCountdown(_ clock: Clock?) -> Bool {
        if case .countdown = clock { return true }
        return false
    }

    private static func isCurrent(_ item: PublishedItem, now: Date) -> Bool {
        if let expires = item.expires, expires <= now { return false }
        guard let id = item.bundleId else { return true }
        return !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty
    }

    static func name(of source: String, in items: [PublishedItem]) -> String {
        guard let item = items.first(where: { $0.name == source }) else { return source }
        return item.title ?? item.bundleId.flatMap(AppInfo.lookup)?.name ?? source
    }
}
