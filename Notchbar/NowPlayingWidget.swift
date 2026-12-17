import AppKit
import os

/// What the Now Playing card draws beyond a plain readout: the cover, and where the track has got to.
struct MediaInfo: Equatable {
    var title: String
    var artist: String?
    var album: String?
    var playing: Bool
    var artwork: NSImage? { didSet { accent = artwork.flatMap(CoverColor.accent) } }
    /// The cover's own colour, which the widget dresses itself in. Nil without a cover, or with a
    /// grey one.
    private(set) var accent: String?
    /// Seconds into the track at `positionAt`, and the track's length. Nil until the player has
    /// been asked.
    var position: Double?
    var positionAt = Date()
    var duration: Double?

    /// 0...1 through the track, counted on from the last known position while it plays.
    func progress(at now: Date) -> Double? {
        guard let position, let duration, duration > 0 else { return nil }
        let elapsed = position + (playing ? now.timeIntervalSince(positionAt) : 0)
        return min(max(elapsed / duration, 0), 1)
    }
}

/// The built-in Now Playing widget: the track in Music or Spotify as a published item. Off until
/// switched on in Settings.
///
/// Each player posts a broadcast when its track or play state changes, which needs no permission
/// and says what is playing. The cover and the position come from asking the player itself, with
/// Automation, which macOS prompts for once per player; refused, the widget goes without them.
///
/// The system-wide "now playing" source is closed to apps like this one, so other players and
/// browsers aren't covered.
@MainActor
final class NowPlayingWidget: ObservableObject {
    static let shared = NowPlayingWidget()
    nonisolated static let name = "now-playing"
    /// The scheme of the card's control buttons. The panel sends these here instead of opening them.
    nonisolated static let scheme = "notchbar-media"

    struct Player: Equatable {
        let name: String
        let bundleId: String
        let notification: String
        let tint: String

        static let all = [
            Player(name: "Music", bundleId: "com.apple.Music", notification: "com.apple.Music.playerInfo", tint: "#FA586A"),
            Player(name: "Spotify", bundleId: "com.spotify.client", notification: "com.spotify.client.PlaybackStateChanged", tint: "#1ED760"),
        ]

        var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).isEmpty }
    }

    struct Track {
        let player: Player
        var info: MediaInfo
    }

    @Published private(set) var isEnabled = UserDefaults.standard.bool(forKey: "widget.nowPlaying")
    /// Players that refused Automation, by name. Settings says so; the widget carries on without art.
    @Published private(set) var refused: [String] = []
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
                    Task { @MainActor in self?.heard(player, state: state, title: title, artist: artist, album: album) }
                })
            // A player already open is asked now, so the widget needn't wait for its next change.
            if player.isRunning { ask(player) }
        }
        quitObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
                Task { @MainActor in
                    guard let self, let track = self.track, track.player.bundleId == id else { return }
                    self.track = nil
                    self.publish()
                }
            }
        publish()
    }

    private func stop() {
        observers.forEach(DistributedNotificationCenter.default().removeObserver)
        observers = []
        if let quitObserver { NSWorkspace.shared.notificationCenter.removeObserver(quitObserver) }
        quitObserver = nil
    }

    private func publish() { onChange(track.map { [Self.item(for: $0)] } ?? []) }

    /// A broadcast: what is playing, straight away. The cover and position follow from `ask`.
    private func heard(_ player: Player, state: String?, title: String?, artist: String?, album: String?) {
        let playing = state == "Playing"
        if state == "Stopped" || title == nil {
            // Only the player on show can clear it.
            guard track?.player == player else { return }
            track = nil
        } else if playing || track == nil || track?.player == player {
            // A pause in one player doesn't take the widget from another that is playing.
            let album = album.flatMap { $0.isEmpty ? nil : $0 }
            // The cover is kept across tracks of one album, so it doesn't blink out between them.
            let kept = track.flatMap { $0.player == player && $0.info.album == album ? $0.info.artwork : nil }
            track = Track(player: player, info: MediaInfo(title: title ?? "", artist: artist.flatMap { $0.isEmpty ? nil : $0 },
                                                          album: album, playing: playing, artwork: kept))
            ask(player)
        }
        publish()
    }

    // MARK: - Asking the player

    /// One at a time, and off the main thread: the first question waits on the permission prompt.
    private nonisolated static let scripts = DispatchQueue(label: "com.jeremyfields.Notchbar.now-playing")

    private enum Answer {
        case track(MediaInfo)
        case nothing
        case refused
    }

    private func ask(_ player: Player) {
        Self.scripts.async {
            let answer = Self.answer(from: player)
            DispatchQueue.main.async { MainActor.assumeIsolated { self.took(answer, from: player) } }
        }
    }

    private static let log = Logger(subsystem: "com.jeremyfields.Notchbar", category: "now-playing")

    private func took(_ answer: Answer, from player: Player) {
        guard isEnabled else { return }
        switch answer {
        case .refused: Self.log.info("\(player.name, privacy: .public): Automation refused")
        case .nothing: Self.log.info("\(player.name, privacy: .public): nothing playing")
        case .track(let info):
            Self.log.info("\(player.name, privacy: .public): cover \(info.artwork == nil ? "none" : "yes", privacy: .public), position \(info.position ?? -1, format: .fixed(precision: 0)) of \(info.duration ?? -1, format: .fixed(precision: 0))s, playing \(info.playing)")
        }
        switch answer {
        case .refused:
            if !refused.contains(player.name) { refused.append(player.name) }
        case .nothing:
            refused.removeAll { $0 == player.name }
        case .track(let info):
            refused.removeAll { $0 == player.name }
            // As with a broadcast: a paused player doesn't displace one that is playing.
            guard info.playing || track == nil || track?.player == player else { return }
            track = Track(player: player, info: info)
            publish()
        }
    }

    /// Each returns title, artist, album, whether it is playing, position and length in seconds,
    /// and the cover: Music gives the image's bytes, Spotify a link to it.
    private nonisolated static func source(for player: Player) -> String {
        player.bundleId == "com.spotify.client" ? """
            tell application id "com.spotify.client"
                if player state is stopped then return ""
                set t to current track
                return {name of t, artist of t, album of t, (player state is playing), player position, (duration of t) / 1000, artwork url of t}
            end tell
            """ : """
            tell application id "com.apple.Music"
                if player state is stopped then return ""
                set t to current track
                set art to ""
                try
                    set art to raw data of artwork 1 of t
                end try
                return {name of t, artist of t, album of t, (player state is playing), player position, duration of t, art}
            end tell
            """
    }

    private nonisolated static func answer(from player: Player) -> Answer {
        // `tell` would launch a player that isn't open.
        guard player.isRunning else { return .nothing }
        var error: NSDictionary?
        let result = NSAppleScript(source: source(for: player))?.executeAndReturnError(&error)
        if let error {
            // -1743: the user said no to Automation. -1744: they haven't answered and can't be asked.
            let code = error[NSAppleScript.errorNumber] as? Int
            return code == -1743 || code == -1744 ? .refused : .nothing
        }
        guard let result, result.numberOfItems >= 7, let title = result.atIndex(1)?.stringValue else { return .nothing }
        func text(_ index: Int) -> String? { result.atIndex(index)?.stringValue.flatMap { $0.isEmpty ? nil : $0 } }
        var info = MediaInfo(title: title, artist: text(2), album: text(3), playing: result.atIndex(4)?.booleanValue ?? false)
        info.position = result.atIndex(5)?.doubleValue
        info.duration = result.atIndex(6)?.doubleValue
        if let cover = result.atIndex(7) {
            if let link = cover.stringValue, let url = URL(string: link), url.scheme == "https" {
                // Spotify's cover is on its image server, where its own app fetches it too.
                info.artwork = (try? Data(contentsOf: url)).flatMap(thumbnail)
            } else if cover.data.count > 64 {
                info.artwork = thumbnail(cover.data)
            }
        }
        return .track(info)
    }

    /// Covers arrive at full size. The widget shows them at 76pt at most.
    private nonisolated static func thumbnail(_ data: Data) -> NSImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 240,
                kCGImageSourceCreateThumbnailWithTransform: true,
              ] as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }

    // MARK: - The item

    static func item(for track: Track) -> PublishedItem {
        func control(_ title: String, _ symbol: String, _ key: String) -> PublishedButton {
            PublishedButton(title: title, url: URL(string: "\(scheme)://\(key)"), symbol: symbol)
        }
        let info = track.info
        let short = info.title.count <= 26 ? info.title : info.title.prefix(25).trimmingCharacters(in: .whitespaces) + "…"
        return PublishedItem(
            name: name, bundleId: nil, title: track.player.name, text: short,
            detail: [info.artist, info.album].compactMap { $0 }.joined(separator: " · "),
            action: NSWorkspace.shared.urlForApplication(withBundleIdentifier: track.player.bundleId),
            progress: nil, tint: info.accent ?? track.player.tint,
            buttons: [control("Previous", "backward.fill", "previous"),
                      info.playing ? control("Pause", "pause.fill", "playpause") : control("Play", "play.fill", "playpause"),
                      control("Next", "forward.fill", "next")],
            glyph: info.artwork.map { .picture($0) } ?? .symbol(info.playing ? "music.note" : "pause.fill"),
            // Beside the notch it is the cover or glyph alone: a title there would crowd the menu bar.
            live: info.playing, liveText: "", liveClock: nil, clock: nil, alert: nil, expires: nil,
            media: info)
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
