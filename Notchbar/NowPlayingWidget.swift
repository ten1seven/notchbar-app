import AppKit

/// The built-in Now Playing widget: the track in Music or Spotify as a published item, made from
/// the broadcast each of them posts when a track or its play state changes. Off until switched on
/// in Settings.
///
/// The system-wide "now playing" source is closed to apps like this one, so other players and
/// browsers aren't covered, there is no artwork or position, and nothing is known at launch until
/// the player next changes.
@MainActor
final class NowPlayingWidget: ObservableObject {
    static let shared = NowPlayingWidget()
    nonisolated static let name = "now-playing"
    /// The scheme of the card's control buttons. The panel sends these here instead of opening them.
    nonisolated static let scheme = "notchbar-media"

    struct Player {
        let name: String
        let bundleId: String
        let notification: String
        let tint: String

        static let all = [
            Player(name: "Music", bundleId: "com.apple.Music", notification: "com.apple.Music.playerInfo", tint: "#FA586A"),
            Player(name: "Spotify", bundleId: "com.spotify.client", notification: "com.spotify.client.PlaybackStateChanged", tint: "#1ED760"),
        ]
    }

    struct Track {
        let player: Player
        var title: String
        var artist: String?
        var album: String?
        var playing: Bool
    }

    @Published private(set) var isEnabled = UserDefaults.standard.bool(forKey: "widget.nowPlaying")
    var onChange: ([PublishedItem]) -> Void = { _ in }

    private var track: Track?
    private var observers: [NSObjectProtocol] = []
    private var quitObserver: NSObjectProtocol?

    private init() {}

    func setEnabled(_ on: Bool) {
        isEnabled = on
        UserDefaults.standard.set(on, forKey: "widget.nowPlaying")
        start()
    }

    /// Begins listening if the widget is on. Safe to call again.
    func start() {
        stop()
        guard isEnabled else { onChange([]); return }
        for player in Player.all {
            observers.append(DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name(player.notification), object: nil, queue: .main) { [weak self] note in
                    // Read here: the dictionary isn't safe to carry across to the main actor.
                    let info = note.userInfo ?? [:]
                    let state = info["Player State"] as? String
                    let title = info["Name"] as? String, artist = info["Artist"] as? String, album = info["Album"] as? String
                    Task { @MainActor in self?.update(player, state: state, title: title, artist: artist, album: album) }
                })
        }
        quitObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
                Task { @MainActor in
                    guard let self, let track = self.track, track.player.bundleId == id else { return }
                    self.track = nil
                    self.onChange([])
                }
            }
        onChange(track.map { [Self.item(for: $0)] } ?? [])
    }

    private func stop() {
        observers.forEach(DistributedNotificationCenter.default().removeObserver)
        observers = []
        if let quitObserver { NSWorkspace.shared.notificationCenter.removeObserver(quitObserver) }
        quitObserver = nil
    }

    private func update(_ player: Player, state: String?, title: String?, artist: String?, album: String?) {
        let playing = state == "Playing"
        if state == "Stopped" || title == nil {
            // Only the player on show can clear it.
            guard track?.player.bundleId == player.bundleId else { return }
            track = nil
        } else if playing || track == nil || track?.player.bundleId == player.bundleId {
            // A pause in one player doesn't take the widget from another that is playing.
            track = Track(player: player, title: title ?? "", artist: artist.flatMap { $0.isEmpty ? nil : $0 },
                          album: album.flatMap { $0.isEmpty ? nil : $0 }, playing: playing)
        }
        onChange(track.map { [Self.item(for: $0)] } ?? [])
    }

    // MARK: - The item

    static func item(for track: Track) -> PublishedItem {
        func control(_ title: String, _ symbol: String, _ key: String) -> PublishedButton {
            PublishedButton(title: title, url: URL(string: "\(scheme)://\(key)"), symbol: symbol)
        }
        let short = track.title.count <= 26 ? track.title : track.title.prefix(25).trimmingCharacters(in: .whitespaces) + "…"
        return PublishedItem(
            name: name, bundleId: nil, title: track.player.name, text: short,
            detail: [track.artist, track.album].compactMap { $0 }.joined(separator: " · "),
            action: NSWorkspace.shared.urlForApplication(withBundleIdentifier: track.player.bundleId),
            progress: nil, tint: track.player.tint,
            buttons: [control("Previous", "backward.fill", "previous"),
                      track.playing ? control("Pause", "pause.fill", "playpause") : control("Play", "play.fill", "playpause"),
                      control("Next", "forward.fill", "next")],
            glyph: .symbol(track.playing ? "music.note" : "pause.fill"),
            // Beside the notch it is the glyph alone: a title there would crowd the menu bar.
            live: track.playing, liveText: "", liveClock: nil, clock: nil, alert: nil, expires: nil)
    }

    // MARK: - Controls

    /// Presses one of the keyboard's media keys, which the system sends to whichever app is playing.
    /// Needs the Accessibility access Notchbar already has. Returns false for a URL it doesn't know.
    @discardableResult
    static func perform(_ url: URL) -> Bool {
        // NX_KEYTYPE_PLAY, NX_KEYTYPE_NEXT and NX_KEYTYPE_PREVIOUS.
        let keys: [String: Int] = ["playpause": 16, "next": 17, "previous": 18]
        guard url.scheme == scheme, let key = url.host.flatMap({ keys[$0] }) else { return false }
        for down in [true, false] {
            let state = down ? 0xA : 0xB
            NSEvent.otherEvent(with: .systemDefined, location: .zero,
                               modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)),
                               timestamp: 0, windowNumber: 0, context: nil, subtype: 8,
                               data1: (key << 16) | (state << 8), data2: -1)?
                .cgEvent?.post(tap: .cghidEventTap)
        }
        return true
    }

    /// `--media-key playpause|next|previous` presses the key and quits, for testing the controls.
    static func runKeyIfRequested() -> Bool {
        let arguments = CommandLine.arguments
        guard let flag = arguments.firstIndex(of: "--media-key"), arguments.count > flag + 1,
              let url = URL(string: "\(scheme)://\(arguments[flag + 1])") else { return false }
        perform(url)
        // Give the event a moment to leave before the process does.
        Thread.sleep(forTimeInterval: 0.3)
        return true
    }
}
