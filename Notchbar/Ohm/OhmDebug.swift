import AppKit
import SwiftUI

/// - `--ohm-snapshot <folder>` draws everything Ohm does to `ohm-scenes.png` (and the other characters to
///   `volt-scenes.png` and so on), and the website's animated sprite sheets (`docs/img/ohm.png` and so on)
///   to `ohm.png` and so on, then quits.
/// - `--ohm` runs Ohm without the notch, next to an installed copy of Notchbar. Add `--items <folder>` to
///   follow published files from another folder.
@MainActor
enum OhmDebug {
    static func runIfRequested() -> Bool {
        let arguments = CommandLine.arguments
        if let flag = arguments.firstIndex(of: "--ohm-snapshot"), arguments.count > flag + 1 {
            snapshot(to: URL(fileURLWithPath: arguments[flag + 1], isDirectory: true))
            return true
        }
        guard PetSettings.runsAlone else { return false }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let store = PublishedStore()
        let folder = arguments.firstIndex(of: "--items").flatMap { arguments.count > $0 + 1 ? URL(fileURLWithPath: arguments[$0 + 1], isDirectory: true) : nil }
        func follow() { PetController.shared.follow(store.load(from: folder ?? PublishedStore.directory)) }
        follow()
        PetController.shared.setVisible(true)
        let poll = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in MainActor.assumeIsolated { follow() } }
        app.run()
        poll.invalidate()
        return true
    }

    private static func snapshot(to folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func pose(_ scene: PetScene) -> OhmPose {
            OhmPose(mood: scene.mood, helpers: 4, tool: scene.tool ?? .write, news: scene.news ?? .plain, coffee: scene.coffee, tracking: scene.tracking, age: 1.2)
        }
        // Everything, at a few moments, on light and dark.
        let frames = [3, 9, 14]
        for character in PetCharacter.allCases {
        var scenes = PetScene.all.map { (label: $0.label, pose: pose($0)) }
        scenes.append(("Big finish", OhmPose(mood: .celebrating, big: true, age: 1.3)))
        scenes.append(("Walking", OhmPose(mood: .idle, walking: 1)))
        scenes.append(("Poked", OhmPose(mood: .idle, sincePoke: 0.25)))
        scenes.append(("Working to music", OhmPose(mood: .working, sessions: 3, tool: .run, music: true)))
        scenes.append(("Just failed", OhmPose(mood: .failed, age: 0.3)))
        for index in scenes.indices { scenes[index].pose.character = character }
        let sheet = HStack(spacing: 0) {
            ForEach([false, true], id: \.self) { dark in
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(Ohm.size.width * CGFloat(frames.count) + 8)), count: 2), spacing: 8) {
                    ForEach(scenes.indices, id: \.self) { index in
                        VStack(spacing: 0) {
                            HStack(spacing: 0) {
                                ForEach(frames, id: \.self) { frame in
                                    if let image = Ohm.image(scenes[index].pose, frame: frame) {
                                        Image(decorative: image, scale: 1 / Ohm.pixel).interpolation(.none)
                                    }
                                }
                            }
                            Text(scenes[index].label).font(.system(size: 11)).foregroundStyle(dark ? .white : .black)
                        }
                    }
                }
                .padding(12)
                .background(dark ? Color(white: 0.13) : Color(white: 0.93))
            }
        }
        let renderer = ImageRenderer(content: sheet)
        renderer.scale = 1
        if let image = renderer.cgImage { write(image, to: folder.appendingPathComponent("\(character.rawValue)-scenes.png")) }
        }

        // The bubble that says what it's doing, over Ohm at work.
        let said = VStack(spacing: -6) {
            // As it looks with Ohm near the screen's right edge: pushed left, still pointing at the antenna.
            PetBubbleView(lines: [PetLine(what: "Building", detail: "Merged to main · hrc · GitHub Status"),
                                  PetLine(what: "Writing with 2 helpers", detail: "notchbar · Claude Usage"),
                                  PetLine(what: "Tracking time", detail: "Yield")],
                          hint: "Click to open", tailOffset: 90)
                .frame(width: PetBubbleView.widest)
                .offset(x: -90 + Ohm.antennaX - Ohm.size.width / 2)
            if let image = Ohm.image(OhmPose(mood: .working, tool: .build, tracking: true, age: 1.2), frame: 9) {
                Image(decorative: image, scale: 1 / Ohm.pixel).interpolation(.none)
            }
        }
        .padding(12)
        .padding(.leading, 180)
        .background(Color(white: 0.85))
        let bubble = ImageRenderer(content: said)
        bubble.scale = 2
        if let image = bubble.cgImage { write(image, to: folder.appendingPathComponent("ohm-bubble.png")) }

        // One row per scene, 24 frames (3 seconds) each. Starts at frame 1: frame 0 is a blink. Coffee starts
        // later, so its sip is in it.
        let labels = ["Writing", "Building", "Deploying", "Timing", "Working with Helpers", "Something Needs You", "Finished", "Something Failed",
                      "New Message", "Fresh Snow", "Dancing", "Limit Reached", "Tracking Time", "Having a Coffee", "Time's Up", "Asleep"]
        let rows = labels.compactMap { label in PetScene.all.first { $0.label == label } }
        let columns = 24, width = Int(Ohm.size.width / Ohm.pixel), height = Int(Ohm.size.height / Ohm.pixel)
        for character in PetCharacter.allCases {
            guard let context = CGContext(data: nil, width: columns * width, height: rows.count * height, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            for (row, scene) in rows.enumerated() {
                for column in 0..<columns {
                    var pose = pose(scene)
                    pose.character = character
                    pose.big = scene.mood == .celebrating
                    // Past the opening jolt or pop, which shouldn't repeat every loop. Confetti is the exception.
                    pose.age = Double(column) / Ohm.framesPerSecond + (scene.mood == .celebrating ? 0 : 1)
                    guard let image = Ohm.image(pose, frame: column + (scene.coffee ? 35 : 1)) else { continue }
                    context.draw(image, in: CGRect(x: column * width, y: (rows.count - 1 - row) * height, width: width, height: height))
                }
            }
            if let image = context.makeImage() { write(image, to: folder.appendingPathComponent("\(character.rawValue).png")) }
        }
    }

    private static func write(_ image: CGImage, to url: URL) {
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
    }
}
