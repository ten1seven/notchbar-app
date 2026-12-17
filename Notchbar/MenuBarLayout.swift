import AppKit
import ApplicationServices

/// One app's menu bar item that is hidden on the notch display.
struct BarItem: Identifiable, Equatable {
    var id: pid_t { pid }
    let appName: String
    let pid: pid_t
    let bundleId: String?
    /// The item's accessibility title, which for text items is the live readout ("82%").
    /// Empty when it can't currently be read (see `MenuBarLayout`).
    let label: String
    let icon: NSImage?
    /// Where the item is drawn on a display other than the notch display, if anywhere.
    let frame: CGRect?
}

struct LayoutSnapshot: Equatable {
    var trusted = true
    /// Items not visibly placed on the notch display, in bar order (left to right = least to most important).
    var hidden: [BarItem] = []
    /// The system's own "Show Hidden Menu Bar Items" button on the notch display, if present.
    var overflowIndicator: AXUIElement?
    /// True while the system has the hidden items expanded into the space left of the notch.
    var overflowExpanded = false
    /// Apps whose item is visibly placed on the notch display; their published data isn't needed in the panel.
    var visibleBundleIds: Set<String> = []
    /// Empty menu bar between the notch's right edge and the first thing drawn there. Nil if unknown.
    var freeRightOfNotch: CGFloat?
    /// Empty menu bar between the front app's last menu and the notch's left edge. Nil if unknown.
    var freeLeftOfNotch: CGFloat?
    var problem: String?
}

/// Reads the menu bar layout through Accessibility.
///
/// macOS 27 findings this relies on (see Spike/spike.swift):
/// - Items have no windows of their own. `MenuBarAgent` owns one AXWindow per display, and each
///   placed item is an AXGroup whose frame is in that display's coordinates.
/// - The *active* display's window holds anonymous AXButtons. Every *other* display's window holds
///   an AXApplication per item, which identifies the owning app.
/// - An app's own `AXExtrasMenuBar` describes the active display only, and omits items that aren't
///   drawn there. So when the notch display is active, hidden items can't be enumerated from their
///   apps and their titles can't be read; the other display's window is the only inventory.
/// - Items that don't fit are absent, or stacked behind the overflow indicator (to its left).
///
/// Because no single source is complete in both states, we merge them and remember what we've seen.
enum MenuBarLayout {
    private struct Known {
        var name: String
        var icon: NSImage?
        var label = ""
        var labelAt = Date.distantPast
        var order: CGFloat = 0
    }

    /// Only touched from `read`, which the controller never runs concurrently.
    private static var known: [pid_t: Known] = [:]
    /// A readout older than this is dropped instead of being shown as if it were live.
    private static let labelLifetime: TimeInterval = 120
    /// When each item was last found hidden. The menu bar re-fits itself on every switch of app and
    /// whenever an item's text changes width, so one at the edge goes in and out of hiding. It stays
    /// listed until it has been in plain sight this long, so it doesn't come and go with each re-fit.
    private static var lastHidden: [pid_t: Date] = [:]
    private static let settleTime: TimeInterval = 120
    /// Apps found to have menu bar items of their own. Most running apps have none, and asking every
    /// one of them is most of what a read costs, so between full passes only these are asked.
    private static var owners = Set<pid_t>()
    /// When each running app was first seen. A new one is asked on every read until it has had time
    /// to put its item up.
    private static var firstSeen: [pid_t: Date] = [:]
    private static let launchGrace: TimeInterval = 30
    private static var lastFullPass = Date.distantPast
    /// How often every app is asked, for one that adds an item long after it launched.
    private static let fullPassEvery: TimeInterval = 60
    /// UserDefaults key for the last complete inventory, as [bundle identifier: bar position].
    private static let savedInventoryKey = "savedInventory"

    /// Snapshot mode only: what the notch display's menu bar holds, for diagnosing measurements.
    static var trace: [String]?

    static func read(notchScreen: CGRect, notchLeftX: CGFloat, notchRightX: CGFloat) -> LayoutSnapshot {
        guard AXIsProcessTrusted() else { return LayoutSnapshot(trusted: false) }
        var snap = LayoutSnapshot()
        let apps = NSWorkspace.shared.runningApplications
        let me = ProcessInfo.processInfo.processIdentifier

        guard let agent = apps.first(where: {
            $0.localizedName == "MenuBarAgent" || ($0.bundleIdentifier ?? "").hasSuffix("MenuBarAgent")
        }) else {
            snap.problem = "MenuBarAgent not found"
            return snap
        }
        let agentPid = agent.processIdentifier
        let agentEl = AXUIElementCreateApplication(agentPid)
        AXUIElementSetMessagingTimeout(agentEl, 1)

        var seen = Set<pid_t>()
        var clickFrames: [pid_t: CGRect] = [:]
        var notchGroups: [(pid: pid_t, frame: CGRect)] = []
        var foundNotchWindow = false, foundOtherWindow = false
        var rightOfNotch: [CGFloat] = []

        // Pass 1: MenuBarAgent's per-display windows. Named groups only exist on inactive displays.
        for window in AX.children(agentEl) where AX.role(window) == "AXWindow" {
            guard let wf = AX.frame(window) else { continue }
            let isNotch = notchScreen.contains(CGPoint(x: wf.midX, y: wf.minY + 1))
            if isNotch { foundNotchWindow = true } else { foundOtherWindow = true }
            for child in AX.children(window) {
                if isNotch, trace != nil {
                    let f = AX.frame(child)
                    let app = AX.firstDescendant(of: child, role: "AXApplication", depth: 2).map { AX.string($0, kAXTitleAttribute) } ?? ""
                    trace?.append("\(AX.role(child)) x=\(f.map { Int($0.minX - notchScreen.minX) } ?? -1) w=\(f.map { Int($0.width) } ?? -1) \(AX.string(child, kAXIdentifierAttribute)) \(AX.string(child, kAXTitleAttribute)) \(app)")
                }
                if isNotch, let f = AX.frame(child), f.minX >= notchRightX - 1 { rightOfNotch.append(f.minX) }
                let role = AX.role(child)
                // The same button reads "…-indicator" when collapsed and "…-indicator-expanded" when open.
                let identifier = role == "AXButton" ? AX.string(child, kAXIdentifierAttribute) : ""
                if isNotch, identifier.hasPrefix("menu-bar-overflow-indicator") {
                    snap.overflowIndicator = child
                    snap.overflowExpanded = identifier.hasSuffix("-expanded")
                } else if role == "AXGroup", let f = AX.frame(child),
                          let app = AX.firstDescendant(of: child, role: "AXApplication", depth: 2),
                          let pid = owner(of: app, agentPid: agentPid, apps: apps), pid != me {
                    seen.insert(pid)
                    if isNotch { notchGroups.append((pid, f)) } else { clickFrames[pid] = f }
                }
            }
        }
        guard foundNotchWindow else {
            snap.problem = "No menu bar found for the notch display"
            return snap
        }
        // The front app's menus fill the bar from the left. Their frames are on whichever display is
        // active, but the menus sit at the same distance from the left edge on every display.
        // `menuBarOwningApplication`, not the frontmost app: a menu bar app showing its popover is
        // frontmost, but the menus drawn are still the previous app's.
        if let front = NSWorkspace.shared.menuBarOwningApplication {
            let el = AXUIElementCreateApplication(front.processIdentifier)
            AXUIElementSetMessagingTimeout(el, 0.5)
            var display = CGDirectDisplayID(), count: UInt32 = 0
            if let bar = AX.attr(el, "AXMenuBar"), let last = AX.children(bar as! AXUIElement).last.flatMap(AX.frame),
               CGGetDisplaysWithPoint(CGPoint(x: last.midX, y: last.midY), 1, &display, &count) == .success, count > 0 {
                snap.freeLeftOfNotch = (notchLeftX - notchScreen.minX) - (last.maxX - CGDisplayBounds(display).minX)
            }
        }
        let indicatorFrame = snap.overflowIndicator.flatMap(AX.frame)
        // Hidden items are parked, undrawn, in a stack that ends at the overflow indicator and can
        // reach back to the notch. Only the indicator and what lies right of it is on screen.
        if let first = indicatorFrame?.minX ?? rightOfNotch.min() { snap.freeRightOfNotch = first - notchRightX }
        let cutoff = indicatorFrame?.maxX ?? notchRightX
        var visible = Set(notchGroups.filter { $0.frame.minX >= cutoff - 1 }.map(\.pid))

        // Pass 2: each app's own items. Frames here are on the active display, and titles are live.
        let now = Date()
        let pids = Set(apps.map(\.processIdentifier))
        owners.formIntersection(pids)
        firstSeen = firstSeen.filter { pids.contains($0.key) }
        for pid in pids where firstSeen[pid] == nil { firstSeen[pid] = now }
        let full = now.timeIntervalSince(lastFullPass) >= fullPassEvery
        if full { lastFullPass = now }
        for app in apps where app.processIdentifier != agentPid && app.processIdentifier != me {
            let pid = app.processIdentifier
            guard full || owners.contains(pid) || seen.contains(pid) || known[pid] != nil
                    || now.timeIntervalSince(firstSeen[pid] ?? now) < launchGrace else { continue }
            let el = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(el, 0.5)
            guard let bar = AX.attr(el, "AXExtrasMenuBar") else { continue }
            owners.insert(pid)
            for item in AX.children(bar as! AXUIElement) {
                seen.insert(pid)
                let title = AX.string(item, kAXTitleAttribute)
                var entry = known[pid] ?? Known(name: app.localizedName ?? "Unknown", icon: app.icon)
                entry.label = title.isEmpty ? AX.string(item, kAXDescriptionAttribute) : title
                entry.labelAt = now
                known[pid] = entry
                guard let f = AX.frame(item) else { continue }
                if notchScreen.contains(CGPoint(x: f.midX, y: f.midY)) {
                    if f.minX >= cutoff - 1 { visible.insert(pid) }
                } else {
                    clickFrames[pid] = f
                }
            }
        }

        // Merge into the remembered inventory.
        let running = Dictionary(apps.map { ($0.processIdentifier, $0) }, uniquingKeysWith: { a, _ in a })
        for pid in seen where known[pid] == nil {
            guard let app = running[pid] else { continue }
            known[pid] = Known(name: app.localizedName ?? "Unknown", icon: app.icon)
        }
        for (pid, f) in clickFrames { known[pid]?.order = f.minX }
        if foundOtherWindow {
            // Complete inventory: save it for a later launch on the laptop alone.
            let saved = known.reduce(into: [String: Double]()) { out, entry in
                if let id = running[entry.key]?.bundleIdentifier { out[id] = Double(entry.value.order) }
            }
            UserDefaults.standard.set(saved, forKey: savedInventoryKey)
        } else if let saved = UserDefaults.standard.dictionary(forKey: savedInventoryKey) as? [String: Double] {
            // Laptop alone: hidden items can't be enumerated, so fall back to what was last seen.
            for app in apps where app.processIdentifier != me {
                guard let id = app.bundleIdentifier, let order = saved[id] else { continue }
                // One already listed from its own menu bar item has no position yet: give it its old one.
                if let entry = known[app.processIdentifier] {
                    if entry.order == 0 { known[app.processIdentifier]?.order = CGFloat(order) }
                    continue
                }
                known[app.processIdentifier] = Known(name: app.localizedName ?? "Unknown", icon: app.icon,
                                                    order: CGFloat(order))
            }
        }
        // With a second display the inventory is complete, so anything unseen has really gone.
        known = known.filter { running[$0.key] != nil && (!foundOtherWindow || seen.contains($0.key)) }

        lastHidden = lastHidden.filter { known[$0.key] != nil }
        for pid in known.keys where !visible.contains(pid) { lastHidden[pid] = now }
        visible = visible.filter { pid in lastHidden[pid].map { now.timeIntervalSince($0) >= settleTime } ?? true }

        snap.visibleBundleIds = Set(visible.compactMap { running[$0]?.bundleIdentifier })
        snap.hidden = known
            .filter { !visible.contains($0.key) }
            // By name where positions tie: a dictionary's own order can change from one read to the next.
            .sorted { ($0.value.order, $0.value.name, $0.key) < ($1.value.order, $1.value.name, $1.key) }
            .map { pid, k in
                BarItem(appName: k.name, pid: pid, bundleId: running[pid]?.bundleIdentifier,
                        label: now.timeIntervalSince(k.labelAt) < labelLifetime ? k.label : "",
                        icon: k.icon, frame: clickFrames[pid])
            }

        return snap
    }

    /// The pid of the app an AXApplication element inside MenuBarAgent stands for.
    /// Falls back to matching names, which differ in spacing ("VercelStatus" vs "Vercel Status").
    private static func owner(of app: AXUIElement, agentPid: pid_t, apps: [NSRunningApplication]) -> pid_t? {
        var pid: pid_t = 0
        if AXUIElementGetPid(app, &pid) == .success, pid != 0, pid != agentPid { return pid }
        func squash(_ s: String) -> String { s.lowercased().filter { !$0.isWhitespace } }
        let title = squash(AX.string(app, kAXTitleAttribute))
        guard !title.isEmpty else { return nil }
        return apps.first { squash($0.localizedName ?? "") == title }?.processIdentifier
    }
}
