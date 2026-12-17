import os
import AppKit
import SwiftUI

private final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Lets a click on a row register even though the panel never becomes the active window.
private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Owns the panel that sits over the notch: a row of chips on hover, the card grid on click.
///
/// The panel is always the full size and mostly transparent. While collapsed it ignores the mouse,
/// and a global mouse monitor watches for the cursor entering the notch.
final class NotchPanelController {
    private let model = DrawerModel()
    private let published = PublishedStore()
    /// What publishers have written to the folder, and what the built-in widgets have made.
    private var fileItems: [PublishedItem] = []
    /// Keyed by widget, so one widget's update leaves the others' items in place.
    private var widgetItems: [String: [PublishedItem]] = [:]
    private var panel: NotchPanel?
    private var exitTimer: Timer?
    private var refreshTimer: Timer?
    /// Runs out shortly after the last publish, to re-read the menu bar.
    private var settleTimer: Timer?
    private var mouseMonitor: Any?
    private var refreshing = false

    // Moments. An alert is shown once per id; `seenAlerts` maps a published file's name to the last
    // id seen from it, and is saved so a relaunch doesn't replay old alerts.
    private var seenAlerts = UserDefaults.standard.dictionary(forKey: "seenAlerts") as? [String: String] ?? [:]
    private var lastMoment: [String: Date] = [:]
    private var momentDeadline = Date.distantPast
    /// An alert that arrived while the panel was in use, shown when it closes if it is still fresh.
    private var waiting: (item: PublishedItem, since: Date)?
    private static let momentHold: TimeInterval = 5
    /// The least time between two moments from one app.
    private static let momentSpacing: TimeInterval = 30

    // Geometry of the notch display. `notchRect` is AppKit coordinates; the others are CoreGraphics.
    private var notchRect = CGRect.zero
    private var notchScreenCG = CGRect.zero
    private var notchDisplay: CGDirectDisplayID?
    /// The notch display is showing a full-screen app, so the panel is out of sight.
    private var fullScreen = false
    /// The shape's outline at the last check, and an earlier one the cursor may still be in.
    private var watchedShape: CGRect?
    private var graceShape: CGRect?
    private var notchLeftX: CGFloat = 0
    private var notchRightX: CGFloat = 0

    init() {
        model.onActivate = { [weak self] row in
            guard let self else { return }
            let snapshot = self.model.snapshot
            self.collapse()
            if let url = row.action {
                NSWorkspace.shared.open(url)
            } else if let item = row.item {
                ItemOpener.open(item, snapshot: snapshot, notchScreen: self.notchScreenCG)
            }
        }
        model.onOpenURL = { [weak self] url in
            // A playback control acts in place, and leaves the panel open for the next press.
            if MainActor.assumeIsolated({ NowPlayingWidget.perform(url) }) { return }
            // Ticking a reminder off also stays put, unless it was a moment's button.
            if MainActor.assumeIsolated({ RemindersWidget.shared.perform(url) }) {
                if self?.model.mode == .moment { self?.collapse() }
                return
            }
            self?.collapse()
            NSWorkspace.shared.open(url)
        }
        published.onChange = { [weak self] items in
            guard let self else { return }
            self.fileItems = items
            self.model.updatePublished(self.fileItems + self.allWidgetItems)
            self.tellOhm()
            self.noteAlerts(in: items, presenting: true)
            // An app that just published has often just resized its menu bar item too. Re-read the
            // bar once it has settled; several publishing together share one read.
            self.settleTimer?.invalidate()
            self.settleTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { [weak self] _ in self?.refresh() }
        }
        fileItems = published.load()
        model.published = fileItems
        // Whatever is already published at launch is old news.
        noteAlerts(in: model.published, presenting: false)
        // Built-in widgets publish the same kind of item from inside the app.
        MainActor.assumeIsolated {
            CalendarWidget.shared.onChange = { [weak self] items in self?.widget(CalendarWidget.name, published: items) }
            CalendarWidget.shared.start()
            NowPlayingWidget.shared.onChange = { [weak self] items in self?.widget(NowPlayingWidget.name, published: items) }
            NowPlayingWidget.shared.start()
            RemindersWidget.shared.onChange = { [weak self] items in self?.widget(RemindersWidget.name, published: items) }
            RemindersWidget.shared.start()
            BatteryWidget.shared.onChange = { [weak self] items in self?.widget(BatteryWidget.name, published: items) }
            BatteryWidget.shared.start()
            MessagesWidget.shared.onChange = { [weak self] items in self?.widget(MessagesWidget.name, published: items) }
            MessagesWidget.shared.start()
            // Last, so what is already published by now is old news to it.
            tellOhm()
            PetController.shared.setVisible(PetSettings.shared.isOn)
        }
        // The space beside the notch depends on the front app's menus.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.updateFullScreen(); self?.refresh() }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.updateFullScreen() }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.configure() }

        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
            guard let self, self.panel != nil, self.model.mode == .collapsed else { return }
            // An item resting beside the notch counts as part of it.
            var hot = self.notchRect
            hot.origin.x -= self.model.restingLeft
            hot.size.width += self.model.restingLeft + self.model.restingRight
            if hot.insetBy(dx: 0, dy: -1).contains(NSEvent.mouseLocation) { self.expand() }
        }
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            self?.updateFullScreen()
            self?.model.dropStale()
            self?.refresh()
        }
        refreshTimer?.tolerance = 1
        configure()
    }

    /// Finds the notch display and places the panel on it. Hides the panel if there is none.
    private func configure() {
        collapse()
        defer { updateCanPresent() }
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }),
              let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea,
              let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        else {
            panel?.orderOut(nil)
            panel = nil
            return
        }
        let notchHeight = screen.safeAreaInsets.top
        notchRect = CGRect(x: left.maxX, y: screen.frame.maxY - notchHeight,
                           width: right.minX - left.maxX, height: notchHeight)
        notchScreenCG = CGDisplayBounds(id)
        notchDisplay = id
        notchLeftX = notchScreenCG.minX + (left.maxX - screen.frame.minX)
        notchRightX = notchScreenCG.minX + (right.minX - screen.frame.minX)
        model.notchSize = notchRect.size

        DrawerModel.maxHeight = max(screen.frame.height - 40, 400)
        let panel = self.panel ?? makePanel()
        self.panel = panel
        panel.setFrame(CGRect(x: notchRect.midX - DrawerModel.panelWidth / 2,
                              y: screen.frame.maxY - DrawerModel.maxHeight,
                              width: DrawerModel.panelWidth, height: DrawerModel.maxHeight), display: true)
        fullScreen = false
        panel.orderFrontRegardless()
        updateFullScreen()
        refresh()
    }

    /// Steps out of the way while the notch display shows a full-screen app, and back after.
    private func updateFullScreen() {
        guard let panel, let notchDisplay else { return }
        let now = FullScreen.isActive(on: notchDisplay)
        guard now != fullScreen else { return }
        fullScreen = now
        Logger(subsystem: "com.jeremyfields.Notchbar", category: "full-screen")
            .info("\(now ? "full-screen app: hiding" : "full screen over: showing", privacy: .public)")
        if now {
            collapse()
            panel.orderOut(nil)
        } else {
            panel.orderFrontRegardless()
        }
    }

    static let followFocusKey = "moments.followFocus"

    /// Whether the window being worked in is on the notch display. With several displays, a moment
    /// on the notch is out of sight while the work is on another, so Notchbar stands down and
    /// lets apps alert in their own way. Judged by the front app's frontmost window, or by the
    /// cursor when it has none.
    private var focusIsOnNotchDisplay: Bool {
        guard NSScreen.screens.count > 1,
              UserDefaults.standard.object(forKey: Self.followFocusKey) as? Bool ?? true else { return true }
        var point = CGEvent(source: nil)?.location
        if let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
           let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]],
           let window = windows.first(where: { ($0[kCGWindowOwnerPID] as? pid_t) == pid && ($0[kCGWindowLayer] as? Int) == 0 }),
           let dictionary = window[kCGWindowBounds], let bounds = CGRect(dictionaryRepresentation: dictionary as! CFDictionary) {
            point = CGPoint(x: bounds.midX, y: bounds.midY)
        }
        guard let point else { return true }
        return notchScreenCG.contains(point)
    }

    /// Keeps the marker in step with whether a moment would be seen right now.
    func updateCanPresent() {
        Self.setCanPresent(panel != nil && focusIsOnNotchDisplay)
    }

    /// A marker file beside the items folder, present while Notchbar has a notch to show moments
    /// on, and the work is on that display. A publisher that would otherwise show its own alert checks for it (and that Notchbar is
    /// running) before leaving the job to a sticky moment.
    static func setCanPresent(_ can: Bool) {
        let marker = PublishedStore.directory.deletingLastPathComponent().appendingPathComponent("presenting")
        if can {
            if !FileManager.default.fileExists(atPath: marker.path) { FileManager.default.createFile(atPath: marker.path, contents: nil) }
        } else {
            try? FileManager.default.removeItem(at: marker)
        }
    }

    private func makePanel() -> NotchPanel {
        let panel = NotchPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                               backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        // On every desktop, but not in a full-screen app's space: a film or a presentation has the
        // whole screen, notch area included.
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.ignoresMouseEvents = true
        panel.isMovable = false
        let host = FirstMouseHostingView(rootView: DrawerView(model: model))
        host.sizingOptions = []
        panel.contentView = host
        return panel
    }

    /// Ohm lives on the desktop rather than in the notch, and needs neither a panel nor a notch.
    private func tellOhm() {
        MainActor.assumeIsolated { PetController.shared.follow(fileItems + allWidgetItems, muted: model.mutedAlerts) }
    }

    /// Records each alert's id, and presents the ones not seen before.
    private var allWidgetItems: [PublishedItem] { widgetItems.keys.sorted().flatMap { widgetItems[$0] ?? [] } }

    private func widget(_ name: String, published items: [PublishedItem]) {
        widgetItems[name] = items
        model.updatePublished(fileItems + allWidgetItems)
        tellOhm()
        noteAlerts(in: items, presenting: true)
    }

    private func noteAlerts(in items: [PublishedItem], presenting: Bool) {
        var fresh: [PublishedItem] = []
        for item in items {
            guard let alert = item.alert, seenAlerts[item.name] != alert.id else { continue }
            seenAlerts[item.name] = alert.id
            fresh.append(item)
        }
        guard !fresh.isEmpty else { return }
        UserDefaults.standard.set(seenAlerts, forKey: "seenAlerts")
        // One at a time; a burst from several apps shows the first.
        if presenting, let item = fresh.first { present(item) }
    }

    /// Opens the notch on an alert, unless something says this isn't the time.
    private func present(_ item: PublishedItem) {
        let now = Date()
        let log = Logger(subsystem: "com.jeremyfields.Notchbar", category: "moments")
        let reason: String? = if panel == nil { "no notch display" }
            else if model.mutedAlerts.contains(item.name) { "muted" }
            else if !(item.expires.map({ $0 > now }) ?? true) { "expired" }
            // A sticky alert is one its app is relying on Notchbar to deliver, so only muting stops it.
            else if item.alert?.sticky == true { nil }
            else if !(lastMoment[item.name].map({ now.timeIntervalSince($0) >= Self.momentSpacing }) ?? true) { "too soon after the last one" }
            // Not over a full-screen app: a film, a presentation, a game.
            else if fullScreen { "full screen" }
            else if !focusIsOnNotchDisplay { "working on another display" }
            else { nil }
        guard reason == nil, let moment = model.moment(for: item) else {
            log.notice("\(item.name, privacy: .public): not shown (\(reason ?? "no alert", privacy: .public))")
            return
        }
        guard let panel, model.mode == .collapsed else {
            log.notice("\(item.name, privacy: .public): waiting for the panel to close")
            waiting = (item, now)
            return
        }
        log.notice("\(item.name, privacy: .public): shown")
        lastMoment[item.name] = now
        momentDeadline = moment.sticky ? .distantFuture : now.addingTimeInterval(Self.momentHold)
        model.moment = moment
        model.mode = .moment
        panel.ignoresMouseEvents = false
        watchForExit()
    }

    private func expand() {
        guard let panel, model.mode == .collapsed, !fullScreen else { return }
        model.mode = .glance
        panel.ignoresMouseEvents = false
        refresh()
        watchForExit()
    }

    /// Closes the panel once the cursor is away from it. A moment also stays for its few seconds.
    private func watchForExit() {
        exitTimer?.invalidate()
        exitTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self else { return }
            if self.model.mode == .collapsed { return self.collapse() }
            if self.model.mode == .moment, Date() < self.momentDeadline { return }
            // The shape's bounding box, which includes the notch it hangs from.
            let size = self.model.shapeSize
            let visible = CGRect(x: self.notchRect.midX - size.width / 2, y: self.notchRect.maxY - size.height,
                                 width: size.width, height: size.height).insetBy(dx: -12, dy: -12)
            // When the shape changes under the cursor, as it does when the strip's far end is
            // clicked to open the narrower panel, the old outline still counts until the cursor
            // has come inside the new one.
            if let last = self.watchedShape, last != visible { self.graceShape = last }
            self.watchedShape = visible
            let cursor = NSEvent.mouseLocation
            if visible.contains(cursor) {
                self.graceShape = nil
            } else if self.graceShape?.contains(cursor) != true {
                self.collapse()
            }
        }
    }

    private func collapse() {
        exitTimer?.invalidate()
        exitTimer = nil
        watchedShape = nil
        graceShape = nil
        model.mode = .collapsed
        panel?.ignoresMouseEvents = true
        // An alert that arrived while the panel was in use gets its turn, if it's still news.
        if let waiting, Date().timeIntervalSince(waiting.since) < 20 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.present(waiting.item) }
        }
        waiting = nil
    }

    /// Re-reads the menu bar off the main thread; Accessibility calls can block on slow apps.
    private func refresh() {
        updateCanPresent()
        guard panel != nil, !refreshing else { return }
        refreshing = true
        let screen = notchScreenCG, leftX = notchLeftX, rightX = notchRightX
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let snapshot = MenuBarLayout.read(notchScreen: screen, notchLeftX: leftX, notchRightX: rightX)
            DispatchQueue.main.async {
                guard let self else { return }
                // Every assignment redraws the notch, so only a real change is passed on.
                if self.model.snapshot != snapshot { self.model.snapshot = snapshot }
                self.refreshing = false
            }
        }
    }
}
