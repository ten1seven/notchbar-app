// Puts the built-in display back on its full-height (notch) resolution and saves that for the
// current display arrangement. Run it in the arrangement that is wrong, e.g. with the laptop unplugged:
//
//   swift Spike/restore-notch-mode.swift
//
// Why this exists: "Say No to Notch" hides the notch by switching to a shorter display mode
// (1512x945 instead of 1512x982 on a 14" MacBook Pro). macOS remembers the mode per display
// arrangement, so the shorter mode outlives the app.

import AppKit

var count: UInt32 = 0
var ids = [CGDirectDisplayID](repeating: 0, count: 16)
CGGetActiveDisplayList(16, &ids, &count)
guard let id = ids.prefix(Int(count)).first(where: { CGDisplayIsBuiltin($0) != 0 }),
      let current = CGDisplayCopyDisplayMode(id) else {
    print("No built-in display is active.")
    exit(1)
}

let options = [kCGDisplayShowDuplicateLowResolutionModes: true] as CFDictionary
let modes = (CGDisplayCopyAllDisplayModes(id, options) as? [CGDisplayMode]) ?? []
// Same width and pixel density as now, but the tallest available: that is the mode including the notch strip.
let candidates = modes.filter {
    $0.width == current.width && $0.pixelWidth == current.pixelWidth && $0.isUsableForDesktopGUI()
}
guard let tallest = candidates.max(by: {
    ($0.height, $0.refreshRate) < ($1.height, $1.refreshRate)
}) else {
    print("No matching modes found.")
    exit(1)
}

print("Built-in display is at \(current.width)x\(current.height).")
guard tallest.height > current.height else {
    print("That is already the full-height mode for this width. Nothing to change.")
    exit(0)
}

var config: CGDisplayConfigRef?
guard CGBeginDisplayConfiguration(&config) == .success,
      CGConfigureDisplayWithDisplayMode(config, id, tallest, nil) == .success,
      CGCompleteDisplayConfiguration(config, .permanently) == .success else {
    print("Couldn't change the display mode.")
    exit(1)
}
print("Switched to \(tallest.width)x\(tallest.height) and saved it for this display arrangement.")
