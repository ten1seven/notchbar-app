import AppKit
import IOKit.ps
import os

/// The battery, reduced to what the widget shows. Separate from IOKit so the readout can be worked
/// out, and drawn in a snapshot, without one.
struct BatteryState: Equatable {
    /// 0 to 100.
    var percent: Int
    /// On mains power, whether or not it is still filling.
    var pluggedIn: Bool
    var charging: Bool
    /// Minutes until empty or full, when macOS has worked one out.
    var minutes: Int?
}

/// The built-in Battery widget: the charge as a published item, with a moment when power is
/// connected and when the charge runs low. Needs no permission. Off until switched on in Settings.
@MainActor
final class BatteryWidget: ObservableObject {
    static let shared = BatteryWidget()
    /// The published name. Alerts are muted, and remembered as seen, under it.
    nonisolated static let name = "battery"

    @Published private(set) var isEnabled = UserDefaults.standard.bool(forKey: "widget.battery")
    /// False on a Mac with no battery, where the widget has nothing to show.
    @Published private(set) var hasBattery = BatteryWidget.read() != nil
    /// Called with the widget's items (one, or none) whenever they change.
    var onChange: ([PublishedItem]) -> Void = { _ in }

    private var source: CFRunLoopSource?
    private var last: BatteryState?
    private var alert: PublishedAlert?

    private init() {}

    /// Begins publishing if the widget is on. Safe to call again.
    func start() {
        stop()
        guard isEnabled else { onChange([]); return }
        // macOS calls back whenever the charge, the power source or its estimate changes.
        let context = Unmanaged.passUnretained(self).toOpaque()
        source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let widget = Unmanaged<BatteryWidget>.fromOpaque(context).takeUnretainedValue()
            Task { @MainActor in widget.publish() }
        }, context)?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode) }
        publish()
    }

    private func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .defaultMode) }
        source = nil
        last = nil
        alert = nil
    }

    func setEnabled(_ on: Bool) {
        isEnabled = on
        UserDefaults.standard.set(on, forKey: "widget.battery")
        start()
    }

    private func publish() {
        guard let state = Self.read() else { hasBattery = false; onChange([]); return }
        hasBattery = true
        guard state != last else { return }
        // Only a change seen happening is announced, never the state found at launch.
        if let last, let text = Self.news(from: last, to: state) {
            alert = PublishedAlert(id: "\(text)-\(Int(Date().timeIntervalSince1970))", text: text,
                                   detail: Self.detail(for: state), buttons: [], sticky: false)
        }
        last = state
        onChange([Self.item(for: state, alert: alert)])
    }

    /// The internal battery's state, or nil on a Mac without one.
    static func read() -> BatteryState? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for entry in list {
            guard let d = IOPSGetPowerSourceDescription(info, entry)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = d[kIOPSCurrentCapacityKey] as? Int else { continue }
            let capacity = max(d[kIOPSMaxCapacityKey] as? Int ?? 100, 1)
            let plugged = d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
            let charging = d[kIOPSIsChargingKey] as? Bool ?? false
            let key = charging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey
            // -1, or 0 while it settles, means macOS is still working the estimate out.
            let minutes = (d[key] as? Int).flatMap { $0 > 0 ? $0 : nil }
            return BatteryState(percent: min(max(current * 100 / capacity, 0), 100), pluggedIn: plugged,
                                charging: charging, minutes: plugged && !charging ? nil : minutes)
        }
        return nil
    }

    // MARK: - The readout

    /// The charge levels, on battery, that are worth an interruption on the way down.
    static let warnings = [20, 10]

    /// What changed that is worth saying, if anything.
    static func news(from old: BatteryState, to new: BatteryState) -> String? {
        if new.pluggedIn != old.pluggedIn { return new.pluggedIn ? "Power connected" : nil }
        if !new.pluggedIn, let level = warnings.first(where: { old.percent > $0 && new.percent <= $0 }) {
            return "Battery at \(level)%"
        }
        return nil
    }

    private static func duration(_ minutes: Int) -> String {
        minutes < 60 ? "\(minutes)m" : minutes % 60 == 0 ? "\(minutes / 60)h" : "\(minutes / 60)h \(minutes % 60)m"
    }

    static func detail(for state: BatteryState) -> String {
        if state.charging { return state.minutes.map { "Charging · \(duration($0)) to full" } ?? "Charging" }
        if state.pluggedIn { return state.percent >= 100 ? "Charged" : "On power, not charging" }
        return state.minutes.map { "\(duration($0)) left" } ?? "On battery"
    }

    static func item(for state: BatteryState, alert: PublishedAlert? = nil) -> PublishedItem {
        let low = !state.pluggedIn && state.percent <= (warnings.first ?? 20)
        let level = state.percent > 87 ? 100 : state.percent > 62 ? 75 : state.percent > 37 ? 50 : state.percent > 12 ? 25 : 0
        return PublishedItem(name: name, bundleId: nil, title: "Battery", text: "\(state.percent)%",
                             detail: detail(for: state), action: URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension"),
                             progress: Double(state.percent) / 100, tint: low ? "red" : state.pluggedIn ? "green" : nil,
                             buttons: [], glyph: .symbol(state.pluggedIn ? "battery.100percent.bolt" : "battery.\(level)percent"),
                             live: false, liveText: nil, liveClock: nil, clock: nil, alert: alert, expires: nil)
    }
}
