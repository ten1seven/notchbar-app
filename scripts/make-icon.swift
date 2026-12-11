// Draws Notchbar's app icon and writes Notchbar/AppIcon.icns. Run from the project root:
//   swift scripts/make-icon.swift
import AppKit

let size: CGFloat = 1024
let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { _ in
    // The standard macOS icon tile: inset, with continuous corners.
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tilePath = NSBezierPath(roundedRect: tile, xRadius: 185, yRadius: 185)
    NSGradient(colors: [NSColor(red: 0.36, green: 0.52, blue: 0.68, alpha: 1),
                        NSColor(red: 0.16, green: 0.25, blue: 0.36, alpha: 1)])!.draw(in: tilePath, angle: 90)
    tilePath.addClip()
    // A menu bar strip, then the notch growing out to a popout, as one black shape.
    NSColor(white: 1, alpha: 0.16).setFill()
    CGRect(x: tile.minX, y: tile.minY, width: tile.width, height: 120).fill()
    NSColor.black.setFill()
    NSBezierPath(roundedRect: CGRect(x: 512 - 150, y: tile.minY - 60, width: 300, height: 190), xRadius: 44, yRadius: 44).fill()
    NSBezierPath(roundedRect: CGRect(x: 512 - 290, y: tile.minY + 110, width: 580, height: 250), xRadius: 64, yRadius: 64).fill()
    // Three chips in the popout.
    for (index, color) in [NSColor.systemOrange, NSColor.systemGreen, NSColor.systemCyan].enumerated() {
        color.setFill()
        NSBezierPath(roundedRect: CGRect(x: 512 - 230 + CGFloat(index) * 165, y: tile.minY + 185, width: 130, height: 100),
                     xRadius: 30, yRadius: 30).fill()
    }
    return true
}

let set = FileManager.default.temporaryDirectory.appendingPathComponent("Notchbar-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let pixels = points * scale
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: pixels, height: pixels)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    image.draw(in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
    NSGraphicsContext.restoreGraphicsState()
    let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
    try rep.representation(using: .png, properties: [:])!.write(to: set.appendingPathComponent(name))
}
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", set.path, "-o", "Notchbar/AppIcon.icns"]
try iconutil.run()
iconutil.waitUntilExit()
print(iconutil.terminationStatus == 0 ? "Wrote Notchbar/AppIcon.icns" : "iconutil failed")
