// Spike: what can an ordinary app learn about what's playing?
//   swift Spike/nowplaying.swift [seconds to listen, default 20]
// 1. MediaRemote, the private system-wide source (restricted by Apple since macOS 15.4).
// 2. The broadcasts Music and Spotify post on every track or play/pause change.
import AppKit

setvbuf(stdout, nil, _IONBF, 0)
let listen = CommandLine.arguments.dropFirst().first.flatMap(Double.init) ?? 20

print("== Players running ==")
for (name, id) in [("Music", "com.apple.Music"), ("Spotify", "com.spotify.client"), ("Podcasts", "com.apple.podcasts")] {
    print("\(name): \(NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty ? "no" : "yes")")
}

print("\n== MediaRemote (system-wide, private) ==")
if let handle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW) {
    typealias GetInfo = @convention(c) (DispatchQueue, @escaping @convention(block) (CFDictionary?) -> Void) -> Void
    typealias GetPlaying = @convention(c) (DispatchQueue, @escaping @convention(block) (Bool) -> Void) -> Void
    typealias GetPID = @convention(c) (DispatchQueue, @escaping @convention(block) (Int32) -> Void) -> Void
    if let sym = dlsym(handle, "MRMediaRemoteGetNowPlayingInfo") {
        unsafeBitCast(sym, to: GetInfo.self)(.main) { info in
            let dict = (info as? [String: Any]) ?? [:]
            print("now playing info: \(dict.isEmpty ? "EMPTY (nothing playing, or access refused)" : "\(dict.count) keys")")
            for key in dict.keys.sorted() where !key.contains("ArtworkData") {
                print("  \(key.replacingOccurrences(of: "kMRMediaRemoteNowPlayingInfo", with: "")) = \(String(describing: dict[key]!).prefix(60))")
            }
            if let art = dict["kMRMediaRemoteNowPlayingInfoArtworkData"] as? Data { print("  ArtworkData = \(art.count) bytes") }
        }
    } else { print("MRMediaRemoteGetNowPlayingInfo: symbol missing") }
    if let sym = dlsym(handle, "MRMediaRemoteGetNowPlayingApplicationIsPlaying") {
        unsafeBitCast(sym, to: GetPlaying.self)(.main) { print("is playing: \($0)") }
    }
    if let sym = dlsym(handle, "MRMediaRemoteGetNowPlayingApplicationPID") {
        unsafeBitCast(sym, to: GetPID.self)(.main) { pid in
            print("now playing app pid: \(pid) \(NSRunningApplication(processIdentifier: pid)?.localizedName ?? "")")
        }
    }
} else { print("could not load the framework") }

print("\n== Broadcasts (listening \(Int(listen))s; change track or play/pause now) ==")
for name in ["com.apple.Music.playerInfo", "com.spotify.client.PlaybackStateChanged", "com.apple.iTunes.playerInfo"] {
    DistributedNotificationCenter.default().addObserver(forName: Notification.Name(name), object: nil, queue: .main) { note in
        let info = note.userInfo ?? [:]
        print("[\(name)] \(info.count) keys")
        for (key, value) in info.sorted(by: { "\($0.key)" < "\($1.key)" }) { print("  \(key) = \(String(describing: value).prefix(70))") }
    }
}
DispatchQueue.main.asyncAfter(deadline: .now() + listen) { print("done"); exit(0) }
RunLoop.main.run()
