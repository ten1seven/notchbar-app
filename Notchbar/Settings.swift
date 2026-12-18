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
            // The window sets the height, and the form scrolls inside it when it needs more.
            host.sizingOptions = []
            let made = NSWindow(contentRect: CGRect(x: 0, y: 0, width: SettingsView.width, height: 400),
                                styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            made.contentMinSize = CGSize(width: SettingsView.width, height: 300)
            made.contentMaxSize = CGSize(width: SettingsView.width, height: .greatestFiniteMagnitude)
            made.title = "Notchbar Settings"
            made.isReleasedWhenClosed = false
            made.contentView = host
            window = made
        }
        if let window, !window.isVisible {
            // As tall as its contents, or as the screen it opens on allows.
            if let screen = NSScreen.main {
                let chrome = window.frame.height - window.contentLayoutRect.height
                window.setContentSize(CGSize(width: SettingsView.width,
                                             height: Self.height(on: screen.visibleFrame.height - chrome)))
            }
            window.center()
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    /// The form's full height, held to what is available with a little space around the window.
    static func height(on available: CGFloat) -> CGFloat { min(naturalHeight, available - 40) }
    static var naturalHeight: CGFloat {
        NSHostingView(rootView: SettingsView().fixedSize(horizontal: false, vertical: true)).fittingSize.height
    }

    /// For snapshot mode: the window's contents at the height they get on a screen with this much room.
    static func preview(available: CGFloat) -> NSView {
        let host = NSHostingView(rootView: SettingsView())
        host.sizingOptions = []
        host.frame = CGRect(x: 0, y: 0, width: SettingsView.width, height: height(on: available))
        return host
    }
}

private struct SettingsView: View {
    static let width: CGFloat = 420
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
                    toggle("Moments only when working on the notch display", $followFocus,
                           "While the window you're using is on another display, Notchbar holds its moments back and apps show their own alerts.")
                }
            }
            Section("Widgets") {
                let calendarBlocked = calendar.isEnabled && !calendar.hasAccess && calendar.access != .notDetermined
                toggle("Calendar", Binding(get: { calendar.isEnabled }, set: calendar.setEnabled),
                       calendarBlocked ? "Notchbar isn't allowed to read your calendars."
                       : "Your next event, how soon it starts beside the notch in its last 15 minutes, and a nudge with a Join button as it starts.")
                if calendarBlocked {
                    Button("Open Calendar Privacy Settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
                    }
                }
                let remindersBlocked = reminders.isEnabled && !reminders.hasAccess && reminders.access != .notDetermined
                toggle("Reminders", Binding(get: { reminders.isEnabled }, set: reminders.setEnabled),
                       remindersBlocked ? "Notchbar isn't allowed to read your reminders."
                       : "What's due today or overdue, a ring to tick each one off, and a nudge when one comes due.")
                if remindersBlocked {
                    Button("Open Reminders Privacy Settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders")!)
                    }
                }
                toggle("Messages", Binding(get: { messages.isEnabled }, set: messages.setEnabled),
                       "How many messages are unread, beside the notch, and a nudge every ten minutes while they stay unread. Only the number is read, never the messages.")
                if messages.isEnabled {
                    let messagesBlocked = messages.readsDatabase && messages.databaseAccess == false
                    toggle("Count without Messages open", Binding(get: { messages.readsDatabase }, set: messages.setReadsDatabase),
                           messagesBlocked ? "Notchbar needs Full Disk Access to read Messages' database. Allow it, then come back here."
                           : messages.readsDatabase ? "Counts unread messages in Messages' own database, so Messages can stay closed. Full Disk Access lets Notchbar read anything on this Mac; it only counts these."
                           : "Off: Notchbar keeps Messages open in the background, hidden, and reads the badge on its Dock icon.")
                    if messagesBlocked {
                        Button("Open Full Disk Access Settings") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
                        }
                    }
                }
                toggle("Battery", Binding(get: { battery.isEnabled }, set: battery.setEnabled),
                       battery.hasBattery ? "The charge and time remaining, and a nudge when power is connected or the charge falls to 20% and 10%."
                                          : "This Mac has no battery.")
                    .disabled(!battery.hasBattery)
                let nowPlayingBlocked = nowPlaying.isEnabled && !nowPlaying.refused.isEmpty
                toggle("Now Playing", Binding(get: { nowPlaying.isEnabled }, set: nowPlaying.setEnabled),
                       nowPlayingBlocked ? "Notchbar isn't allowed to ask \(nowPlaying.refused.joined(separator: " or ")) for the cover and position, so it shows the track without them."
                       : "The track in Music or Spotify, with its cover and play, pause and skip. macOS asks once per player whether Notchbar may ask it for the cover.")
                if nowPlayingBlocked {
                    Button("Open Automation Privacy Settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
                    }
                }
            }
            Section("Desktop Pet") {
                @Bindable var ohm = PetSettings.shared
                toggle("Show \(ohm.character.name) on the desktop", $ohm.isOn,
                       "A little pixel character that acts out what your apps are up to: builds, deploys, messages, music. It needs no looking after. Drag it anywhere; right-click to choose which apps it reacts to.")
                Picker(selection: $ohm.character) {
                    ForEach(PetCharacter.allCases) { Text($0.name).tag($0) }
                } label: {
                    Text("Character")
                    Text("\(ohm.character.name) is \(ohm.character.blurb). They all act out the same things.")
                }
                .disabled(!ohm.isOn)
                LabeledContent {
                    HStack {
                        Button(PetZoneStore.shared.zone == nil ? "Set a Zone…" : "Change…") { PetZoneEditor.shared.begin() }
                        if PetZoneStore.shared.zone != nil { Button("Clear") { PetZoneStore.shared.clear() } }
                    }
                } label: {
                    Text("Zone")
                    Text("\(PetZoneStore.shared.summary) A zone keeps it to one part of a display.")
                }
                .disabled(!ohm.isOn)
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
        .frame(width: Self.width)
        // Both can change in System Settings while this window is open.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            login = SMAppService.mainApp.status
            trusted = AXIsProcessTrusted()
            // Access granted in System Settings takes effect without a relaunch.
            if calendar.isEnabled && !calendar.hasAccess { calendar.start() }
            if reminders.isEnabled && !reminders.hasAccess { reminders.start() }
        }
    }

    /// A switch with its explanation as the same row's second line.
    private func toggle(_ title: String, _ isOn: Binding<Bool>, _ text: String) -> some View {
        Toggle(isOn: isOn) {
            Text(title)
            Text(text)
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
