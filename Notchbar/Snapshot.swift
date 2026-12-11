import AppKit
import SwiftUI

/// `Notchbar --snapshot <folder>` draws the glance strip and the open grid, with the menu bar's
/// current contents, into PNG files and quits. For checking the design without watching the screen.
@MainActor
enum Snapshot {
    static func runIfRequested() -> Bool {
        let arguments = CommandLine.arguments
        guard let flag = arguments.firstIndex(of: "--snapshot"), arguments.count > flag + 1 else { return false }
        let folder = URL(fileURLWithPath: arguments[flag + 1], isDirectory: true)

        let model = DrawerModel()
        if let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }),
           let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea,
           let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID {
            let bounds = CGDisplayBounds(id)
            model.notchSize = CGSize(width: right.minX - left.maxX, height: screen.safeAreaInsets.top)
            model.snapshot = MenuBarLayout.read(notchScreen: bounds,
                                                notchRightX: bounds.minX + (right.minX - screen.frame.minX))
        }
        model.published = PublishedStore().load()

        for (mode, name) in [(PanelMode.glance, "glance"), (.open, "open")] {
            model.mode = mode
            let view = DrawerView(model: model)
                .background(Color(red: 0.2, green: 0.29, blue: 0.37))
                .transaction { $0.disablesAnimations = true }
            let host = NSHostingView(rootView: view)
            host.frame = CGRect(x: 0, y: 0, width: DrawerModel.panelWidth, height: DrawerModel.maxHeight)
            let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            // Long enough for the opening sequence to finish.
            RunLoop.current.run(until: Date().addingTimeInterval(1.2))
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?
                .write(to: folder.appendingPathComponent("\(name).png"))
        }
        // The shape alone at points along its way out, stacked, to check it in motion.
        let frames = VStack(spacing: 0) {
            ForEach([0.1, 0.2, 0.3, 0.45, 0.6, 0.8, 1], id: \.self) { step in
                NotchShape(notch: model.notchSize, bodyWidth: 630, bodyHeight: 48, progress: step).fill(.black)
                    .frame(width: DrawerModel.panelWidth, height: 96, alignment: .top)
            }
        }
        .background(Color(red: 0.2, green: 0.29, blue: 0.37))
        let renderer = ImageRenderer(content: frames)
        if let tiff = renderer.nsImage?.tiffRepresentation,
           let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try? png.write(to: folder.appendingPathComponent("frames.png"))
        }
        return true
    }
}
