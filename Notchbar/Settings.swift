import AppKit
import ApplicationServices
import ServiceManagement
import SwiftUI

/// The settings window. Notchbar has no menu bar item or Dock icon, so it is reached from the open
/// panel's footer, or by opening the app again while it is running.
@MainActor
final class SettingsWindow {
    static let shared = SettingsWindow()
    private var window: NSWindow?

    func show() {
        if window == nil {
            let host = NSHostingView(rootView: SettingsView())
            let made = NSWindow(contentRect: CGRect(origin: .zero, size: host.fittingSize),
                                styleMask: [.titled, .closable], backing: .buffered, defer: false)
            made.title = "Notchbar Settings"
            made.isReleasedWhenClosed = false
            made.contentView = host
            made.center()
            window = made
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

private struct SettingsView: View {
    @AppStorage(NotchPanelController.followFocusKey) private var followFocus = true
    @State private var login = SMAppService.mainApp.status
    @State private var loginError: String?
    @State private var trusted = AXIsProcessTrusted()
    @ObservedObject private var updater = Updater.shared
    @ObservedObject private var calendar = CalendarWidget.shared
    @ObservedObject private var reminders = RemindersWidget.shared
    @ObservedObject private var battery = BatteryWidget.shared
    @ObservedObject private var messages = MessagesWidget.shared
    @ObservedObject private var nowPlaying = NowPlayingWidget.shared

    private var inApplications: Bool { Bundle.main.bundlePath.hasPrefix("/Applications/") }
    private var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }

    var body: some View {
        Form {
            Section {
                Toggle("Launch at login", isOn: Binding(get: { login == .enabled }, set: setLaunchAtLogin))
                if login == .requiresApproval {
                    note("Notchbar is waiting to be allowed under Login Items.")
                    Button("Open Login Items Settings") { SMAppService.openSystemSettingsLoginItems() }
                }
                if let loginError { note(loginError).foregroundStyle(.red) }
                if !inApplications {
                    note("This copy is running from outside the Applications folder. Launch at login starts this copy, so it stops working if the copy is moved or rebuilt elsewhere.")
                }
            }
            if NSScreen.screens.count > 1 || !followFocus {
                Section {
                    Toggle("Moments only when working on the notch display", isOn: $followFocus)
                    note("While the window you're using is on another display, Notchbar holds its moments back and apps show their own alerts.")
                }
            }
            Section("Widgets") {
                Toggle("Calendar", isOn: Binding(get: { calendar.isEnabled }, set: calendar.setEnabled))
                if calendar.isEnabled && !calendar.hasAccess && calendar.access != .notDetermined {
                    note("Notchbar isn't allowed to read your calendars.")
                    Button("Open Calendar Privacy Settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
                    }
                } else {
                    note("Your next event, how soon it starts beside the notch in its last 15 minutes, and a nudge with a Join button as it starts.")
                }
                Toggle("Reminders", isOn: Binding(get: { reminders.isEnabled }, set: reminders.setEnabled))
                if reminders.isEnabled && !reminders.hasAccess && reminders.access != .notDetermined {
                    note("Notchbar isn't allowed to read your reminders.")
                    Button("Open Reminders Privacy Settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders")!)
                    }
                } else {
                    note("What's due today or overdue, a ring to tick each one off, and a nudge when one comes due.")
                }
                Toggle("Messages", isOn: Binding(get: { messages.isEnabled }, set: messages.setEnabled))
                note("How many messages are unread, beside the notch, and a nudge every ten minutes while they stay unread. Only the number is read, never the messages.")
                if messages.isEnabled {
                    Toggle("Count without Messages open", isOn: Binding(get: { messages.readsDatabase }, set: messages.setReadsDatabase))
                    if messages.readsDatabase && messages.databaseAccess == false {
                        note("Notchbar needs Full Disk Access to read Messages' database. Allow it, then come back here.")
                        Button("Open Full Disk Access Settings") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
                        }
                    } else if messages.readsDatabase {
                        note("Counts unread messages in Messages' own database, so Messages can stay closed. Full Disk Access lets Notchbar read anything on this Mac; it only counts these.")
                    } else {
                        note("Off: Notchbar keeps Messages open in the background, hidden, and reads the badge on its Dock icon.")
                    }
                }
                Toggle("Battery", isOn: Binding(get: { battery.isEnabled }, set: battery.setEnabled))
                    .disabled(!battery.hasBattery)
                note(battery.hasBattery ? "The charge and time remaining, and a nudge when power is connected or the charge falls to 20% and 10%."
                                        : "This Mac has no battery.")
                Toggle("Now Playing", isOn: Binding(get: { nowPlaying.isEnabled }, set: nowPlaying.setEnabled))
                if nowPlaying.isEnabled && !nowPlaying.refused.isEmpty {
                    note("Notchbar isn't allowed to ask \(nowPlaying.refused.joined(separator: " or ")) for the cover and position, so it shows the track without them.")
                    Button("Open Automation Privacy Settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
                    }
                } else {
                    note("The track in Music or Spotify, with its cover and play, pause and skip. macOS asks once per player whether Notchbar may ask it for the cover.")
                }
            }
            Section("Accessibility") {
                LabeledContent("Reading the menu bar", value: trusted ? "Allowed" : "Not allowed")
                if !trusted {
                    note("Notchbar needs Accessibility to see which menu bar items are hidden and to open them.")
                    Button("Open Accessibility Settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                    }
                }
            }
            Section {
                LabeledContent("Version", value: version)
                if updater.isAvailable {
                    Button(updater.availableVersion.map { "Install Notchbar \($0)…" } ?? "Check for Updates…") {
                        updater.checkForUpdates()
                    }
                    note("Notchbar checks for a new version once a day.")
                }
                Button("Quit Notchbar") { NSApp.terminate(nil) }
            }
        }
        .formStyle(.grouped)
        .frame(width: 400)
        .fixedSize(horizontal: false, vertical: true)
        // Both can change in System Settings while this window is open.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            login = SMAppService.mainApp.status
            trusted = AXIsProcessTrusted()
            // Access granted in System Settings takes effect without a relaunch.
            if calendar.isEnabled && !calendar.hasAccess { calendar.start() }
            if reminders.isEnabled && !reminders.hasAccess { reminders.start() }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch {
            loginError = "Couldn't change it: \(error.localizedDescription)"
        }
        login = SMAppService.mainApp.status
    }
}
