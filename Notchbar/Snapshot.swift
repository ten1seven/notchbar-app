import AppKit
import SwiftUI

/// `Notchbar --snapshot <folder>` draws the glance strip and the open grid, with the menu bar's
/// current contents, into PNG files and quits. For checking the design without watching the screen.
/// Add `--items <folder>` to draw published files from that folder instead of the real ones, for
/// pictures that are safe to share, and `--calendar-sample <minutes>` for a made-up next event, and `--now-playing-sample` for a made-up track.
@MainActor
enum Snapshot {
    static func runIfRequested() -> Bool {
        let arguments = CommandLine.arguments
        guard let flag = arguments.firstIndex(of: "--snapshot"), arguments.count > flag + 1 else { return false }
        let folder = URL(fileURLWithPath: arguments[flag + 1], isDirectory: true)

        let model = DrawerModel()
        if let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }),
           let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea,
           let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID {
            let bounds = CGDisplayBounds(id)
            model.notchSize = CGSize(width: right.minX - left.maxX, height: screen.safeAreaInsets.top)
            MenuBarLayout.trace = ["notch right edge x=\(Int(right.minX - screen.frame.minX))"]
            model.snapshot = MenuBarLayout.read(notchScreen: bounds,
                                                notchLeftX: bounds.minX + (left.maxX - screen.frame.minX),
                                                notchRightX: bounds.minX + (right.minX - screen.frame.minX))
        }
        if let flag = arguments.firstIndex(of: "--items"), arguments.count > flag + 1 {
            model.published = PublishedStore().load(from: URL(fileURLWithPath: arguments[flag + 1], isDirectory: true))
        } else {
            model.published = PublishedStore().load()
        }
        // `--calendar-sample <minutes>` adds the Calendar widget with a made-up event that far off.
        if let flag = arguments.firstIndex(of: "--calendar-sample"), arguments.count > flag + 1,
           let minutes = Double(arguments[flag + 1]) {
            let now = Date()
            let start = now.addingTimeInterval(minutes * 60)
            let events = [
                CalendarEvent(id: "sample-1", title: "Design review", start: start, end: start.addingTimeInterval(1800),
                              location: "Room 2", join: URL(string: "https://meet.google.com/abc-defg-hij"),
                              color: CGColor(red: 0.11, green: 0.68, blue: 0.97, alpha: 1)),
                CalendarEvent(id: "sample-2", title: "Lunch with Sam", start: start.addingTimeInterval(5400),
                              end: start.addingTimeInterval(9000), location: "Corner Café",
                              color: CGColor(red: 0.39, green: 0.85, blue: 0.22, alpha: 1)),
                CalendarEvent(id: "sample-3", title: "Planning", start: start.addingTimeInterval(14_400),
                              end: start.addingTimeInterval(18_000),
                              color: CGColor(red: 0.80, green: 0.45, blue: 0.88, alpha: 1)),
                CalendarEvent(id: "sample-4", title: "Gym", start: start.addingTimeInterval(21_600),
                              end: start.addingTimeInterval(25_200),
                              color: CGColor(red: 1.0, green: 0.58, blue: 0.0, alpha: 1)),
            ]
            model.published.append(CalendarWidget.item(for: events, now: now))
        }
        // `--messages-sample <count>` adds the Messages widget with that many unread, mid-nudge.
        if let flag = arguments.firstIndex(of: "--messages-sample"), arguments.count > flag + 1,
           let unread = Int(arguments[flag + 1]) {
            model.published.append(MessagesWidget.item(unread: unread, alert: MessagesWidget.nag(unread, id: "sample")))
        }
        // `--battery-sample <percent>` adds the Battery widget on battery at that charge, as if it
        // had just fallen there.
        if let flag = arguments.firstIndex(of: "--battery-sample"), arguments.count > flag + 1,
           let percent = Int(arguments[flag + 1]) {
            let state = BatteryState(percent: percent, pluggedIn: false, charging: false, minutes: percent * 4)
            let text = BatteryWidget.news(from: BatteryState(percent: percent + 1, pluggedIn: false, charging: false), to: state)
            model.published.append(BatteryWidget.item(for: state, alert: text.map {
                PublishedAlert(id: "sample", text: $0, detail: BatteryWidget.detail(for: state), buttons: [], sticky: false)
            }))
        }
        // `--reminders-sample` adds the Reminders widget with made-up reminders, one just come due.
        if arguments.contains("--reminders-sample") {
            let now = Date()
            let entries = [
                ReminderEntry(id: "sample-1", title: "Renew passport", due: now.addingTimeInterval(-86_400), timed: false,
                              list: "Home", color: CGColor(red: 1.0, green: 0.58, blue: 0.0, alpha: 1)),
                ReminderEntry(id: "sample-2", title: "Call the dentist", due: now.addingTimeInterval(-60), timed: true,
                              list: "Home", color: CGColor(red: 1.0, green: 0.58, blue: 0.0, alpha: 1)),
                ReminderEntry(id: "sample-3", title: "Send the invoice", due: now.addingTimeInterval(7200), timed: true,
                              list: "Work", color: CGColor(red: 0.04, green: 0.52, blue: 1.0, alpha: 1)),
                ReminderEntry(id: "sample-4", title: "Water the plants", due: now, timed: false,
                              list: "Home", color: CGColor(red: 1.0, green: 0.58, blue: 0.0, alpha: 1)),
            ]
            model.published.append(RemindersWidget.item(for: entries, now: now))
        }
        // `--now-playing-sample` adds the Now Playing widget with a made-up track.
        if arguments.contains("--now-playing-sample") {
            // A stand-in cover: a two-colour gradient. `--cover warm|dark|grey` picks another.
            let style = arguments.firstIndex(of: "--cover").flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
            let ends: (NSColor, NSColor) = switch style {
            case "warm": (NSColor(red: 0.55, green: 0.08, blue: 0.10, alpha: 1), NSColor(red: 0.98, green: 0.62, blue: 0.20, alpha: 1))
            case "dark": (NSColor(red: 0.03, green: 0.03, blue: 0.04, alpha: 1), NSColor(red: 0.10, green: 0.22, blue: 0.12, alpha: 1))
            case "grey": (NSColor(white: 0.12, alpha: 1), NSColor(white: 0.75, alpha: 1))
            default: (NSColor(red: 0.10, green: 0.28, blue: 0.62, alpha: 1), NSColor(red: 0.36, green: 0.72, blue: 0.86, alpha: 1))
            }
            let cover = NSImage(size: NSSize(width: 160, height: 160), flipped: false) { rect in
                NSGradient(starting: ends.0, ending: ends.1)?.draw(in: rect, angle: 60)
                return true
            }
            var info = MediaInfo(title: "Blue in Green", artist: "Miles Davis", album: "Kind of Blue", playing: true)
            info.artwork = arguments.contains("--no-cover") ? nil : cover
            info.position = 96
            info.duration = 337
            model.published.append(NowPlayingWidget.item(for: .init(player: NowPlayingWidget.Player.all[0], info: info)))
        }
        // What the layout pass found, for reading alongside the pictures.
        let facts = """
        trusted: \(model.snapshot.trusted)
        messages database: \(MessagesWidget.databaseCount().map { "\($0.recent) unread in 30 days, \($0.all) in all" } ?? "can't read")
        dock badges: \(["com.apple.MobileSMS", "com.apple.mail", "com.apple.finder"].map { id in let b = MessagesWidget.dockBadge(of: id); return "\(id.split(separator: ".").last!) \(b.found ? "in Dock, badge \(b.text ?? "none")" : "not in Dock")" }.joined(separator: "; "))
        problem: \(model.snapshot.problem ?? "none")
        hidden: \(model.snapshot.hidden.map(\.appName))
        front app: \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "unknown")
        free left of notch: \(model.snapshot.freeLeftOfNotch.map { "\(Int($0))pt" } ?? "unknown")
        free right of notch: \(model.snapshot.freeRightOfNotch.map { "\(Int($0))pt" } ?? "unknown")
        resting items, newest first: \(model.restingRows.map(\.name))
        \((MenuBarLayout.trace ?? []).joined(separator: "\n"))
        """
        // With the panel open, shuffle everything behind it: the cards must not move. Closed again,
        // the new state must come through.
        let before = model.snapshot, items = model.published
        func plan() -> [String] { DrawerModel.cardRows(model.rows).map { $0.map { "\($0.id):\($0.span)" }.joined(separator: " ") } }
        func all() -> [String] { model.rows.map(\.id) }
        model.mode = .open
        let opened = plan(), openedAll = all()
        model.snapshot.hidden = Array(before.hidden.reversed().dropFirst())
        model.published = Array(items.reversed().dropFirst())
        let held = plan() == opened && all() == openedAll
        model.mode = .collapsed
        model.release()
        let moved = all() != openedAll
        model.snapshot = before
        model.published = items
        let steady = "layout held while open: \(held) (\(openedAll.count) items); follows once closed: \(moved)"
        try? (facts + "\n" + steady).write(to: folder.appendingPathComponent("layout.txt"), atomically: true, encoding: .utf8)

        // The settings window, at full height and as it opens on a 13-inch laptop's screen.
        for (available, name) in [(CGFloat(5000), "settings"), (700, "settings-small")] {
            let view = SettingsWindow.preview(available: available)
            let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = view
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
            guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(name).png"))
        }

        // Tall enough that a full grid is drawn without scrolling, as on a real display.
        DrawerModel.maxHeight = 940
        for (mode, name) in [(PanelMode.collapsed, "rest"), (.glance, "glance"), (.open, "open"),
                             (.collapsed, "rest-roomy"), (.glance, "glance-roomy"), (.open, "open-roomy"),
                             (.collapsed, "rest-shared"), (.glance, "glance-shared"), (.moment, "moment")] {
            if mode == .moment {
                model.moment = model.published.lazy.compactMap(model.moment(for:)).first
                if model.moment == nil { continue }
            }
            model.mode = .collapsed
            model.release()
            // The resting item as it looks when the menu bar has room for all of it.
            if name == "rest-roomy" {
                model.snapshot.freeRightOfNotch = 400
                model.snapshot.freeLeftOfNotch = 400
            }
            // Two resting items when the right has no room for either: both go on the left.
            if name == "rest-shared" {
                model.snapshot.freeRightOfNotch = 20
                model.snapshot.freeLeftOfNotch = 400
            }
            model.mode = mode
            let view = DrawerView(model: model)
                .background(Color(red: 0.2, green: 0.29, blue: 0.37))
                .transaction { $0.disablesAnimations = true }
            let host = NSHostingView(rootView: view)
            host.frame = CGRect(x: 0, y: 0, width: DrawerModel.panelWidth, height: DrawerModel.maxHeight)
            let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            // Long enough for the opening sequence to finish.
            RunLoop.current.run(until: Date().addingTimeInterval(1.2))
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?
                .write(to: folder.appendingPathComponent("\(name).png"))
        }
        // The shape alone at points along its way out, stacked, to check it in motion.
        let frames = VStack(spacing: 0) {
            ForEach([0.1, 0.2, 0.3, 0.45, 0.6, 0.8, 1], id: \.self) { step in
                NotchShape(notch: model.notchSize, bodyWidth: 630, bodyHeight: 48, progress: step, earLeft: 33, earRight: 60).fill(.black)
                    .frame(width: DrawerModel.panelWidth, height: 96, alignment: .top)
            }
        }
        .background(Color(red: 0.2, green: 0.29, blue: 0.37))
        let renderer = ImageRenderer(content: frames)
        if let tiff = renderer.nsImage?.tiffRepresentation,
           let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try? png.write(to: folder.appendingPathComponent("frames.png"))
        }
        return true
    }
}
