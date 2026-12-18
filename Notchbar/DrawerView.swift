import os
import SwiftUI

/// One entry in the panel: a hidden menu bar item, a published item, or both merged.
struct DrawerRow: Identifiable {
    let id: String
    let name: String
    let icon: NSImage?
    var text: String
    let detail: String?
    /// The menu bar item to open on click. Nil for data published by something with no item.
    let item: BarItem?
    /// A URL the publisher asked to be opened on click; preferred over clicking the item.
    let action: URL?
    var progress: Double?
    var tint: Color?
    var buttons: [PublishedButton] = []
    /// The publisher's own mark, drawn in place of `icon`.
    var glyph: Glyph?
    /// The publisher asked for this to sit beside the notch while the panel is closed.
    var showsAtRest = false
    var clock: Clock?

    /// The published file this row's data came from, if any.
    var source: String?
    /// What the spot beside the notch reads, when the publisher gave it something of its own.
    var restingText: String?
    var restingClock: Clock?
    /// Today's remaining events, when this is the Calendar widget.
    var agenda: [CalendarEvent]?
    /// The track, when this is the Now Playing widget.
    var media: MediaInfo?
    var reminders: [ReminderEntry]?

    private static func time(_ clock: Clock, at now: Date) -> String {
        let seconds: Int = switch clock {
        case .countdown(let end, _): Int(max(end.timeIntervalSince(now), 0).rounded(.up))
        case .elapsed(let start): Int(max(now.timeIntervalSince(start), 0))
        }
        return seconds >= 3600 ? String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
                               : String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    /// The readout at a moment: the clock's, if there is one, else the published text.
    func readout(at now: Date) -> String { clock.map { Self.time($0, at: now) } ?? text }

    /// Whether the spot beside the notch needs redrawing every second.
    var restingTicks: Bool { restingClock != nil || (restingText == nil && clock != nil) }

    /// What the spot beside the notch reads: the publisher's live text and time if it gave either,
    /// else the item's own readout. Empty means the glyph says it all.
    func restingReadout(at now: Date) -> String {
        guard restingText != nil || restingClock != nil else { return readout(at: now) }
        return [restingText, restingClock.map { Self.time($0, at: now) }]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    func progress(at now: Date) -> Double? {
        if case .countdown(let end, let duration?) = clock, duration > 0 {
            return min(max(1 - end.timeIntervalSince(now) / duration, 0), 1)
        }
        return progress
    }

    var isClickable: Bool { item != nil || action != nil }
    /// Something to read, so it gets a chip with text and a card. Icon-only items go in the dock.
    var isLive: Bool { !text.isEmpty }
    /// Grid columns the card takes, out of `DrawerModel.columns`.
    /// A short readout ("82%", "On") fits a narrow card; a sentence or buttons need a wide one.
    /// Fixed while the panel is out, so a readout that grows doesn't push the other cards around.
    var span: Int { heldSpan ?? naturalSpan }
    var heldSpan: Int?
    private var naturalSpan: Int { agenda != nil || media != nil || reminders != nil || !buttons.isEmpty || text.count > 8 ? 2 : 1 }
}

/// How far the notch has opened.
enum PanelMode {
    case collapsed
    /// One row of chips, on hover.
    case glance
    /// The card grid, on click.
    case open
    /// One app's alert, opened by Notchbar itself for a few seconds.
    case moment
}

/// An alert on show: the app it came from, its line and its buttons.
struct Moment {
    /// The published file's name, which is what muting goes by.
    let source: String
    let row: DrawerRow
    let text: String
    /// The quieter second line: the app's name and what it has to add.
    let detail: String
    let buttons: [PublishedButton]
    let sticky: Bool
}

final class DrawerModel: ObservableObject {
    /// Size of the (mostly transparent) window the shape is drawn in.
    static let panelWidth: CGFloat = 900
    /// The panel window's height, and so the most the open panel can grow to. The controller sets
    /// it from the screen, so the cards only scroll when they are taller than the display.
    static var maxHeight: CGFloat = 640
    static let openWidth: CGFloat = 720
    static let columns = 4
    static let gap: CGFloat = 8
    static let cardHeight: CGFloat = 100

    @Published var mode = PanelMode.collapsed {
        didSet { holdIfOpen() }
    }
    @Published var snapshot = LayoutSnapshot() {
        didSet { holdIfOpen() }
    }
    @Published var published: [PublishedItem] = [] {
        didSet {
            let now = Date()
            let live = Set(published.filter(\.live).map(\.name))
            liveSince = liveSince.filter { live.contains($0.key) }
            for name in live where liveSince[name] == nil { liveSince[name] = now }
            holdIfOpen()
        }
    }
    /// What was current at the last look, for `dropStale`.
    private var currentNames: Set<String> = []

    /// Takes new items, if they differ: every assignment redraws the notch.
    func updatePublished(_ items: [PublishedItem]) {
        if items != published { published = items }
    }

    /// Redraws when an item has expired, or its app has quit or opened, since the last look. Nothing
    /// else announces those. Called every few seconds.
    func dropStale() {
        let now = Date()
        let names = Set(published.filter { item in
            (item.expires.map { $0 > now } ?? true)
                && (item.bundleId.map { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty } ?? true)
        }.map(\.name))
        guard names != currentNames else { return }
        currentNames = names
        objectWillChange.send()
    }
    @Published var notchSize = CGSize(width: 185, height: 32)
    /// What `.moment` shows.
    @Published var moment: Moment?
    /// Published file names whose alerts the user has turned off.
    @Published var mutedAlerts: [String] = UserDefaults.standard.stringArray(forKey: "mutedAlerts") ?? [] {
        didSet { UserDefaults.standard.set(mutedAlerts, forKey: "mutedAlerts") }
    }

    func moment(for p: PublishedItem) -> Moment? {
        guard let alert = p.alert else { return nil }
        let app = p.bundleId.flatMap(AppInfo.lookup)
        let row = Self.row(id: "moment-\(p.name)", name: p.title ?? app?.name ?? p.name, icon: app?.icon,
                           text: p.text, item: nil, published: p)
        let extra = alert.detail ?? row.readout(at: Date())
        return Moment(source: p.name, row: row, text: alert.text,
                      detail: extra.isEmpty ? row.name : "\(row.name) · \(extra)",
                      buttons: alert.buttons, sticky: alert.sticky)
    }
    /// Size of the black shape as laid out, notch included. The controller watches the mouse against it.
    var shapeSize = CGSize(width: 185, height: 32)

    var onActivate: (DrawerRow) -> Void = { _ in }
    var onOpenURL: (URL) -> Void = { _ in }

    /// The rows as they were when the notch opened. While it is out, which items there are, their
    /// order and their sizes stay as they were; only what each one says is kept up to date. What
    /// has come or gone since shows the next time it opens.
    private var held: [DrawerRow]?
    /// Each chip's width when the strip first drew it.
    var chipWidths: [String: CGFloat] = [:]

    private func holdIfOpen() {
        guard mode == .glance || mode == .open, held == nil else { return }
        let rows = currentRows
        guard !rows.isEmpty else { return }
        heldLiveSince = liveSince
        held = rows.map { row in
            var row = row
            row.heldSpan = row.span
            return row
        }
    }

    /// Lets the layout follow the menu bar again, once the notch has finished closing.
    func release() {
        held = nil
        heldLiveSince = nil
        chipWidths = [:]
    }

    var rows: [DrawerRow] {
        guard let held else { return currentRows }
        let current = Dictionary(currentRows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return held.map { old in
            guard var row = current[old.id] else { return old }
            row.heldSpan = old.heldSpan
            // Gaining or losing its text would move it between the readouts and the icons.
            if row.isLive != old.isLive { row.text = old.text }
            return row
        }
    }

    /// Hidden items in bar order, with published data replacing the Accessibility readout where an
    /// app provides it, followed by published items that have no hidden menu bar item behind them.
    private var currentRows: [DrawerRow] {
        let now = Date()
        var byBundle: [String: PublishedItem] = [:]
        var standalone: [PublishedItem] = []
        for p in published where p.expires.map({ $0 > now }) ?? true {
            if let b = p.bundleId { byBundle[b] = p } else { standalone.append(p) }
        }
        // The app's bundle id where it can be, so a row keeps its identity when its item comes out
        // of hiding and only its published data is left. Two copies of an app need telling apart.
        var ids = Set<String>()
        var rows = snapshot.hidden.map { item in
            let p = item.bundleId.flatMap { byBundle.removeValue(forKey: $0) }
            return Self.row(id: item.bundleId.flatMap { ids.insert($0).inserted ? $0 : nil } ?? "item-\(item.pid)", name: item.appName, icon: item.icon,
                            text: p?.text ?? item.label, item: item, published: p)
        }
        // A publisher whose item is already visible in the bar has nothing to add here. One whose app
        // isn't running left its file behind (a crash, or no ttl), so its data is no longer current.
        standalone += byBundle.values
            .filter { !snapshot.visibleBundleIds.contains($0.bundleId ?? "") }
            .filter { !NSRunningApplication.runningApplications(withBundleIdentifier: $0.bundleId ?? "").isEmpty }
            .sorted { $0.name < $1.name }
        rows += standalone.map { p in
            let app = p.bundleId.flatMap(AppInfo.lookup)
            return Self.row(id: p.bundleId ?? "published-\(p.name)", name: p.title ?? app?.name ?? p.name,
                            icon: app?.icon, text: p.text, item: nil, published: p)
        }
        return rows
    }

    static func row(id: String, name: String, icon: NSImage?, text: String, item: BarItem?,
                            published p: PublishedItem?) -> DrawerRow {
        DrawerRow(id: id, name: name, icon: icon, text: text, detail: p?.detail, item: item, action: p?.action,
                  progress: p?.progress ?? percent(in: text), tint: p?.tint.flatMap(Color.init(named:)),
                  buttons: p?.buttons ?? [], glyph: p?.glyph, showsAtRest: p?.live ?? false, clock: p?.clock,
                  source: p?.name, restingText: p?.liveText, restingClock: p?.liveClock, agenda: p?.agenda, media: p?.media, reminders: p?.reminders)
    }

    /// Room kept clear between a resting item and whatever the menu bar has next to it.
    static let restingMargin: CGFloat = 10
    /// Extra room an item needs before it takes a spot it doesn't already hold.
    static let restingSlack: CGFloat = 4

    /// When each published file last started asking for the spot beside the notch.
    private var liveSince: [String: Date] = [:]

    /// The items shown beside the notch while the panel is closed, two at most: of those asking,
    /// the ones that started asking most recently, newest first. The newest gets the better side
    /// and the one before it the other, so a build doesn't hide an hour-long timer, and hands its
    /// place back when it ends. Ties, such as everything live at launch, go to bar order.
    var restingRows: [DrawerRow] {
        guard snapshot.trusted else { return [] }
        func since(_ row: DrawerRow) -> Date { row.source.flatMap { liveSince[$0] } ?? .distantPast }
        return rows.enumerated().filter { $0.element.showsAtRest }
            .sorted { since($0.element) != since($1.element) ? since($0.element) > since($1.element) : $0.offset < $1.offset }
            .prefix(2).map(\.element)
    }
    /// `liveSince` as it was when the notch opened, so the strip's order holds while it is out.
    private var heldLiveSince: [String: Date]?

    /// The rows in the order the strip shows them: those asking for the spot beside the notch
    /// first, newest first, so whatever the notch is pointing at is the first chip under the
    /// cursor rather than somewhere off to the right; the rest in bar order.
    var stripRows: [DrawerRow] {
        let since = heldLiveSince ?? liveSince
        func asked(_ row: DrawerRow) -> Date? { row.source.flatMap { since[$0] } }
        return rows.enumerated().sorted { a, b in
            switch (asked(a.element), asked(b.element)) {
            case let (x?, y?) where x != y: x > y
            case (_?, nil): true
            case (nil, _?): false
            default: a.offset < b.offset
            }
        }.map(\.element)
    }

    /// Whether a published file is still asking for the spot beside the notch.
    func isAsking(_ source: String) -> Bool { liveSince[source] != nil }
    /// How far the resting items reach on each side of the notch; zero for none. The controller
    /// treats them as part of the notch when watching for the cursor.
    var restingLeft: CGFloat = 0
    var restingRight: CGFloat = 0

    /// A readout like "82%" or "Session 45%" is a gauge even if the publisher didn't say so.
    private static func percent(in text: String) -> Double? {
        guard let match = text.firstMatch(of: /(\d{1,3})\s?%/), let value = Double(match.1) else { return nil }
        return min(value / 100, 1)
    }

    struct PlacedCard: Identifiable {
        var id: String { row.id }
        let row: DrawerRow
        var span: Int
    }

    /// Cards packed into grid rows in priority order. A card that doesn't fit starts the next row, and
    /// the last card of each row widens to fill it, so the grid has no holes.
    static func cardRows(_ rows: [DrawerRow]) -> [[PlacedCard]] {
        var result: [[PlacedCard]] = []
        var used = columns
        // Built-in widgets lead the grid, so the agenda is never below the fold. The strip keeps
        // bar order.
        for row in rows.filter({ $0.agenda != nil }) + rows.filter({ $0.agenda == nil && $0.reminders != nil })
            + rows.filter({ $0.agenda == nil && $0.reminders == nil }) where row.isLive {
            if used + row.span > columns {
                result.append([])
                used = 0
            }
            result[result.count - 1].append(PlacedCard(row: row, span: row.span))
            used += row.span
        }
        for index in result.indices {
            let free = columns - result[index].reduce(0) { $0 + $1.span }
            result[index][result[index].count - 1].span += free
        }
        return result
    }
}

private extension String {
    func ifEmpty(_ other: String) -> String { isEmpty ? other : self }
}

extension Color {
    /// A system colour name ("orange") or "#RRGGBB".
    init?(named name: String) {
        let named: [String: Color] = [
            "red": .red, "orange": .orange, "yellow": .yellow, "green": .green, "mint": .mint, "teal": .teal,
            "cyan": .cyan, "blue": .blue, "indigo": .indigo, "purple": .purple, "pink": .pink, "gray": .gray,
        ]
        if let color = named[name.lowercased()] {
            self = color
        } else if name.hasPrefix("#"), name.count == 7, let hex = UInt32(name.dropFirst(), radix: 16) {
            self.init(red: Double(hex >> 16 & 0xff) / 255, green: Double(hex >> 8 & 0xff) / 255,
                      blue: Double(hex & 0xff) / 255)
        } else {
            return nil
        }
    }
}

/// Name and icon of an installed app, for published rows that aren't backed by a menu bar item.
enum AppInfo {
    private static var cache: [String: (name: String, icon: NSImage)?] = [:]

    static func lookup(_ bundleId: String) -> (name: String, icon: NSImage)? {
        if let hit = cache[bundleId] { return hit }
        let info = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId).map { url in
            (name: FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""),
             icon: NSWorkspace.shared.icon(forFile: url.path))
        }
        cache[bundleId] = info
        return info
    }
}

private let secondary = Color.white.opacity(0.62)

/// A row's readout, ticking once a second when Notchbar is keeping the time itself.
private struct Readout: View {
    let row: DrawerRow

    var body: some View {
        if row.clock != nil {
            TimelineView(.periodic(from: .now, by: 1)) { Text(row.readout(at: $0.date)) }
        } else {
            Text(row.text)
        }
    }
}

/// What sits in the menu bar row against the notch's right edge while the panel is closed.
private struct RestingItem: View {
    let row: DrawerRow
    let onLeft: Bool
    /// The glyph alone, for a menu bar with little room.
    let compact: Bool
    let height: CGFloat

    /// Glyph plus the padding below.
    static func compactWidth(_ row: DrawerRow) -> CGFloat { iconSize(row) + inner(row) + outer(row) }
    /// A picture sits a little further from the edge of the black than from its top and bottom: the
    /// rounded corner beside it eats into the room.
    private static func isPicture(_ row: DrawerRow) -> Bool { if case .picture = row.glyph { return true }; return false }
    static func outer(_ row: DrawerRow) -> CGFloat { isPicture(row) ? 9 : 11 }
    static func inner(_ row: DrawerRow) -> CGFloat { isPicture(row) ? 6 : 4 }
    /// A picture, such as an album cover, is drawn larger than a glyph: it has detail to show.
    static func iconSize(_ row: DrawerRow) -> CGFloat {
        if case .picture = row.glyph { return 18 }
        return 14
    }

    var body: some View {
        HStack(spacing: 7) {
            // Music that is playing keeps its sound bars beside the cover, on the side nearer the
            // notch. They are part of the item, so nothing else can take their place.
            let bars = !compact && row.media?.playing == true
            if bars, !onLeft { SoundBars(color: row.media?.accent != nil ? row.tint ?? .white : .white) }
            RowIcon(row: row, size: Self.iconSize(row))
            if bars, onLeft { SoundBars(color: row.media?.accent != nil ? row.tint ?? .white : .white) }
            if !compact, !row.restingReadout(at: .now).isEmpty {
                TimelineView(.periodic(from: .now, by: row.restingTicks ? 1 : 3600)) { context in
                    Text(row.restingReadout(at: context.date))
                }
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()
                .lineLimit(1)
            }
        }
        .foregroundStyle(.white)
        // The wider padding faces away from the notch.
        .padding(.leading, onLeft ? Self.outer(row) : Self.inner(row))
        .padding(.trailing, onLeft ? Self.inner(row) : Self.outer(row))
        .frame(height: height)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(row.name), \(row.restingReadout(at: .now))")
    }
}
/// A small level meter for music that is playing. The bars move on their own: Notchbar can't hear
/// the audio, so this shows that something is playing, not what it sounds like.
///
/// They can run for hours, so they are Core Animation layers: the window server moves them, and
/// Notchbar does no work per frame.
private struct SoundBars: View {
    let color: Color

    var body: some View {
        Bars(color: color)
            .frame(width: CGFloat(SoundBarsView.count) * 4 - 2, height: SoundBarsView.height)
            .accessibilityHidden(true)
    }

    private struct Bars: NSViewRepresentable {
        let color: Color

        func makeNSView(context: Context) -> SoundBarsView { SoundBarsView() }
        func updateNSView(_ view: SoundBarsView, context: Context) {
            view.setColor(color.resolve(in: context.environment).cgColor)
        }
    }
}

private final class SoundBarsView: NSView {
    static let count = 4
    static let height: CGFloat = 12
    /// Every speed in `level` is a multiple of 0.1 radians a second, so the pattern repeats
    /// seamlessly after exactly this long.
    private static let loop = 2 * Double.pi / 0.1
    private static let heights: [[CGFloat]] = (0..<count).map { index in
        let steps = Int(loop * 16)
        return (0...steps).map { barHeight(index, at: loop * Double($0) / Double(steps)) }
    }

    /// Two sines at unrelated speeds per bar, so the pattern doesn't visibly repeat.
    private static func barHeight(_ index: Int, at t: Double) -> CGFloat {
        let a = sin(t * (5.1 + Double(index) * 1.7) + Double(index) * 1.3)
        let b = sin(t * (2.3 + Double(index) * 0.9) + Double(index) * 2.1)
        return 3 + 9 * (0.25 + 0.75 * abs(a * 0.6 + b * 0.4))
    }

    private let bars = (0..<count).map { _ in CAGradientLayer() }
    private var color: CGColor?

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: CGFloat(Self.count) * 4 - 2, height: Self.height))
        wantsLayer = true
        // Where the pattern has got to, so a meter drawn anew picks up in step with the last.
        let offset = CACurrentMediaTime().truncatingRemainder(dividingBy: Self.loop)
        for (index, bar) in bars.enumerated() {
            bar.startPoint = CGPoint(x: 0, y: 0.5)
            bar.endPoint = CGPoint(x: 1, y: 0.5)
            bar.cornerRadius = 1
            bar.bounds = CGRect(x: 0, y: 0, width: 2, height: Self.barHeight(index, at: offset))
            bar.position = CGPoint(x: CGFloat(index) * 4 + 1, y: Self.height / 2)
            let animation = CAKeyframeAnimation(keyPath: "bounds.size.height")
            animation.values = Self.heights[index]
            animation.duration = Self.loop
            animation.timeOffset = offset
            animation.repeatCount = .infinity
            animation.isRemovedOnCompletion = false
            animation.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 24)
            bar.add(animation, forKey: "level")
            layer?.addSublayer(bar)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func setColor(_ color: CGColor) {
        guard color != self.color else { return }
        self.color = color
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // A white left edge on every bar, a pixel or two of it, so a dim colour still reads against
        // the black.
        for bar in bars { bar.colors = [CGColor(gray: 1, alpha: 1), color] }
        CATransaction.commit()
    }
}

private let surface = Color(white: 0.11)
private let quietSurface = Color(white: 0.24)

/// The notch and the popout below it, drawn as one shape so they move as one thing.
///
/// At rest it is the notch with its rounded bottom corners. `bodyHeight` extends it down and
/// `bodyWidth` swells the part below the menu bar out sideways, in one continuous outline.
struct NotchShape: Shape {
    var notch: CGSize
    var bodyWidth: CGFloat
    var bodyHeight: CGFloat
    /// 0 at rest, 1 fully out. One value drives both dimensions, so their relationship is fixed: the
    /// shape gains most of its height before it gains width, and is never a thin wide sliver.
    var progress: CGFloat = 1
    /// How far the resting notch reaches to each side, to hold live items in the menu bar row.
    var earLeft: CGFloat = 0
    var earRight: CGFloat = 0

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>>> {
        get { AnimatablePair(AnimatablePair(bodyWidth, bodyHeight), AnimatablePair(progress, AnimatablePair(earLeft, earRight))) }
        set {
            bodyWidth = newValue.first.first; bodyHeight = newValue.first.second
            progress = newValue.second.first
            earLeft = newValue.second.second.first; earRight = newValue.second.second.second
        }
    }

    private static func ease(_ value: CGFloat, from start: CGFloat, to end: CGFloat) -> CGFloat {
        let t = min(max((value - start) / (end - start), 0), 1)
        return t * t * (3 - 2 * t)
    }

    func path(in rect: CGRect) -> Path {
        let height = max(bodyHeight, 0) * Self.ease(progress, from: 0, to: 0.6)
        let widen = Self.ease(progress, from: 0.25, to: 1)
        let full = max(bodyWidth - notch.width, 0) / 2
        let left = rect.midX - notch.width / 2, right = rect.midX + notch.width / 2
        let shoulder = rect.minY + notch.height
        let earLeft = max(earLeft, 0), earRight = max(earRight, 0)
        // The stub: the notch and whatever rests beside it. It stays as it is while the shape opens,
        // and the part below grows out of its full width, not out of the bare notch.
        var path = Path(roundedRect: CGRect(x: left - earLeft, y: rect.minY, width: notch.width + earLeft + earRight,
                                            height: notch.height + height),
                        cornerRadii: RectangleCornerRadii(bottomLeading: 14, bottomTrailing: 14), style: .continuous)
        // How far the part below reaches past the stub on each side.
        let past = [max(full - earLeft, 0) * widen, max(full - earRight, 0) * widen]
        guard max(past[0], past[1]) > 0.25 else { return path }
        // Its corners grow with it, so it swells out of the stub's sides instead of appearing as a
        // second box.
        func top(_ past: CGFloat) -> CGFloat { min(18, past * 0.6, height / 2) }
        func bottom(_ past: CGFloat) -> CGFloat { min(14 + 4 * min(past / 18, 1), height / 2) }
        let body = CGRect(x: left - earLeft - past[0], y: shoulder,
                          width: notch.width + earLeft + earRight + past[0] + past[1], height: height)
        path = path.union(Path(roundedRect: body,
                               cornerRadii: RectangleCornerRadii(topLeading: top(past[0]), bottomLeading: bottom(past[0]),
                                                                 bottomTrailing: bottom(past[1]), topTrailing: top(past[1])),
                               style: .continuous))
        // Where the stub's side meets the top edge of the part below, a concave curve joins them, so
        // the outline runs from one into the other without a hard inside corner.
        for (x, direction, past) in [(left - earLeft, -1.0, past[0]), (right + earRight, 1.0, past[1])] where past > 0.25 {
            let fillet = min(10, past * 0.4, height / 2)
            var patch = Path()
            patch.move(to: CGPoint(x: x, y: shoulder - fillet))
            patch.addLine(to: CGPoint(x: x - direction, y: shoulder + 1))
            patch.addLine(to: CGPoint(x: x + direction * fillet, y: shoulder + 1))
            patch.addLine(to: CGPoint(x: x + direction * fillet, y: shoulder))
            patch.addArc(tangent1End: CGPoint(x: x, y: shoulder), tangent2End: CGPoint(x: x, y: shoulder - fillet),
                         radius: fillet)
            patch.closeSubpath()
            path = path.union(patch)
        }
        return path
    }
}

/// The black shape and its contents. Opening swells the shape out of the notch, then brings the apps
/// in; closing clears the apps and draws the shape back.
struct DrawerView: View {
    @ObservedObject var model: DrawerModel
    /// What the content area holds. It trails `model.mode` on the way shut, so the content can leave
    /// before the shape does.
    @State private var shownMode = PanelMode.collapsed
    @State private var contentSize = CGSize.zero
    /// The popout's current size below the notch; the animated value.
    @State private var bodySize = CGSize.zero
    /// How far out the shape is, 0 to 1. See `NotchShape.progress`.
    @State private var progress: CGFloat = 0
    @State private var contentVisible = false
    @State private var sequence: Task<Void, Never>?
    /// The natural widths of the (up to two) resting items, measured.
    @State private var restingWidths: [CGFloat] = [0, 0]
    /// What each side last held, so an item can fade out after it has lost its place.
    @State private var lastPlaced: [Bool: [Placed]] = [:]
    /// What each side held when the notch opened: it stays there until the notch has closed.
    @State private var heldPlaced: [Bool: [Placed]]?
    /// The side each item was first given, by published file. It keeps that side until it stops
    /// asking for a spot: the room changes with every switch of app, and it would hop each time.
    @State private var homes: [String: Bool] = [:]

    private struct Placed {
        var row: DrawerRow
        var width: CGFloat
        var compact: Bool
    }

    /// The items to show beside the notch right now, by side, nearest the notch first, wherever the
    /// menu bar has room. They stay put while the strip or panel is out: it grows from beneath them. The newest goes first: a side that fits its
    /// glyph and readout beats one that fits the glyph alone, and between equals it goes right,
    /// where the room depends on the menu bar's items and seldom changes, while the room on the
    /// left changes with every switch of app. The one before it gets the other side. When that
    /// side has no room even for a glyph, it sits outside the first one, if there is room for both.
    private var resting: [Bool: [Placed]] {
        guard let heldPlaced else { return freshResting }
        let rows = Dictionary(model.rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return heldPlaced.mapValues { items in
            items.map { item in
                var item = item
                if let row = rows[item.row.id], row.showsAtRest { item.row = row }
                return item
            }
        }
    }

    private var freshResting: [Bool: [Placed]] {
        let free = [true: model.snapshot.freeLeftOfNotch ?? 0, false: model.snapshot.freeRightOfNotch ?? 0]
        var placed: [Bool: [Placed]] = [true: [], false: []]
        for (index, row) in model.restingRows.enumerated() {
            let natural = restingWidths[index]
            guard natural > 0 else { continue }
            // Until the left has been measured, don't settle for the glyph alone: the readout may
            // fit there, and the item would hop across a moment later.
            let widths = model.snapshot.freeLeftOfNotch == nil ? [natural] : [natural, RestingItem.compactWidth(row)]
            let home = row.source.flatMap { homes[$0] }
            let sides = home.map { [$0] } ?? (row.media != nil ? [true, false] : [false, true])
            // A side to itself, in either form, before sharing one.
            place: for sharing in [false, true] {
                for width in widths {
                    let compact = width < natural
                    // With no room on its own side, an item waits out of sight instead of crossing over.
                    // The album cover starts on the left, where there is nearly always room;
                    // on the right it would hop across whenever that side gained or lost a few points.
                    for onLeft in sides where placed[onLeft]!.isEmpty != sharing {
                        // Staying put only has to fit. Moving, or changing between readout and
                        // glyph, needs a little to spare, so an item at the edge of fitting doesn't
                        // hop back and forth as the menu bar's items change width by a point or two.
                        let here = (onLeft ? model.restingLeft : model.restingRight) > 0
                            && lastPlaced[onLeft]?.contains { $0.row.name == row.name && $0.compact == compact } == true
                        let taken = placed[onLeft]!.reduce(0) { $0 + $1.width }
                        if taken + width + DrawerModel.restingMargin + (here ? 0 : DrawerModel.restingSlack) <= free[onLeft]! {
                            placed[onLeft]!.append(Placed(row: row, width: width, compact: compact))
                            break place
                        }
                    }
                }
            }
        }
        return placed
    }

    private static func slot(_ items: [Placed]?, _ index: Int) -> Placed? {
        items.flatMap { $0.indices.contains(index) ? $0[index] : nil }
    }

    var body: some View {
        let resting = resting
        let earLeft = resting[true]?.reduce(0) { $0 + $1.width } ?? 0, earRight = resting[false]?.reduce(0) { $0 + $1.width } ?? 0
        let shape = NotchShape(notch: model.notchSize, bodyWidth: bodySize.width, bodyHeight: bodySize.height,
                               progress: progress)
        ZStack(alignment: .top) {
            NotchShape(notch: model.notchSize, bodyWidth: bodySize.width, bodyHeight: bodySize.height,
                       progress: progress, earLeft: earLeft, earRight: earRight)
                .fill(.black)
                // Growing starts at once; shrinking back to the bare notch waits a beat for the items to clear.
                .animation(.spring(response: 0.36, dampingFraction: 0.86).delay(earLeft + earRight == 0 ? 0.1 : 0),
                           value: [earLeft, earRight])
            // Laid out whenever an item wants a spot, so it can be measured before it is shown.
            ForEach(Array(model.restingRows.enumerated()), id: \.offset) { index, row in
                RestingItem(row: row, onLeft: false, compact: false, height: model.notchSize.height)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { restingWidths[index] = $0 }
                    .hidden()
            }
            ForEach([true, false], id: \.self) { onLeft in
                ForEach(0..<2, id: \.self) { index in
                    let shown = Self.slot(resting[onLeft], index)
                    if let item = shown ?? Self.slot(lastPlaced[onLeft], index) {
                        // The second item on a side sits outside the first.
                        let inside = index == 0 ? 0 : (Self.slot(resting[onLeft], 0) ?? Self.slot(lastPlaced[onLeft], 0))?.width ?? 0
                        RestingItem(row: item.row, onLeft: onLeft, compact: item.compact, height: model.notchSize.height)
                            .opacity(shown == nil ? 0 : 1)
                            // In only after the notch has settled at its new width; out before it moves.
                            .animation(shown == nil ? .easeOut(duration: 0.1) : .easeOut(duration: 0.18).delay(0.36),
                                       value: shown == nil)
                            .offset(x: (model.notchSize.width / 2 + inside + item.width / 2) * (onLeft ? -1 : 1))
                            .allowsHitTesting(false)
                    }
                }
            }
            if shownMode != .collapsed {
                content
                    .onGeometryChange(for: CGSize.self) { $0.size } action: {
                        contentSize = $0
                        retarget()
                    }
                    .modifier(ContentPhase(hidden: !contentVisible))
                    .allowsHitTesting(contentVisible)
                    .padding(.top, model.notchSize.height)
                    .mask(shape)
            }
            // Covers the notch. Clicking it (the cursor can go behind the notch) opens or closes the grid.
            Button { model.mode = model.mode == .open ? .glance : .open } label: {
                Color.clear.frame(width: model.notchSize.width, height: model.notchSize.height)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(model.mode == .open ? "Show less" : "Show all")
        }
        .frame(width: DrawerModel.panelWidth, height: DrawerModel.maxHeight, alignment: .top)
        .foregroundStyle(.white)
        .onAppear { shownMode = model.mode }
        .onChange(of: [true, false].map { side in
            (resting[side] ?? []).map { "\($0.row.name) \(Int($0.width))" }.joined(separator: " + ").ifEmpty("- 0")
        }, initial: true) { _, sides in
            model.restingLeft = earLeft
            model.restingRight = earRight
            homes = homes.filter { model.isAsking($0.key) }
            for (onLeft, items) in resting {
                for source in items.compactMap(\.row.source) where homes[source] == nil { homes[source] = onLeft }
            }
            // An item that has just left stays on record, so it can fade where it stood.
            for (onLeft, items) in resting where !items.isEmpty {
                lastPlaced[onLeft] = items + (lastPlaced[onLeft] ?? []).dropFirst(items.count)
            }
            let s = model.snapshot
            Logger(subsystem: "com.jeremyfields.Notchbar", category: "resting").notice(
                "left [\(sides[0], privacy: .public)] right [\(sides[1], privacy: .public)] freeLeft \(s.freeLeftOfNotch.map { Int($0) } ?? -999) freeRight \(s.freeRightOfNotch.map { Int($0) } ?? -999) menus \(NSWorkspace.shared.menuBarOwningApplication?.localizedName ?? "?", privacy: .public) mode \(String(describing: model.mode), privacy: .public)")
        }
        .onChange(of: model.mode) { _, mode in
            if mode != .collapsed {
                shownMode = mode
                if mode != .moment, heldPlaced == nil { heldPlaced = freshResting }
            }
            retarget()
        }
    }

    /// Moves the shape towards what the current mode needs. Called when the mode changes and when the
    /// content's measured size does, so it is safe to call repeatedly; each call replaces the last.
    private func retarget() {
        let closing = model.mode == .collapsed
        // Opening waits for the content's first measurement, which calls this again.
        guard closing || contentSize != .zero else { return }
        let notchWidth = model.notchSize.width
        let target = closing ? CGSize(width: notchWidth, height: 0)
                             : CGSize(width: max(contentSize.width, notchWidth), height: contentSize.height)
        // Where the shape is heading, so the controller doesn't treat the cursor as outside mid-animation.
        model.shapeSize = CGSize(width: target.width, height: model.notchSize.height + target.height)
        let fromRest = progress < 0.01
        sequence?.cancel()
        sequence = Task { @MainActor in
            func pause(_ milliseconds: Int) async -> Bool {
                try? await Task.sleep(for: .milliseconds(milliseconds))
                return !Task.isCancelled
            }
            if closing {
                withAnimation(.easeOut(duration: 0.1)) { contentVisible = false }
                guard await pause(50) else { return }
                withAnimation(.spring(response: 0.42, dampingFraction: 1)) { progress = 0 }
                guard await pause(480) else { return }
                shownMode = .collapsed
                heldPlaced = nil
                model.release()
                contentSize = .zero
                bodySize = .zero
            } else if fromRest {
                bodySize = target
                withAnimation(.spring(response: 0.5, dampingFraction: 0.9)) { progress = 1 }
                guard await pause(210) else { return }
                withAnimation(.easeOut(duration: 0.26)) { contentVisible = true }
            } else {
                // Already out: between the strip and the grid, or interrupted part-way.
                withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
                    bodySize = target
                    progress = 1
                }
                withAnimation(.easeOut(duration: 0.2)) { contentVisible = true }
            }
        }
    }

    @ViewBuilder private var content: some View {
        let rows = model.rows
        if shownMode == .moment, let moment = model.moment {
            MomentView(moment: moment, model: model).transition(.opacity)
        } else if !model.snapshot.trusted {
            VStack(spacing: 6) {
                Text("Notchbar needs Accessibility access to read the menu bar.").foregroundStyle(secondary)
                Button("Open Accessibility Settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.blue)
            }
            .font(.system(size: 12))
            .padding(14)
        } else if rows.isEmpty {
            Text(model.snapshot.problem ?? "Nothing is hidden on this display.")
                .font(.system(size: 12))
                .foregroundStyle(secondary)
                .padding(14)
        } else if shownMode == .glance {
            GlanceStrip(rows: model.stripRows, model: model).transition(.opacity)
        } else {
            OpenPanel(rows: rows, model: model).transition(.opacity)
        }
    }
}

/// How the content enters and leaves the shape: blurred, faint and slightly small, anchored at the notch.
private struct ContentPhase: ViewModifier {
    let hidden: Bool

    func body(content: Content) -> some View {
        content
            .blur(radius: hidden ? 8 : 0)
            .opacity(hidden ? 0 : 1)
            .scaleEffect(hidden ? 0.92 : 1, anchor: .top)
    }
}

// MARK: - Glance

/// Offers its one child no more than `width`, and takes only the room the child then asks for.
private struct Capped: Layout {
    let width: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(ProposedViewSize(width: min(proposal.width ?? width, width), height: proposal.height)) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}

/// One row of chips: items with something to read, then icon-only ones.
private struct GlanceStrip: View {
    let rows: [DrawerRow]
    let model: DrawerModel

    private var live: [DrawerRow] { rows.filter(\.isLive) }
    private var quiet: [DrawerRow] { rows.filter { !$0.isLive } }

    /// The first of these that fits: everything; then the readouts, with the icon-only items folded
    /// into a count; then the readouts scrolling, with the way to the full panel pinned in view.
    var body: some View {
        Capped(width: Self.maxWidth) { fitted }
    }

    private var fitted: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                chips(live)
                if !live.isEmpty, !quiet.isEmpty {
                    Rectangle().fill(.white.opacity(0.2)).frame(width: 1, height: 20).padding(.horizontal, 3)
                }
                chips(quiet)
                more(count: 0)
            }
            .padding(8)
            HStack(spacing: 6) {
                chips(live)
                more(count: quiet.count)
            }
            .padding(8)
            HStack(spacing: 6) {
                ScrollView(.horizontal) { HStack(spacing: 6) { chips(live) } }
                    .scrollIndicators(.never)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                more(count: quiet.count)
            }
            .padding(8)
            .frame(width: Self.maxWidth)
        }
    }

    /// Room is kept on each side so the strip's rounded ends stay inside the panel.
    private static let maxWidth = DrawerModel.panelWidth - 20

    private func chips(_ rows: [DrawerRow]) -> some View {
        ForEach(rows) { row in
            Chip(row: row, width: model.chipWidths[row.id]) { model.onActivate(row) }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                    if model.chipWidths[row.id] == nil { model.chipWidths[row.id] = width.rounded(.up) }
                }
        }
    }

    /// Opens the full panel. `count` is how many icon-only items were left out of the strip.
    private func more(count: Int) -> some View {
        Button { model.mode = .open } label: {
            HStack(spacing: 3) {
                if count > 0 { Text("+\(count)").font(.system(size: 11, weight: .semibold)).monospacedDigit() }
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(secondary)
            .padding(.horizontal, count > 0 ? 6 : 0)
            .frame(minWidth: 28)
            .frame(height: 32)
            .fixedSize()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(count > 0 ? "Show all, \(count) more" : "Show all")
    }
}

/// One app's alert: its glyph on a tile, the line, a quieter line naming the app, and its buttons.
/// The last button is the one to press, so it is drawn as the primary.
private struct MomentView: View {
    let moment: Moment
    @ObservedObject var model: DrawerModel

    var body: some View {
        HStack(spacing: 12) {
            Button { if let url = moment.row.action { model.onOpenURL(url) } } label: {
                HStack(spacing: 12) {
                    RowIcon(row: moment.row, size: 18)
                        .frame(width: 36, height: 36)
                        .background(surface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(moment.text).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        Text(moment.detail).font(.system(size: 12)).foregroundStyle(secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .allowsHitTesting(moment.row.action != nil)
            .accessibilityLabel("\(moment.text). \(moment.detail)")
            HStack(spacing: 6) {
                ForEach(moment.buttons) { button in
                    let primary = button.id == moment.buttons.last?.id
                    Button(button.title) {
                        if let url = button.url { model.onOpenURL(url) } else { model.mode = .collapsed }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(primary ? .black : .white)
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(primary ? Color(white: 0.96) : Color(white: 0.17),
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(width: 470)
        .contextMenu {
            Button("Stop Alerts from \(moment.row.name)") {
                model.mutedAlerts.append(moment.source)
                model.mode = .collapsed
            }
        }
    }
}

private struct Chip: View {
    let row: DrawerRow
    /// The width it was first drawn at, which it keeps while the strip is out. Nil: as wide as it needs.
    var width: CGFloat?
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                RowIcon(row: row, size: 16)
                if row.isLive {
                    Readout(row: row)
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }
            .padding(.horizontal, row.isLive ? 10 : 8)
            .frame(width: width, height: 32, alignment: .leading)
            .frame(maxWidth: 190)
            .fixedSize()
            // An icon-only item sits on a lighter pill, so a dark icon still shows against the black.
            .background(row.isLive ? surface : quietSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                if hovering { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(0.1)) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Not `.disabled`, which would dim a readout that is still worth reading.
        .allowsHitTesting(row.isClickable)
        .onHover { hovering = $0 }
        .help(row.name)
        .accessibilityLabel(row.isLive ? "\(row.name), \(row.text)" : row.name)
    }
}

// MARK: - Open

/// The grid: a card for each item with something to say, and a dock of icons for the rest.
private struct OpenPanel: View {
    let rows: [DrawerRow]
    let model: DrawerModel
    @ObservedObject private var updater = Updater.shared

    private var unit: CGFloat {
        let inner = DrawerModel.openWidth - 28
        return (inner - DrawerModel.gap * CGFloat(DrawerModel.columns - 1)) / CGFloat(DrawerModel.columns)
    }

    var body: some View {
        let cards = DrawerModel.cardRows(rows), quiet = rows.filter { !$0.isLive }
        let gridHeight = CGFloat(cards.count) * (DrawerModel.cardHeight + DrawerModel.gap) - DrawerModel.gap
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(Date.now, format: .dateTime.weekday(.wide).day().month(.wide))
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Text("\(rows.count) tucked away").font(.system(size: 11)).foregroundStyle(secondary)
            }
            .padding(.horizontal, 4)
            if !cards.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: DrawerModel.gap) {
                        ForEach(cards.indices, id: \.self) { index in
                            HStack(spacing: DrawerModel.gap) {
                                ForEach(cards[index]) { card in
                                    Card(row: card.row, wide: card.span > 1, model: model)
                                        .frame(width: unit * CGFloat(card.span) + DrawerModel.gap * CGFloat(card.span - 1),
                                               height: DrawerModel.cardHeight)
                                }
                            }
                        }
                    }
                }
                .scrollIndicators(.never)
                // No rubber-banding when the cards already fit: it only scrolls when there is more.
                .scrollBounceBehavior(.basedOnSize)
                // Exactly as tall as its cards; it scrolls only when the screen can't hold them.
                .frame(height: min(gridHeight, DrawerModel.maxHeight - 170))
            }
            HStack(spacing: 6) {
                Button {
                    model.mode = .collapsed
                    SettingsWindow.shared.show()
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 13))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(secondary)
                .help("Settings")
                .accessibilityLabel("Settings")
                .padding(.trailing, 4)
                if !quiet.isEmpty {
                    Text("No live data").font(.system(size: 11)).foregroundStyle(secondary).padding(.trailing, 4)
                    ForEach(quiet) { row in Chip(row: row) { model.onActivate(row) } }
                }
                Spacer()
                if let version = updater.availableVersion {
                    Button("Update to \(version)") {
                        model.mode = .collapsed
                        updater.checkForUpdates()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.trailing, 10)
                }
                if !model.mutedAlerts.isEmpty {
                    Button("Unmute alerts (\(model.mutedAlerts.count))") { model.mutedAlerts = [] }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundStyle(secondary)
                        .padding(.trailing, 10)
                }
                Button("Quit Notchbar") { NSApp.terminate(nil) }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(secondary)
            }
            .padding(.horizontal, 4)
            .frame(minHeight: 32)
        }
        .padding(14)
        .frame(width: DrawerModel.openWidth)
    }
}

private struct Card: View {
    let row: DrawerRow
    let wide: Bool
    let model: DrawerModel
    @State private var hovering = false

    private var standard: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                RowIcon(row: row, size: 14)
                Text(row.name).font(.system(size: 11, weight: .medium)).foregroundStyle(secondary).lineLimit(1)
                Spacer(minLength: 4)
                ForEach(row.buttons) { button in
                    CardButton(button: button, model: model)
                }
            }
            .frame(height: 18)
            Readout(row: row)
                .font(.system(size: 20, weight: .bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(height: 24)
            if row.progress(at: .now) != nil {
                TimelineView(.periodic(from: .now, by: row.clock == nil ? 3600 : 1)) { context in
                    Capsule().fill(.white.opacity(0.18)).frame(height: 4).overlay(alignment: .leading) {
                        GeometryReader { geometry in
                            Capsule().fill(row.tint ?? .white.opacity(0.85))
                                .frame(width: geometry.size.width * (row.progress(at: context.date) ?? 0))
                        }
                    }
                }
            }
            if let detail = row.detail {
                Text(detail).font(.system(size: 11)).foregroundStyle(secondary).lineLimit(1)
            }
        }
    }

    var body: some View {
        Group {
            if let agenda = row.agenda {
                Agenda(events: agenda, model: model)
            } else if let media = row.media {
                MediaCard(row: row, media: media, model: model)
            } else if let reminders = row.reminders {
                Checklist(entries: reminders, model: model)
            } else {
                standard
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            // The Now Playing card takes a wash of its cover's colour, strongest behind the cover.
            if row.media?.accent != nil, let tint = row.tint {
                LinearGradient(colors: [tint.opacity(0.34), tint.opacity(0.06)], startPoint: .leading, endPoint: .trailing)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
        .background(surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            if hovering, row.isClickable {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(0.07)).allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        // A tap, not a Button, so the card's own buttons still take their clicks.
        .onTapGesture { if row.isClickable { model.onActivate(row) } }
        .onHover { hovering = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(row.name), \(row.text)")
        .accessibilityAddTraits(row.isClickable ? .isButton : [])
    }
}

/// A button in a card's corner: a word, or a symbol for a control such as play.
private struct CardButton: View {
    let button: PublishedButton
    let model: DrawerModel

    var body: some View {
        Button { if let url = button.url { model.onOpenURL(url) } } label: {
            Group {
                if let symbol = button.symbol {
                    Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).frame(width: 12)
                } else {
                    Text(button.title)
                }
            }
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(button.symbol == nil ? "" : button.title)
        .accessibilityLabel(button.title)
    }
}

/// The Now Playing widget's card: the cover, then the track, its controls and how far through it is.
private struct MediaCard: View {
    let row: DrawerRow
    let media: MediaInfo
    let model: DrawerModel

    /// The cover's colour, when it has one.
    private var accent: Color? { media.accent != nil ? row.tint : nil }

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let cover = media.artwork {
                    Image(nsImage: cover).resizable().scaledToFill()
                } else {
                    ZStack {
                        Color.white.opacity(0.08)
                        Image(systemName: "music.note").font(.system(size: 26, weight: .semibold))
                            .foregroundStyle(row.tint ?? .white)
                    }
                }
            }
            .frame(width: 64, height: 64)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.white.opacity(0.18), lineWidth: 1))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(row.name).font(.system(size: 11, weight: .medium)).foregroundStyle(secondary).lineLimit(1)
                    Spacer(minLength: 4)
                    ForEach(row.buttons) { button in CardButton(button: button, model: model) }
                }
                .frame(height: 22)
                Text(media.title).font(.system(size: 15, weight: .bold)).lineLimit(1)
                Text([media.artist, media.album].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 11)).foregroundStyle(secondary).lineLimit(1)
                Spacer(minLength: 0)
                if media.progress(at: .now) != nil {
                    TimelineView(.periodic(from: .now, by: media.playing ? 1 : 3600)) { context in
                        Capsule().fill(.white.opacity(0.18)).frame(height: 4).overlay(alignment: .leading) {
                            GeometryReader { geometry in
                                Capsule().fill(accent ?? .white.opacity(0.85))
                                    .frame(width: geometry.size.width * (media.progress(at: context.date) ?? 0))
                            }
                        }
                    }
                    .padding(.bottom, 4)
                }
            }
        }
        .frame(maxHeight: .infinity)
    }
}

/// Calendar's red, for the weekday and the tile's band.
private let calendarRed = Color(nsColor: .systemRed)

/// The Calendar widget's card, laid out like Calendar's own: the date on the left, and today's
/// remaining events on the right, each with a bar in its calendar's colour.
private struct Agenda: View {
    let events: [CalendarEvent]
    let model: DrawerModel
    private static let shown = 2

    var body: some View {
        let now = Date.now
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 0) {
                Text(now, format: .dateTime.weekday(.abbreviated))
                    .textCase(.uppercase)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(calendarRed)
                Text(now, format: .dateTime.day())
                    .font(.system(size: 30, weight: .light))
                    .padding(.top, -3)
                Spacer(minLength: 0)
                if events.count > Self.shown {
                    Text("\(events.count - Self.shown) more").font(.system(size: 10.5)).foregroundStyle(secondary)
                }
            }
            .frame(width: 50, alignment: .leading)
            if events.isEmpty {
                Text("No more events today")
                    .font(.system(size: 12))
                    .foregroundStyle(secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(events.prefix(Self.shown)) { event in line(event, now: now) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func line(_ event: CalendarEvent, now: Date) -> some View {
        let wait = event.start.timeIntervalSince(now)
        let times = Date.IntervalFormatStyle(date: .omitted, time: .shortened)
        // Leads with how soon, while that is the useful part: "Now", "in 9m".
        let lead: String? = wait <= 0 ? "Now" : wait <= 3600 ? CalendarWidget.until(wait, start: event.start) : nil
        let rest = [wait <= 0 ? "until \(event.end.formatted(date: .omitted, time: .shortened))" : times.format(event.start..<event.end),
                    event.location].compactMap { $0 }.joined(separator: " · ")
        return HStack(spacing: 7) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(event.color.map { Color(cgColor: $0) } ?? calendarRed)
                .frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                (Text(lead.map { "\($0) · " } ?? "").foregroundStyle(.white).fontWeight(.medium) + Text(rest).foregroundStyle(secondary))
                    .font(.system(size: 10.5))
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if let join = event.join, wait <= CalendarWidget.liveLead {
                Button("Join") { model.onOpenURL(join) }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
        }
        .frame(height: 28)
        .accessibilityElement(children: .combine)
    }
}

/// What is due, as Reminders draws it: a count, then each one with a ring to tick it off.
private struct Checklist: View {
    let entries: [ReminderEntry]
    let model: DrawerModel
    private static let shown = 2
    private static let blue = Color(red: 0.04, green: 0.52, blue: 1.0)

    var body: some View {
        let now = Date.now
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Today")
                    .textCase(.uppercase)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Self.blue)
                Text("\(entries.count)")
                    .font(.system(size: 30, weight: .light))
                    .padding(.top, -3)
                Spacer(minLength: 0)
                if entries.count > Self.shown {
                    Text("\(entries.count - Self.shown) more").font(.system(size: 10.5)).foregroundStyle(secondary)
                }
            }
            .frame(width: 50, alignment: .leading)
            if entries.isEmpty {
                Text("Nothing due today")
                    .font(.system(size: 12))
                    .foregroundStyle(secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(entries.prefix(Self.shown)) { entry in line(entry, now: now) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func line(_ entry: ReminderEntry, now: Date) -> some View {
        let overdue = RemindersWidget.isOverdue(entry, now: now)
        let when: String? = entry.due.map { due in
            if Calendar.current.isDate(due, inSameDayAs: now) {
                return entry.timed ? due.formatted(date: .omitted, time: .shortened) : "Today"
            }
            return due.formatted(.relative(presentation: .named))
        }
        return HStack(spacing: 8) {
            Button { if let url = RemindersWidget.completeURL(entry) { model.onOpenURL(url) } } label: {
                Circle()
                    .strokeBorder(entry.color.map { Color(cgColor: $0) } ?? Self.blue, lineWidth: 1.5)
                    .frame(width: 16, height: 16)
                    .frame(width: 22, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Mark as completed")
            .accessibilityLabel("Complete \(entry.title)")
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                (Text(when ?? "").foregroundStyle(overdue ? calendarRed : secondary)
                    + Text([when == nil ? nil : "", entry.list].compactMap { $0 }.joined(separator: " · ")).foregroundStyle(secondary))
                    .font(.system(size: 10.5))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .frame(height: 28)
    }
}

/// Today's date as Calendar's icon draws it: a white tile, a red band, the day of the month.
private struct DateTile: View {
    let date: Date
    let size: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            calendarRed.frame(height: size * 0.27)
            Text(date, format: .dateTime.day())
                .font(.system(size: size * 0.56, weight: .bold, design: .rounded))
                .foregroundStyle(Color(white: 0.12))
                .minimumScaleFactor(0.5)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: size, height: size)
        .background(.white)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
    }
}

private struct RowIcon: View {
    let row: DrawerRow
    let size: CGFloat

    var body: some View {
        Group {
            switch row.glyph {
            case .symbol(let name):
                Image(systemName: name).resizable().scaledToFit().fontWeight(.semibold).foregroundStyle(row.tint ?? .white)
            case .image(let image):
                Image(nsImage: image).renderingMode(.template).resizable().scaledToFit()
                    .foregroundStyle(row.tint ?? .white)
            case .date:
                TimelineView(.everyMinute) { context in DateTile(date: context.date, size: size) }
            case .picture(let image):
                Image(nsImage: image).resizable().scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
                    // A hairline inside the edge, so a dark cover still reads against the black.
                    .overlay(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                        .strokeBorder(.white.opacity(0.28), lineWidth: 0.75))
            case nil:
                if let icon = row.icon {
                    // In full colour: a grey app icon at this size is hard to tell from the next.
                    Image(nsImage: icon).resizable()
                } else {
                    Image(systemName: "dot.radiowaves.left.and.right").resizable().scaledToFit()
                        .foregroundStyle(row.tint ?? secondary)
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
