import AppKit
import Observation

/// What the window is doing to Ohm, as opposed to what the apps are.
@MainActor
@Observable
final class PetMotion {
    var walking: CGFloat = 0
    var poked = Date.distantPast
    var reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    var saving = ProcessInfo.processInfo.isLowPowerModeEnabled
}

/// Never takes focus from the app you're in.
private final class PetPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Handles the mouse itself: drag to move, click to poke, right-click for the menu.
private final class PetView: OhmView {
    var onClick: () -> Void = {}
    var onDragStart: () -> Void = {}
    var onDragEnd: () -> Void = {}
    var makeMenu: () -> NSMenu? = { nil }
    private var grab: (mouse: NSPoint, origin: NSPoint)?
    private var dragged = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { self }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        grab = (NSEvent.mouseLocation, window.frame.origin)
        dragged = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let grab, let window else { return }
        let mouse = NSEvent.mouseLocation
        let delta = CGSize(width: mouse.x - grab.mouse.x, height: mouse.y - grab.mouse.y)
        if !dragged {
            guard hypot(delta.width, delta.height) > 3 else { return }
            dragged = true
            onDragStart()
        }
        window.setFrameOrigin(NSPoint(x: grab.origin.x + delta.width, y: grab.origin.y + delta.height))
    }

    override func mouseUp(with event: NSEvent) {
        guard grab != nil else { return }
        grab = nil
        if dragged { onDragEnd() } else { onClick() }
    }

    override func menu(for event: NSEvent) -> NSMenu? { makeMenu() }
    override func rightMouseDown(with event: NSEvent) {
        if let menu = makeMenu() { NSMenu.popUpContextMenu(menu, with: event, for: self) }
    }
}

/// Puts Ohm on the desktop and keeps it in step with what apps publish.
@MainActor
final class PetController: NSObject {
    static let shared = PetController()

    let brain = PetBrain()
    private let motion = PetMotion()
    /// Everything published, by apps and by the built-in widgets, at the last change.
    private var items: [PublishedItem] = []
    private var mutedAlerts: [String] = []
    private var ticks = 0
    private var panel: PetPanel?
    private var ticker: Timer?
    private var walk: Timer?
    private var monitors: [Any] = []
    private var dragging = false
    /// Where you put it: walks wander around this and come back.
    private var home = NSPoint.zero
    private var nextWalk = Date().addingTimeInterval(8)
    private var hiddenUntil: Date?
    private let bubble = PetBubble()
    /// When the cursor came onto Ohm, while it is there.
    private var hoverSince: Date?
    private static let homeKey = "petHome"

    func setVisible(_ visible: Bool) { visible ? show() : hide() }

    /// Takes what is published now. `muted` are the names whose alerts the notch doesn't show either.
    func follow(_ items: [PublishedItem], muted: [String] = []) {
        self.items = items
        mutedAlerts = muted
        if panel != nil { sync() }
    }

    private func show() {
        guard panel == nil else { return }
        let panel = PetPanel(contentRect: NSRect(origin: .zero, size: Ohm.size), styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        // On every desktop, but not over full-screen apps (that would need .fullScreenAuxiliary).
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        let view = PetView(brain: brain, motion: motion)
        view.onClick = { [weak self] in self?.click() }
        view.onDragStart = { [weak self] in self?.dragging = true; self?.stopWalk(); self?.bubble.hide() }
        view.onDragEnd = { [weak self] in self?.dropped() }
        view.makeMenu = { [weak self] in self?.menu() }
        panel.contentView = view
        self.panel = panel

        home = onScreen(savedHome())
        panel.setFrameOrigin(home)
        panel.orderFrontRegardless()
        PetZoneStore.shared.onChange = { [weak self] in self?.zoneChanged() }

        // Clicks outside the body go to whatever is underneath.
        let moved: (NSEvent) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.trackMouse() } }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved, handler: moved) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved, handler: { moved($0); return $0 }) { monitors.append(local) }

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        center.addObserver(self, selector: #selector(powerChanged), name: .NSProcessInfoPowerStateDidChange, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(powerChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)

        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        sync()
    }

    private func hide() {
        stopWalk()
        ticker?.invalidate()
        ticker = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        PetZoneStore.shared.onChange = {}
        bubble.hide()
        hoverSince = nil
        panel?.close()
        panel = nil
        hiddenUntil = nil
        brain.preview = nil
        brain.reset()
    }

    // MARK: Following the apps

    /// Re-read after the settings change.
    func sync() {
        let feed = PetFeed(items: items, ignoring: PetSettings.shared.ignored, muted: mutedAlerts)
        brain.update(feed.activities, music: feed.music, awake: feed.awake)
    }

    private func tick() {
        // Nothing announces an item expiring or its app quitting, so look now and then.
        ticks += 1
        if ticks % 10 == 0 { sync() } else { brain.tick() }
        if bubble.isShown { say() }
        if let until = hiddenUntil, until <= Date() {
            hiddenUntil = nil
            panel?.orderFrontRegardless()
        }
        guard hiddenUntil == nil, !motion.reduced, !motion.saving, !dragging, walk == nil,
              brain.shownMood == .idle, Date() >= nextWalk else { return }
        startWalk()
    }

    // MARK: Moving

    private func startWalk() {
        guard let panel else { return }
        let start = panel.frame.origin.x
        // Walks never leave the area home is in: its zone, or else its display. Only a drag changes displays.
        guard let area = area(for: home) else { return }
        // Without a zone Ohm paces around the spot you chose; inside one it has the run of the place.
        let wish = PetZoneStore.shared.active == nil ? home.x + .random(in: -160...160) : start + .random(in: -400...400)
        let target = clamp(NSPoint(x: wish, y: home.y), to: area).x
        nextWalk = Date().addingTimeInterval(.random(in: 15...45))
        guard abs(target - start) > 25 else { return }
        motion.walking = target > start ? 1 : -1
        walk = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let panel = self.panel else { return }
                var origin = panel.frame.origin
                let left = target - origin.x
                guard abs(left) > 1.2, self.brain.shownMood == .idle else { return self.stopWalk() }
                origin.x += left > 0 ? 1.1 : -1.1
                panel.setFrameOrigin(origin)
            }
        }
    }

    private func stopWalk() {
        walk?.invalidate()
        walk = nil
        if motion.walking != 0 { motion.walking = 0 }
    }

    private func dropped() {
        dragging = false
        guard let panel else { return }
        home = onScreen(panel.frame.origin)
        panel.setFrameOrigin(home)
        UserDefaults.standard.set(NSStringFromPoint(home), forKey: Self.homeKey)
        nextWalk = Date().addingTimeInterval(20)
    }

    private func savedHome() -> NSPoint {
        if let saved = UserDefaults.standard.string(forKey: Self.homeKey) { return NSPointFromString(saved) }
        guard let visible = NSScreen.main?.visibleFrame else { return .zero }
        return NSPoint(x: visible.maxX - Ohm.size.width - 40, y: visible.minY)
    }

    /// The ground line sits a little above the window's bottom edge.
    private static let below = Ohm.size.height - Ohm.ground - 4

    /// Where a window at `origin` is allowed to be: the zone if there is one, or else the visible part of
    /// the display it's on (the nearest one, if it's in the gap between displays or on one that's gone).
    private func area(for origin: NSPoint) -> CGRect? {
        if let zone = PetZoneStore.shared.active { return zone }
        let middle = NSPoint(x: origin.x + Ohm.size.width / 2, y: origin.y + Ohm.size.height / 2)
        return (NSScreen.nearest(to: middle) ?? NSScreen.main)?.visibleFrame
    }

    /// Keeps the whole window inside the area, with its feet on or above the bottom edge.
    private func clamp(_ origin: NSPoint, to area: CGRect) -> NSPoint {
        NSPoint(x: min(max(origin.x, area.minX), area.maxX - Ohm.size.width),
                y: min(max(origin.y, area.minY - Self.below), area.maxY - Ohm.size.height))
    }

    private func onScreen(_ origin: NSPoint) -> NSPoint {
        area(for: origin).map { clamp(origin, to: $0) } ?? origin
    }

    /// A new zone pulls Ohm inside if it isn't already; clearing one leaves Ohm where it stands.
    private func zoneChanged() {
        guard let panel else { return }
        stopWalk()
        home = onScreen(panel.frame.origin)
        panel.setFrameOrigin(home)
        UserDefaults.standard.set(NSStringFromPoint(home), forKey: Self.homeKey)
        nextWalk = Date().addingTimeInterval(8)
    }

    private func trackMouse() {
        guard let panel, !dragging else { return }
        let mouse = NSEvent.mouseLocation
        let point = NSPoint(x: mouse.x - panel.frame.minX, y: panel.frame.maxY - mouse.y)
        let outside = !Ohm.body.contains(point) || !panel.isVisible
        if panel.ignoresMouseEvents != outside { panel.ignoresMouseEvents = outside }
        if outside {
            hoverSince = nil
            bubble.hide()
        } else if hoverSince == nil {
            // A moment's pause, so passing over Ohm on the way somewhere else doesn't flash it up.
            let since = Date()
            hoverSince = since
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                guard let self, self.hoverSince == since, !self.dragging else { return }
                self.say()
            }
        }
    }

    // MARK: Saying what it's doing

    private func say() {
        guard let panel else { return }
        bubble.show(lines(), hint: brain.focusURL != nil ? "Click to open" : nil, over: panel)
    }

    /// What Ohm is acting out, most pressing first, then everything else going on.
    func lines() -> [PetLine] {
        if let scene = brain.preview { return [PetLine(what: "Preview", detail: scene.label)] }
        func detail(_ a: PetActivity) -> String {
            let app = PetFeed.name(of: a.source, in: items)
            guard let title = a.title, !title.isEmpty else { return app }
            return title.localizedCaseInsensitiveContains(app) ? title : "\(title) · \(app)"
        }
        var lines: [PetLine] = []
        let mood = brain.shownMood
        if let focus = brain.focus, [.failed, .celebrating, .news].contains(mood) {
            let what: String = switch mood {
            case .failed: "Failed"
            case .celebrating: "Finished"
            default: switch focus.kind.flatMap(PetNews.init(rawValue:)) ?? .plain {
                case .message: "New message"
                case .alarm: "Time's up"
                case .power: "Power"
                case .snow: "Fresh snow"
                case .plain: "News"
            }
            }
            lines.append(PetLine(what: what, detail: detail(focus)))
        }
        let current = brain.current + PetFeed(items: items, ignoring: PetSettings.shared.ignored).activities.filter { $0.state == .blocked }
        for a in current where a.state == .waiting { lines.append(PetLine(what: "Needs you", detail: detail(a))) }
        for a in current where a.state == .working {
            let what = switch a.kind.flatMap(PetTool.init(rawValue:)) ?? .run {
            case .write: "Writing"
            case .read: "Reading"
            case .run: "Running"
            case .build: "Building"
            case .deploy: "Deploying"
            case .timer: "Timer running"
            }
            let helpers = a.helpers > 0 ? " with \(a.helpers) helper\(a.helpers == 1 ? "" : "s")" : ""
            lines.append(PetLine(what: what + helpers, detail: detail(a)))
        }
        for a in current where a.state == .blocked { lines.append(PetLine(what: "Limit reached", detail: detail(a))) }
        for a in current where a.state == .ambient {
            lines.append(PetLine(what: a.kind == PetAmbience.coffee.rawValue ? "Keeping the Mac awake" : "Tracking time",
                                 detail: detail(a)))
        }
        if brain.music { lines.append(PetLine(what: "Dancing", detail: "music is playing")) }
        if lines.isEmpty {
            lines.append(mood == .asleep ? PetLine(what: "Asleep", detail: "nothing for ten minutes")
                                         : PetLine(what: "Idle", detail: "nothing going on"))
        }
        return lines
    }

    @objc private func screensChanged() {
        guard let panel else { return }
        stopWalk()
        PetZoneStore.shared.screensChanged()
        // Start from the spot you chose, not wherever the last change pushed it, so Ohm goes back
        // when its display returns.
        home = onScreen(savedHome())
        panel.setFrameOrigin(home)
    }

    @objc private func powerChanged() {
        Task { @MainActor in
            motion.reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            motion.saving = ProcessInfo.processInfo.isLowPowerModeEnabled
            if motion.reduced || motion.saving { stopWalk() }
        }
    }

    // MARK: Clicks and menu

    private func click() {
        motion.poked = Date()
        guard let url = brain.focusURL else { return }
        NSWorkspace.shared.open(url)
    }

    private func menu() -> NSMenu {
        let menu = NSMenu()
        let title = NSMenuItem(title: "\(PetSettings.shared.character.name): \(brain.shownMood.label)", action: nil, keyEquivalent: "")
        menu.addItem(title)
        for activity in brain.current {
            let name = activity.title ?? PetFeed.name(of: activity.source, in: items)
            let item = NSMenuItem(title: activity.url == nil ? name : "Open \(name)", action: nil, keyEquivalent: "")
            if let url = activity.url {
                item.representedObject = url
                item.target = self
                item.action = #selector(open(_:))
            }
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let previews = NSMenu()
        for scene in [nil] + PetScene.all.map(Optional.some) {
            let item = NSMenuItem(title: scene?.label ?? "Follow My Apps", action: #selector(setPreview(_:)), keyEquivalent: "")
            item.representedObject = scene?.label
            item.target = self
            item.state = brain.preview == scene ? .on : .off
            previews.addItem(item)
        }
        let preview = NSMenuItem(title: "Preview", action: nil, keyEquivalent: "")
        preview.submenu = previews
        let characters = NSMenu()
        for character in PetCharacter.allCases {
            let item = NSMenuItem(title: character.name, action: #selector(setCharacter(_:)), keyEquivalent: "")
            item.representedObject = character.rawValue
            item.target = self
            item.state = PetSettings.shared.character == character ? .on : .off
            characters.addItem(item)
        }
        let character = NSMenuItem(title: "Character", action: nil, keyEquivalent: "")
        character.submenu = characters
        let sources = NSMenu()
        for name in Set(items.map(\.name)).union(PetSettings.shared.ignored).sorted() {
            let item = NSMenuItem(title: PetFeed.name(of: name, in: items), action: #selector(toggleSource(_:)), keyEquivalent: "")
            item.representedObject = name
            item.target = self
            item.state = PetSettings.shared.ignored.contains(name) ? .off : .on
            sources.addItem(item)
        }
        let react = NSMenuItem(title: "React To", action: nil, keyEquivalent: "")
        react.submenu = sources
        if !sources.items.isEmpty { menu.addItem(react) }
        menu.addItem(preview)
        menu.addItem(character)
        menu.addItem(.separator())
        let hasZone = PetZoneStore.shared.zone != nil
        let zone = NSMenuItem(title: hasZone ? "Change Zone…" : "Set a Zone…", action: #selector(setZone), keyEquivalent: "")
        zone.target = self
        menu.addItem(zone)
        if hasZone {
            let free = NSMenuItem(title: "Clear Zone", action: #selector(clearZone), keyEquivalent: "")
            free.target = self
            menu.addItem(free)
        }
        menu.addItem(.separator())
        let nap = NSMenuItem(title: "Hide for an Hour", action: #selector(hideForAnHour), keyEquivalent: "")
        nap.target = self
        menu.addItem(nap)
        let off = NSMenuItem(title: "Turn Off \(PetSettings.shared.character.name)", action: #selector(turnOff), keyEquivalent: "")
        off.target = self
        menu.addItem(off)
        return menu
    }

    @objc private func setCharacter(_ item: NSMenuItem) {
        guard let raw = item.representedObject as? String, let character = PetCharacter(rawValue: raw) else { return }
        PetSettings.shared.character = character
    }

    @objc private func open(_ item: NSMenuItem) {
        if let url = item.representedObject as? URL { NSWorkspace.shared.open(url) }
    }

    @objc private func setPreview(_ item: NSMenuItem) {
        let label = item.representedObject as? String
        brain.preview = PetScene.all.first { $0.label == label }
    }

    @objc private func toggleSource(_ item: NSMenuItem) {
        guard let name = item.representedObject as? String else { return }
        PetSettings.shared.toggle(name)
    }

    @objc private func setZone() { PetZoneEditor.shared.begin() }
    @objc private func clearZone() { PetZoneStore.shared.clear() }

    @objc private func hideForAnHour() {
        stopWalk()
        hiddenUntil = Date().addingTimeInterval(3_600)
        bubble.hide()
        panel?.orderOut(nil)
    }

    @objc private func turnOff() {
        // `--ohm` runs nothing else, so there's nothing left to keep open.
        if PetSettings.runsAlone { NSApp.terminate(nil) } else { PetSettings.shared.isOn = false }
    }
}
