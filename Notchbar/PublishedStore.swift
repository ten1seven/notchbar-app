import os
import AppKit
import CoreServices

/// Data an app or script has published for the notch panel. See PUBLISHING.md for the file format.
struct PublishedItem: Equatable {
    /// File name without extension; identifies the publisher.
    let name: String
    let bundleId: String?
    let title: String?
    let text: String
    let detail: String?
    /// Opened when the row is clicked, instead of clicking the app's menu bar item.
    let action: URL?
    /// 0...1, drawn as a bar. Nil when the publisher gave none.
    let progress: Double?
    /// A colour name ("orange") or "#RRGGBB" for the bar and glyph.
    let tint: String?
    /// Up to two buttons shown on the item's card.
    let buttons: [PublishedButton]
    /// A single-colour mark drawn in place of the app's icon.
    let glyph: Glyph?
    /// Asks to be shown beside the notch while the panel is closed.
    let live: Bool
    /// What to show there, when it isn't the item's own readout: a short text, a time, or both.
    let liveText: String?
    let liveClock: Clock?
    /// A time Notchbar counts to or from, in place of `text`.
    let clock: Clock?
    /// Something worth interrupting for, shown once.
    let alert: PublishedAlert?
    /// After this the item is ignored, so a publisher that died doesn't leave stale data on show.
    let expires: Date?
    /// Today's remaining events, from the Calendar widget. Its card is drawn as an agenda.
    var agenda: [CalendarEvent]? = nil
    /// The track, from the Now Playing widget. Its card is drawn with the cover.
    var media: MediaInfo? = nil
    /// What is due, from the Reminders widget. Its card is drawn as a checklist.
    var reminders: [ReminderEntry]? = nil
    /// What the publisher is up to, for Ohm. Not drawn in the notch.
    var activity: [PublishedActivity] = []
}

/// One thing a publisher is doing, or has just done. Ohm, the desktop pet, acts these out.
struct PublishedActivity: Equatable {
    enum State: String {
        /// Under way.
        case working
        /// Stopped until the user does something.
        case waiting
        /// Ended well, or badly. Each is acted out once per id, however long it stays in the file.
        case succeeded, failed
        /// Can't go on for now: a limit is used up.
        case blocked
        /// Something arrived. Acted out once per id.
        case news
        /// Goes on in the background for hours, and gives way to everything else.
        case ambient
    }

    /// Names this piece of work. It keeps its id from `working` to `succeeded` or `failed`.
    let id: String
    let state: State
    /// What sort of work, news or background, as one of Ohm's props. See `PetTool`, `PetNews` and `PetAmbience`.
    let kind: String?
    let title: String?
    /// How many others are pitching in.
    let helpers: Int
    /// Opened by a click on Ohm while it is acting this out.
    let url: URL?
}

/// A readout Notchbar keeps current itself, so a publisher needn't rewrite its file every second.
enum Clock: Equatable {
    /// `duration`, when given, is the whole countdown's length, for a progress bar.
    case countdown(to: Date, duration: TimeInterval?)
    case elapsed(since: Date)
}

/// A publisher's own mark: the one it shows in the menu bar, usually.
enum Glyph: Equatable {
    /// An SF Symbol name.
    case symbol(String)
    /// A template image: only its alpha is used, and it is drawn in the item's tint.
    case image(NSImage)
    /// Today's date as a small calendar tile, in full colour.
    case date
    /// A picture drawn as it is, with rounded corners: an album cover.
    case picture(NSImage)
}

/// A moment: one line, and up to two buttons, that Notchbar opens by itself to show.
struct PublishedAlert: Equatable {
    /// Names this occurrence. Notchbar shows each id once, however often the file is rewritten.
    let id: String
    let text: String
    /// A second, quieter line. Without it the item's own readout is used.
    let detail: String?
    let buttons: [PublishedButton]
    /// Stays until answered, for something that mustn't be missed.
    let sticky: Bool
}

struct PublishedButton: Identifiable, Equatable {
    var id: String { title }
    let title: String
    /// Nil on a moment's button that only closes it.
    let url: URL?
    /// An SF Symbol drawn in place of the title, for a control such as play or skip.
    var symbol: String? = nil
}

/// Watches `~/Library/Application Support/Notchbar/items/` for `*.json` files.
final class PublishedStore {
    static let directory = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Notchbar/items", isDirectory: true)

    /// Called on the main queue whenever the folder's contents change.
    var onChange: ([PublishedItem]) -> Void = { _ in }
    /// Why a file was ignored, for whoever is writing a publisher. Shows in Console under "published".
    private static let log = Logger(subsystem: "com.jeremyfields.Notchbar", category: "published")
    private var stream: FSEventStreamRef?
    /// Decoded icons by their base64 text. Reusing the image saves decoding it on every load, and
    /// lets an unchanged item compare equal to the one before it.
    private var icons: [String: NSImage] = [:]

    private struct File: Decodable {
        let bundleId: String?
        let title: String?
        let text: String
        let detail: String?
        let action: String?
        let progress: Double?
        let tint: String?
        let symbol: String?
        let icon: String?
        let live: Live?
        let endsAt: Double?
        let startedAt: Double?
        let duration: Double?
        let actions: [Button]?
        let alert: Alert?
        let activity: [Activity]?
        let ttl: Double?

        struct Activity: Decodable {
            let id: String
            let state: String
            let kind: String?
            let title: String?
            let helpers: Int?
            let url: String?
        }

        /// `true`, or an object saying what the spot beside the notch should read.
        struct Live: Decodable {
            var on = true
            var text: String?
            var endsAt: Double?
            var startedAt: Double?

            private enum Key: String, CodingKey { case text, endsAt, startedAt }

            init(from decoder: Decoder) throws {
                if let flag = try? decoder.singleValueContainer().decode(Bool.self) {
                    on = flag
                    return
                }
                let values = try decoder.container(keyedBy: Key.self)
                text = try values.decodeIfPresent(String.self, forKey: .text)
                endsAt = try values.decodeIfPresent(Double.self, forKey: .endsAt)
                startedAt = try values.decodeIfPresent(Double.self, forKey: .startedAt)
            }
        }

        struct Alert: Decodable {
            let id: String
            let text: String
            let detail: String?
            let sticky: Bool?
            let actions: [Button]?
        }

        struct Button: Decodable {
            let title: String
            let url: String?
        }
    }

    /// A publisher's own URL, e.g. `nordicconditions://open`. File URLs are refused: a status file
    /// has no business making a click open or run something on disk.
    private static func actionURL(_ string: String?) -> URL? {
        guard let string, let url = URL(string: string), let scheme = url.scheme?.lowercased(),
              scheme != "file", scheme != NowPlayingWidget.scheme, scheme != RemindersWidget.scheme else { return nil }
        return url
    }

    /// `symbol` if it names a real SF Symbol, else `icon` if it is a small base64 image. Anything
    /// else gives nil, and the app's own icon is used.
    private func glyph(symbol: String?, icon: String?, file: String) -> Glyph? {
        if let symbol {
            if NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil { return .symbol(symbol) }
            Self.log.warning("\(file, privacy: .public): no SF Symbol named \(symbol, privacy: .public)")
        }
        guard let icon else { return nil }
        if let image = icons[icon] { return .image(image) }
        // A menu bar glyph is a few hundred bytes. The cap keeps photos out.
        guard let data = Data(base64Encoded: icon), data.count <= 16 * 1024, let image = NSImage(data: data),
              image.size.width > 0, image.size.height > 0 else {
            Self.log.warning("\(file, privacy: .public): icon isn't a base64 image of 16 KB or less, ignored")
            return nil
        }
        image.isTemplate = true
        icons[icon] = image
        return .image(image)
    }

    init() {
        try? FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            let store = Unmanaged<PublishedStore>.fromOpaque(info).takeUnretainedValue()
            store.onChange(store.load())
        }
        let flags = UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)
        stream = FSEventStreamCreate(nil, callback, &context, [Self.directory.path] as CFArray,
                                     FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3, flags)
        if let stream {
            FSEventStreamSetDispatchQueue(stream, .main)
            FSEventStreamStart(stream)
        }
    }

    deinit {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }

    func load(from directory: URL = PublishedStore.directory) -> [PublishedItem] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        let urls = (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)) ?? []
        var items: [PublishedItem] = []
        // Keep only the icons still in use, so one that changes often doesn't pile up.
        defer {
            let used = Set(items.compactMap { item -> ObjectIdentifier? in
                if case .image(let image) = item.glyph { return ObjectIdentifier(image) }
                return nil
            })
            icons = icons.filter { used.contains(ObjectIdentifier($0.value)) }
        }
        for url in urls.filter({ $0.pathExtension == "json" }).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let values = try? url.resourceValues(forKeys: Set(keys))
            // These are one-line status files; anything large is a mistake.
            guard (values?.fileSize ?? 0) <= 64 * 1024 else {
                Self.log.warning("\(url.lastPathComponent, privacy: .public): larger than 64 KB, ignored")
                continue
            }
            do {
                let file = try JSONDecoder().decode(File.self, from: Data(contentsOf: url))
                let modified = values?.contentModificationDate ?? Date()
                items.append(PublishedItem(name: url.deletingPathExtension().lastPathComponent,
                                           bundleId: file.bundleId, title: file.title, text: file.text,
                                           detail: file.detail, action: Self.actionURL(file.action),
                                           progress: file.progress.map { min(max($0, 0), 1) }, tint: file.tint,
                                           buttons: (file.actions ?? []).prefix(2).compactMap { button in
                                               Self.actionURL(button.url).map { PublishedButton(title: button.title, url: $0) }
                                           },
                                           glyph: self.glyph(symbol: file.symbol, icon: file.icon,
                                                             file: url.lastPathComponent),
                                           live: file.live?.on ?? false,
                                           liveText: file.live?.text,
                                           liveClock: file.live?.endsAt.map {
                                               .countdown(to: Date(timeIntervalSince1970: $0), duration: nil)
                                           } ?? file.live?.startedAt.map { .elapsed(since: Date(timeIntervalSince1970: $0)) },
                                           clock: file.endsAt.map {
                                               .countdown(to: Date(timeIntervalSince1970: $0), duration: file.duration)
                                           } ?? file.startedAt.map { .elapsed(since: Date(timeIntervalSince1970: $0)) },
                                           alert: file.alert.flatMap { alert in
                                               alert.id.isEmpty || alert.text.isEmpty ? nil : PublishedAlert(
                                                   id: alert.id, text: alert.text, detail: alert.detail,
                                                   // A button with no url closes the moment; one whose url is refused is dropped.
                                                   buttons: (alert.actions ?? []).prefix(2).compactMap { button in
                                                       let url = Self.actionURL(button.url)
                                                       return button.url == nil || url != nil ? PublishedButton(title: button.title, url: url) : nil
                                                   },
                                                   sticky: alert.sticky ?? false)
                                           },
                                           expires: file.ttl.map { modified.addingTimeInterval($0) },
                                           activity: (file.activity ?? []).prefix(50).compactMap { entry in
                                               // A state from a newer version of the format is skipped, not an error.
                                               guard !entry.id.isEmpty, let state = PublishedActivity.State(rawValue: entry.state) else { return nil }
                                               return PublishedActivity(id: entry.id, state: state, kind: entry.kind, title: entry.title,
                                                                        helpers: max(entry.helpers ?? 0, 0), url: Self.actionURL(entry.url))
                                           }))
            } catch {
                Self.log.warning("\(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
        return items
    }
}
