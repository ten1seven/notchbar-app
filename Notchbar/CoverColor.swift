import AppKit

/// The colour a cover is "about": its most present vivid hue, lifted until it reads on black.
enum CoverColor {
    /// A `#RRGGBB` accent for the image, or nil when it is too grey to have one.
    static func accent(of image: NSImage) -> String? {
        let side = 24
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let context = CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .medium
        context.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))

        // Sort the pixels into twelve hues. A pixel counts for more the more colourful it is, so a
        // small bright figure can outweigh a large dull ground, and near-greys count for nothing.
        struct Bucket { var weight = 0.0, x = 0.0, y = 0.0, saturation = 0.0, brightness = 0.0 }
        var buckets = [Bucket](repeating: Bucket(), count: 12)
        var total = 0.0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let r = Double(pixels[i]) / 255, g = Double(pixels[i + 1]) / 255, b = Double(pixels[i + 2]) / 255
            let high = max(r, g, b), low = min(r, g, b), chroma = high - low
            guard high > 0.12, chroma > 0.08 else { continue }
            var hue: Double
            if high == r { hue = (g - b) / chroma } else if high == g { hue = 2 + (b - r) / chroma } else { hue = 4 + (r - g) / chroma }
            hue = (hue / 6).truncatingRemainder(dividingBy: 1)
            if hue < 0 { hue += 1 }
            let saturation = chroma / high
            let weight = saturation * saturation * (0.4 + 0.6 * high)
            let index = min(Int(hue * 12), 11)
            // Hues are averaged as points on a circle, so reds either side of 0 meet.
            buckets[index].weight += weight
            buckets[index].x += cos(hue * 2 * .pi) * weight
            buckets[index].y += sin(hue * 2 * .pi) * weight
            buckets[index].saturation += saturation * weight
            buckets[index].brightness += high * weight
            total += weight
        }
        // Under a few percent of the picture being colourful, it is a black and white cover.
        guard total > Double(side * side) * 0.015, let best = buckets.max(by: { $0.weight < $1.weight }), best.weight > 0 else { return nil }
        var hue = atan2(best.y, best.x) / (2 * .pi)
        if hue < 0 { hue += 1 }
        let saturation = min(max(best.saturation / best.weight, 0.5), 0.85)
        let brightness = max(best.brightness / best.weight, 0.9)
        let color = NSColor(hue: hue, saturation: saturation, brightness: brightness, alpha: 1).usingColorSpace(.sRGB) ?? .white
        return String(format: "#%02X%02X%02X", Int(color.redComponent * 255), Int(color.greenComponent * 255), Int(color.blueComponent * 255))
    }
}
