import AppKit
import ApplicationServices

/// Temporary diagnostics: appends what Accessibility reports to ~/Library/Logs/Notchbar/layout.log
/// whenever it changes, so layout states can be compared after the fact.
enum DebugLog {
    private static var last: [String: String] = [:]
    private static let lock = NSLock()
    private static let url: URL = {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Notchbar")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("layout.log")
    }()

    static func describe(_ e: AXUIElement, depth: Int, max: Int, into out: inout [String]) {
        let f = AX.frame(e)
        let label = [AX.role(e), AX.string(e, kAXTitleAttribute), AX.string(e, kAXDescriptionAttribute),
                     AX.string(e, kAXIdentifierAttribute)].filter { !$0.isEmpty }.joined(separator: " | ")
        let fr = f.map { "x=\(Int($0.minX)) y=\(Int($0.minY)) w=\(Int($0.width))" } ?? "no frame"
        out.append(String(repeating: "  ", count: depth) + "\(label)  \(fr)")
        if AX.role(e) == "AXMenuBar", (f?.width ?? 0) > 1000 { return }
        guard depth < max else { return }
        for c in AX.children(e) { describe(c, depth: depth + 1, max: max, into: &out) }
    }

    /// Appends `lines` unless they repeat the previous entry on the same channel.
    static func record(_ lines: [String], channel: String = "layout") {
        let body = lines.joined(separator: "\n")
        lock.lock(); defer { lock.unlock() }
        guard body != last[channel] else { return }
        last[channel] = body
        let stamp = ISO8601DateFormatter().string(from: Date())
        let entry = "\n===== \(stamp) [\(channel)] =====\n\(body)\n"
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(entry.data(using: .utf8)!); try? h.close()
        } else {
            try? entry.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}
