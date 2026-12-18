import Foundation
import Observation

/// What the desktop pet is up to. One at a time; the most urgent wins.
enum PetMood: String, CaseIterable {
    /// Nothing going on: looks around and goes for short walks.
    case idle
    /// At least one thing is being worked on.
    case working
    /// Something is being worked on with help: tiny radios pitch in.
    case helpers
    /// Something has stopped until you answer it.
    case asking
    /// Something just ended well.
    case celebrating
    /// Something just went wrong.
    case failed
    /// Something arrived: a message, a reminder, fresh snow.
    case news
    /// A limit is used up and nothing is running.
    case spent
    /// Music is playing and there's nothing better to do.
    case dancing
    /// Nothing has happened for a while.
    case asleep

    var label: String {
        switch self {
        case .idle: return "Idle"
        case .working: return "Working"
        case .helpers: return "Working with helpers"
        case .asking: return "Something needs you"
        case .celebrating: return "Finished"
        case .failed: return "Something failed"
        case .news: return "News"
        case .spent: return "Limit reached"
        case .dancing: return "Dancing"
        case .asleep: return "Asleep"
        }
    }
}

/// What the pet does while it works. The raw values are the `kind`s a publisher can give.
enum PetTool: String, CaseIterable { case write, read, run, build, deploy, timer }

/// What sort of news the pet has. The raw values are the `kind`s a publisher can give.
enum PetNews: String, CaseIterable { case plain, message, alarm, power, snow }

/// What can go on in the background. The raw values are the `kind`s a publisher can give.
enum PetAmbience: String {
    /// Your time is being tracked: a stopwatch runs beside Ohm.
    case track
    /// The Mac is being kept awake: Ohm has a coffee, and stays up too.
    case coffee
}

/// Outcomes with a prop or size of their own. The raw values are the `kind`s a publisher can give.
enum PetOutcome: String {
    /// A day's or week's target: a big celebration, however long it took.
    case goal
}

/// One thing Ohm can be shown doing, for the Preview menu and the pictures of it.
struct PetScene: Equatable {
    var label: String
    var mood: PetMood
    var tool: PetTool?
    var news: PetNews?
    var coffee = false
    var tracking = false

    static let all: [PetScene] = [
        .init(label: "Idle", mood: .idle),
        .init(label: "Writing", mood: .working, tool: .write),
        .init(label: "Reading", mood: .working, tool: .read),
        .init(label: "Running", mood: .working, tool: .run),
        .init(label: "Building", mood: .working, tool: .build),
        .init(label: "Deploying", mood: .working, tool: .deploy),
        .init(label: "Timing", mood: .working, tool: .timer),
        .init(label: "Working with Helpers", mood: .helpers),
        .init(label: "Something Needs You", mood: .asking),
        .init(label: "Finished", mood: .celebrating),
        .init(label: "Something Failed", mood: .failed),
        .init(label: "News", mood: .news, news: .plain),
        .init(label: "New Message", mood: .news, news: .message),
        .init(label: "Time's Up", mood: .news, news: .alarm),
        .init(label: "Power", mood: .news, news: .power),
        .init(label: "Fresh Snow", mood: .news, news: .snow),
        .init(label: "Limit Reached", mood: .spent),
        .init(label: "Dancing", mood: .dancing),
        .init(label: "Having a Coffee", mood: .idle, coffee: true),
        .init(label: "Tracking Time", mood: .idle, tracking: true),
        .init(label: "Asleep", mood: .asleep),
    ]
}

/// One published activity and the app it came from.
struct PetActivity: Equatable {
    /// The published item's name.
    var source: String
    var id: String
    var state: PublishedActivity.State
    var kind: String?
    var title: String?
    var helpers = 0
    var url: URL?

    /// Two apps may use the same id.
    var key: String { "\(source)/\(id)" }
}

/// Turns what apps publish into moods. No drawing and no clocks of its own: callers pass the time in.
@MainActor
@Observable
final class PetBrain {
    static let sleepAfter: TimeInterval = 10 * 60
    /// Work seen to take less than this ends without a fuss.
    static let worthCelebrating: TimeInterval = 20
    static let longRun: TimeInterval = 5 * 60
    /// Calm moods stay at least this long, so quick changes don't flicker.
    static let minimumHold: TimeInterval = 1.5

    private(set) var mood = PetMood.idle
    private(set) var moodSince: Date
    private(set) var busyCount = 0
    private(set) var helperCount = 0
    private(set) var tool = PetTool.write
    private(set) var news = PetNews.plain
    private(set) var music = false
    private(set) var coffee = false
    private(set) var tracking = false
    private(set) var bigCelebration = false
    /// What a click should open: the thing waiting, or the one that just ended or arrived.
    private(set) var focusURL: URL?
    /// The thing being acted out just now, if it is one thing: what failed, finished, arrived or is waiting.
    @ObservationIgnored private(set) var focus: PetActivity?
    /// Set from the pet's menu to try a mood; nil follows the apps.
    var preview: PetScene?

    /// Something acted out for a few seconds.
    private struct Act { var activity: PetActivity; var until: Date }

    @ObservationIgnored private var activities: [PetActivity] = []
    @ObservationIgnored private var awake = false
    @ObservationIgnored private var busySince: [String: Date] = [:]
    /// Outcomes and news already acted out, with when they were last published.
    @ObservationIgnored private var shown: [String: Date] = [:]
    @ObservationIgnored private var started = false
    @ObservationIgnored private var failure: Act?
    @ObservationIgnored private var success: Act?
    @ObservationIgnored private var arrival: Act?
    @ObservationIgnored private var lastActive: Date

    init(now: Date = Date()) {
        moodSince = now
        lastActive = now
    }

    var shownMood: PetMood { preview?.mood ?? mood }
    var shownTool: PetTool { preview?.tool ?? tool }
    var shownNews: PetNews { preview?.news ?? news }
    var shownCoffee: Bool { preview?.coffee ?? coffee }
    var shownTracking: Bool { preview?.tracking ?? tracking }
    var shownHelpers: Int { preview?.mood == .helpers ? max(3, helperCount) : helperCount }

    /// What is under way or waiting, for the menu.
    var current: [PetActivity] { activities.filter { [.working, .waiting, .ambient].contains($0.state) } }

    /// Forgets what was going on, so what is published when the pet comes back is old news.
    func reset(now: Date = Date()) {
        started = false
        activities = []
        busySince = [:]
        failure = nil
        success = nil
        arrival = nil
        lastActive = now
    }

    /// `awake` is for apps that are busy but don't say with what: enough to keep the pet up, not to set it working.
    func update(_ new: [PetActivity], music: Bool = false, awake: Bool = false, now: Date = Date()) {
        for activity in new {
            let key = activity.key
            switch activity.state {
            case .working, .waiting, .blocked:
                // The same id can end again later.
                shown[key] = nil
                if activity.state != .blocked, busySince[key] == nil { busySince[key] = now }
            case .ambient:
                break
            case .succeeded, .failed, .news:
                let length = busySince.removeValue(forKey: key).map { now.timeIntervalSince($0) }
                let isNew = shown.updateValue(now, forKey: key) == nil
                // Whatever is already there at the start is old.
                guard isNew, started else { break }
                show(activity, after: length, now: now)
            }
        }
        started = true
        // Something that vanished mid-way didn't finish: forget it quietly.
        let keys = Set(new.map(\.key))
        busySince = busySince.filter { keys.contains($0.key) }
        // Long enough to outlive an app restarting or missing a few updates.
        shown = shown.filter { now.timeIntervalSince($0.value) < 86_400 }
        activities = new
        self.awake = awake
        if self.music != music { self.music = music }
        tick(now: now)
    }

    private func show(_ activity: PetActivity, after length: TimeInterval?, now: Date) {
        switch activity.state {
        case .failed:
            failure = Act(activity: activity, until: now.addingTimeInterval(8))
        case .succeeded:
            if let length, length < Self.worthCelebrating, activity.kind != PetOutcome.goal.rawValue { return }
            let big = activity.kind == PetOutcome.goal.rawValue || (length ?? 0) >= Self.longRun
            if bigCelebration != big { bigCelebration = big }
            success = Act(activity: activity, until: now.addingTimeInterval(big ? 8 : 4))
        default:
            arrival = Act(activity: activity, until: now.addingTimeInterval(7))
            let kind = activity.kind.flatMap(PetNews.init(rawValue:)) ?? .plain
            if news != kind { news = kind }
        }
    }

    func tick(now: Date = Date()) {
        if let failure, failure.until <= now { self.failure = nil }
        if let success, success.until <= now { self.success = nil }
        if let arrival, arrival.until <= now { self.arrival = nil }

        let busy = activities.filter { $0.state == .working }
        let waiting = activities.first { $0.state == .waiting }
        let ambient = activities.filter { $0.state == .ambient }
        let isTracking = ambient.contains { $0.kind == PetAmbience.track.rawValue }
        let hasCoffee = ambient.contains { $0.kind == PetAmbience.coffee.rawValue }
        if coffee != hasCoffee { coffee = hasCoffee }
        if tracking != isTracking { tracking = isTracking }
        let helpers = busy.reduce(0) { $0 + $1.helpers }
        if busyCount != busy.count { busyCount = busy.count }
        if helperCount != helpers { helperCount = helpers }
        // The newest work sets the prop; a timer only when there's nothing else.
        let latest = busy.max { rank($0) < rank($1) }
        if let latest {
            let next = tool(for: latest)
            if next != tool { tool = next }
        }

        if awake || !ambient.isEmpty { lastActive = now }
        // A failure is brief and goes first: whatever is waiting will still be waiting after it.
        let next: PetMood
        var focus: PetActivity?
        if let failure { next = .failed; focus = failure.activity }
        else if let waiting { next = .asking; focus = waiting }
        else if let success { next = .celebrating; focus = success.activity }
        else if let arrival { next = .news; focus = arrival.activity }
        else if helpers > 0 { next = .helpers }
        else if !busy.isEmpty { next = .working }
        else if activities.contains(where: { $0.state == .blocked }) { next = .spent }
        else if music { next = .dancing }
        else if now.timeIntervalSince(lastActive) >= Self.sleepAfter { next = .asleep }
        else { next = .idle }

        if ![.idle, .asleep, .spent].contains(next) { lastActive = now }
        if focusURL != focus?.url { focusURL = focus?.url }
        self.focus = focus
        guard next != mood else { return }
        let urgent = [.asking, .celebrating, .failed, .news].contains(next)
        guard urgent || now.timeIntervalSince(moodSince) >= Self.minimumHold else { return }
        mood = next
        moodSince = now
    }

    private func tool(for activity: PetActivity) -> PetTool { activity.kind.flatMap(PetTool.init(rawValue:)) ?? .run }

    private func rank(_ activity: PetActivity) -> Double {
        let since = busySince[activity.key]?.timeIntervalSinceReferenceDate ?? 0
        return tool(for: activity) == .timer ? since - 1e12 : since
    }
}
