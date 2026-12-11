import os
import Foundation
import CoreServices

/// Data an app or script has published for the notch panel. See PUBLISHING.md for the file format.
struct PublishedItem {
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
    /// After this the item is ignored, so a publisher that died doesn't leave stale data on show.
    let expires: Date?
}

struct PublishedButton: Identifiable {
    var id: String { title }
    let title: String
    let url: URL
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

    private struct File: Decodable {
        let bundleId: String?
        let title: String?
        let text: String
        let detail: String?
        let action: String?
        let progress: Double?
        let tint: String?
        let actions: [Button]?
        let ttl: Double?

        struct Button: Decodable {
            let title: String
            let url: String
        }
    }

    /// A publisher's own URL, e.g. `nordicconditions://open`. File URLs are refused: a status file
    /// has no business making a click open or run something on disk.
    private static func actionURL(_ string: String?) -> URL? {
        guard let string, let url = URL(string: string), let scheme = url.scheme?.lowercased(),
              scheme != "file" else { return nil }
        return url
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

    func load() -> [PublishedItem] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        let urls = (try? fm.contentsOfDirectory(at: Self.directory, includingPropertiesForKeys: keys)) ?? []
        var items: [PublishedItem] = []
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
                                           expires: file.ttl.map { modified.addingTimeInterval($0) }))
            } catch {
                Self.log.warning("\(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
        return items
    }
}
