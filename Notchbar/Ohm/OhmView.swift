import AppKit
import Observation
import SwiftUI

/// Everything one frame of Ohm depends on.
struct OhmPose {
    var mood: PetMood
    var helpers = 0
    var sessions = 1
    var tool = PetTool.write
    var news = PetNews.plain
    /// Headphones on while it works.
    var music = false
    /// A cup in hand, while it has a hand free.
    var coffee = false
    /// A stopwatch beside it.
    var tracking = false
    var big = false
    /// -1 or 1 while walking, 0 standing.
    var walking = 0
    /// Seconds since a click, for the hop.
    var sincePoke: Double = 99
    /// Seconds in this mood.
    var age: Double = 10
    /// Whose body it is. The face, props and moods are the same for all of them.
    var character = PetCharacter.ohm
}

/// A small pixel canvas. Coordinates can be negative: the art was drawn on a 40×38 grid, and the margin
/// around it holds helpers, hops and confetti.
private struct Sprite {
    static let width = 64, height = 48, marginX = 12, marginY = 8
    /// 0xRRGGBB, or nil where it's see-through.
    var pixels = [UInt32?](repeating: nil, count: width * height)

    subscript(x: Int, y: Int) -> UInt32? {
        get {
            let column = x + Self.marginX, row = y + Self.marginY
            guard column >= 0, column < Self.width, row >= 0, row < Self.height else { return nil }
            return pixels[row * Self.width + column]
        }
        set {
            let column = x + Self.marginX, row = y + Self.marginY
            guard column >= 0, column < Self.width, row >= 0, row < Self.height else { return }
            pixels[row * Self.width + column] = newValue
        }
    }

    static var xs: Range<Int> { -marginX..<(width - marginX) }
    static var ys: Range<Int> { -marginY..<(height - marginY) }

    mutating func rect(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ color: UInt32) {
        for row in y..<(y + h) { for column in x..<(x + w) { self[column, row] = color } }
    }

    mutating func dots(_ color: UInt32, _ points: [(Int, Int)]) {
        for (x, y) in points { self[x, y] = color }
    }

    /// A one-pixel line, stepped along whichever way is longer.
    mutating func line(from start: (Int, Int), to end: (Int, Int), _ color: UInt32) {
        let steps = max(abs(end.0 - start.0), abs(end.1 - start.1), 1)
        for step in 0...steps {
            let x = start.0 + Int((Double((end.0 - start.0) * step) / Double(steps)).rounded())
            let y = start.1 + Int((Double((end.1 - start.1) * step) / Double(steps)).rounded())
            self[x, y] = color
        }
    }

    mutating func outline(_ color: UInt32) {
        let shape = self
        for y in Self.ys {
            for x in Self.xs where shape[x, y] == nil
                && (shape[x + 1, y] != nil || shape[x - 1, y] != nil || shape[x, y + 1] != nil || shape[x, y - 1] != nil) {
                self[x, y] = color
            }
        }
    }

    /// The whole picture moved sideways, for a shake or a sway.
    func shifted(_ dx: Int) -> Sprite {
        guard dx != 0 else { return self }
        var moved = Sprite()
        for y in Self.ys { for x in Self.xs { moved[x + dx, y] = self[x, y] } }
        return moved
    }

    mutating func add(_ other: Sprite) {
        for index in pixels.indices { if let color = other.pixels[index] { pixels[index] = color } }
    }

    /// One image pixel per sprite pixel; scaled up when it's drawn.
    func image() -> CGImage? {
        var bytes = [UInt8](repeating: 0, count: pixels.count * 4)
        for (index, pixel) in pixels.enumerated() {
            guard let color = pixel else { continue }
            bytes[index * 4] = UInt8(color >> 16 & 0xFF)
            bytes[index * 4 + 1] = UInt8(color >> 8 & 0xFF)
            bytes[index * 4 + 2] = UInt8(color & 0xFF)
            bytes[index * 4 + 3] = 255
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: Self.width, height: Self.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: Self.width * 4,
                       space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}

/// Ohm: a cream pocket radio with a face on its screen. The screen says what's going on, the grille lights
/// one bar per thing being worked on, and the antenna blinks while anything runs. Pixel art drawn in code,
/// stepped a few frames a second.
enum Ohm {
    /// Points per pixel: a whole number, so it's crisp on every display.
    static let pixel: CGFloat = 2
    static let size = CGSize(width: CGFloat(Sprite.width) * pixel, height: CGFloat(Sprite.height) * pixel)
    /// Where the feet stand, in view coordinates (y down).
    static let ground = CGFloat(Sprite.marginY + 37) * pixel
    /// The part that takes clicks.
    static let body = CGRect(x: 30, y: 18, width: 68, height: 74)
    static let framesPerSecond = 8.0
    /// The middle of the antenna, in view coordinates: what a speech bubble points at.
    static let antennaX = CGFloat(25 + Sprite.marginX) * pixel + pixel / 2

    private static let ink: UInt32 = 0x1E2234, shell: UInt32 = 0xE8DCBE, shade: UInt32 = 0xB8A88E, shine: UInt32 = 0xFAF4E0
    private static let steel: UInt32 = 0x626A84, glass: UInt32 = 0x243E46, darkGlass: UInt32 = 0x1C2C34
    private static let mint: UInt32 = 0x80F0B0, faint: UInt32 = 0x54807A, gold: UInt32 = 0xFAC44E, red: UInt32 = 0xDE5454
    private static let pink: UInt32 = 0xEC8492, sky: UInt32 = 0x84B4E8, lilac: UInt32 = 0xB49AE0, sleepy: UInt32 = 0x96A0C4
    private static let smoke: UInt32 = 0x9AA0B4, snow: UInt32 = 0xF4F8FF, leaf: UInt32 = 0x2FA873, brew: UInt32 = 0x7A4A32, alarmGlass: UInt32 = 0x4A2430

    private enum Eyes { case open, wide, working, shut, joy, crossed, none }

    static func draw(_ pose: OhmPose, at t: Double, in context: GraphicsContext) {
        guard let image = sprite(pose, frame: Int(t * framesPerSecond)).image() else { return }
        context.withCGContext { cg in
            cg.interpolationQuality = .none
            // The view's y runs down, an image's runs up.
            cg.translateBy(x: 0, y: size.height)
            cg.scaleBy(x: 1, y: -1)
            cg.draw(image, in: CGRect(origin: .zero, size: size))
        }
    }

    /// One frame at one image pixel per sprite pixel, for the desktop and the website's sprite sheet.
    static func image(_ pose: OhmPose, frame: Int) -> CGImage? { sprite(pose, frame: frame).image() }

    private static func sprite(_ pose: OhmPose, frame: Int) -> Sprite {
        var art = acted(pose, frame: frame)
        // After any shake or sway, which it takes no part in. Helpers stand in its place.
        if pose.tracking, pose.walking == 0, pose.mood != .helpers { stopwatch(&art, frame: frame) }
        return art
    }

    private static func acted(_ pose: OhmPose, frame: Int) -> Sprite {
        let blink = frame % 34 == 0
        let poked = pose.sincePoke < 0.7
        let hop = pose.sincePoke < 0.5 ? Int((5 * sin(pose.sincePoke / 0.5 * .pi)).rounded()) : 0
        // More going on, quicker blinking.
        let beat = pose.sessions >= 3 ? 1 : pose.sessions == 2 ? 2 : 3
        let pulse = (frame / beat) % 2 == 1
        var art = Sprite()

        if pose.walking != 0 {
            let step = (frame / 2) % 2
            radio(&art, pose.character, dy: -step, leftArm: step, rightArm: 1 - step, feet: step == 0 ? (1, 0) : (0, 1))
            face(&art, blink ? .shut : .open, dy: -step, look: pose.walking)
            if pose.coffee { cup(&art, dy: -step, frame: frame) }
            if pose.tracking { stopwatch(&art, frame: frame, carried: true, dy: -step) }
            return art
        }
        switch pose.mood {
        case .idle:
            let glance = [0, 0, 0, 1, 1, 0, 0, -1][(frame / 12) % 8]
            // A sip every ten seconds or so.
            let sip = pose.coffee && !poked && (40..<56).contains(frame % 80)
            radio(&art, pose.character, dy: -hop, leftArm: poked ? -6 : 0, rightArm: sip ? -3 : poked && !pose.coffee ? -6 : 0)
            face(&art, poked ? .joy : sip || blink ? .shut : .open, dy: -hop, look: sip ? 0 : glance)
            if pose.coffee { cup(&art, dy: -hop, frame: frame, sip: sip) }
        case .working, .helpers:
            radio(&art, pose.character, dy: -hop, tip: pulse ? red : gold, leftArm: pulse ? -1 : 0, rightArm: pulse ? 0 : -1, lights: max(pose.sessions, 1))
            face(&art, poked ? .joy : blink ? .shut : .working, dy: -hop)
            if !poked { readout(&art, tool: pose.tool, dy: -hop, frame: frame) }
            if pose.music { headphones(&art, dy: -hop) }
            if pulse { waves(&art, dy: -hop) }
            // Helpers stand where these would go.
            if pose.mood == .working {
                if pose.tool == .deploy { rocket(&art, frame: frame) }
                if pose.tool == .timer { hourglass(&art, frame: frame) }
                if pose.coffee, pose.tool != .deploy, pose.tool != .timer { cup(&art, dy: -hop + (pulse ? 0 : -1), frame: frame) }
            }
            if pose.mood == .helpers { helpers(&art, count: pose.helpers, frame: frame) }
        case .asking:
            let wave = (frame / 2) % 2 == 0
            radio(&art, pose.character, dy: -hop, tip: wave ? gold : red, rightArm: wave ? -8 : -6)
            art.dots(gold, [(17, 17), (18, 16), (19, 16), (20, 16), (21, 16), (22, 17), (22, 18), (21, 19), (20, 20), (19, 21), (19, 22),
                            (18, 17), (21, 17), (21, 18), (20, 19), (20, 21), (20, 22), (19, 24), (20, 24), (19, 25), (20, 25)].map { ($0.0, $0.1 - hop) })
            if wave { waves(&art, dy: -hop) }
        case .celebrating:
            let bounce = [0, 2, 4, 5, 4, 2][frame % 6]
            let dy = -(pose.big ? bounce : (bounce + 1) / 2)
            radio(&art, pose.character, dy: dy, leftArm: -7 + frame % 2, rightArm: -6 - frame % 2)
            face(&art, .joy, dy: dy)
            confetti(&art, big: pose.big, age: pose.age)
        case .failed:
            let blinkRed = (frame / 2) % 2 == 0
            // Hands to its head, a jolt, then smoke from the antenna.
            radio(&art, pose.character, dy: -hop, tip: blinkRed ? red : steel, antenna: 2, leftArm: -7, rightArm: -7,
                  lights: blinkRed ? 4 : 0, light: red, screen: alarmGlass)
            face(&art, .crossed, dy: -hop, color: pink)
            puffs(&art, frame: frame)
            if pose.age < 1 { return art.shifted(frame % 2 == 0 ? -1 : 1) }
        case .news:
            let wave = (frame / 2) % 2 == 0
            switch pose.news {
            case .snow:
                radio(&art, pose.character, dy: -hop, leftArm: wave ? -5 : -4, rightArm: wave ? -4 : -5)
                face(&art, .joy, dy: -hop)
                beanie(&art, dy: -hop)
                flakes(&art, frame: frame)
            case .alarm:
                // The whole radio rings.
                let ring = frame % 8 < 5
                radio(&art, pose.character, dy: -hop, tip: ring && wave ? red : gold, leftArm: ring ? (wave ? -7 : -5) : -2, rightArm: ring ? (wave ? -5 : -7) : -2)
                face(&art, .wide, dy: -hop)
                if ring { art = art.shifted(wave ? -1 : 1) }
                bubble(&art, .alarm, frame: frame, age: pose.age)
            case .plain, .message, .power:
                radio(&art, pose.character, dy: -hop, tip: wave ? red : gold, leftArm: 0, rightArm: -6)
                face(&art, blink ? .shut : pose.news == .plain ? .wide : .joy, dy: -hop)
                bubble(&art, pose.news, frame: frame, age: pose.age)
            }
        case .dancing:
            // A slow groove: one arm up, then the other, tapping a foot. It stays in place, so it doesn't pull the eye.
            let beat = (frame / 8) % 4
            radio(&art, pose.character, dy: -hop, tip: beat % 2 == 0 ? pink : mint, leftArm: beat < 2 ? -6 : 0, rightArm: beat < 2 ? 0 : -6,
                  feet: beat % 2 == 0 ? (1, 0) : (0, 1), lights: [2, 4, 3, 1][(frame / 8) % 4])
            face(&art, .joy, dy: -hop)
            headphones(&art, dy: -hop)
            notes(&art, frame: frame / 2)
        case .spent:
            radio(&art, pose.character, dy: -hop, tip: steel, antenna: 5, leftArm: 2, rightArm: 2, screen: darkGlass)
            // A flat battery, its last sliver blinking.
            art.rect(14, 18 - hop, 11, 6, faint)
            art.rect(15, 19 - hop, 9, 4, darkGlass)
            art.rect(25, 20 - hop, 1, 2, faint)
            if (frame / 4) % 2 == 0 { art.rect(16, 20 - hop, 2, 2, red) }
        case .asleep:
            let breath = (frame / 12) % 2
            radio(&art, pose.character, dy: -hop, antenna: 4 + breath, leftArm: 1 + breath, rightArm: 1 + breath, screen: darkGlass)
            face(&art, .shut, dy: -hop, color: faint)
            let drift = (frame / 4) % 4
            letterZ(&art, 33, 9 - drift)
            if drift > 0 { letterZ(&art, 39, 4 - drift) }
        }
        return art
    }

    // MARK: Parts

    /// Draws one part with its own outline, so parts in front stay separate from those behind.
    private static func part(_ art: inout Sprite, _ draw: (inout Sprite) -> Void) {
        var piece = Sprite()
        draw(&piece)
        piece.outline(ink)
        art.add(piece)
    }

    /// Everything but the face, for whichever character is out. Arms and the antenna take offsets, positive being lower.
    /// Every body keeps the screen in the same place, and something to blink at the top near x 25, where a
    /// speech bubble points.
    private static func radio(_ art: inout Sprite, _ character: PetCharacter, dy: Int, tip: UInt32 = gold, antenna: Int = 0,
                              leftArm: Int = 0, rightArm: Int = 0, feet: (Int, Int) = (0, 0), lights: Int = 0, light: UInt32 = leaf,
                              screen: UInt32 = glass) {
        switch character {
        case .ohm:
            pocketRadio(&art, dy: dy, tip: tip, antenna: antenna, leftArm: leftArm, rightArm: rightArm, feet: feet, lights: lights, light: light)
        case .volt:
            television(&art, dy: dy, tip: tip, antenna: antenna, leftArm: leftArm, rightArm: rightArm, feet: feet, lights: lights, light: light)
        case .amp:
            alarmClock(&art, dy: dy, tip: tip, antenna: antenna, leftArm: leftArm, rightArm: rightArm, feet: feet, lights: lights, light: light)
        }
        art.rect(12, 15 + dy, 16, 12, screen)
        art.rect(11, 16 + dy, 18, 10, screen)
    }

    /// Ohm: a cream pocket radio with one antenna. The grille doubles as a count of what's being worked on.
    private static func pocketRadio(_ art: inout Sprite, dy: Int, tip: UInt32, antenna: Int, leftArm: Int, rightArm: Int,
                                    feet: (Int, Int), lights: Int, light: UInt32) {
        part(&art) { $0.rect(14, 34 + dy - feet.0, 3, 2, steel) }
        part(&art) { $0.rect(23, 34 + dy - feet.1, 3, 2, steel) }
        part(&art) { $0.rect(5, 22 + dy + leftArm, 3, 7, steel) }
        part(&art) { $0.rect(32, 22 + dy + rightArm, 3, 7, steel) }
        part(&art) {
            $0.rect(25, 5 + dy + antenna, 1, 9 - antenna, shade)
            $0.rect(24, 3 + dy + antenna, 3, 3, tip)
        }
        part(&art) {
            for row in 0..<22 {
                let inset = row == 0 || row == 21 ? 2 : row == 1 || row == 20 ? 1 : 0
                $0.rect(9 + inset, 12 + row + dy, 22 - inset * 2, 1, row == 0 ? shine : row >= 20 ? shade : shell)
            }
        }
        for bar in 0..<4 { art.rect(12 + bar * 2, 29 + dy, 1, 3, bar < lights ? light : shade) }
        art.rect(25, 29 + dy, 3, 3, red)
    }

    private static let wood: UInt32 = 0xC98B5A, darkWood: UInt32 = 0x9A6540, paleWood: UInt32 = 0xE3AE7E, bezel: UInt32 = 0xF2E6C8
    private static let enamel: UInt32 = 0x8FB3E8, darkEnamel: UInt32 = 0x5F82C0, paleEnamel: UInt32 = 0xC4DAF8

    /// Volt: a wood-cased television on splayed legs, with rabbit ears. The right ear's tip blinks; the lamps
    /// under the screen count what's being worked on, beside two knobs.
    private static func television(_ art: inout Sprite, dy: Int, tip: UInt32, antenna: Int, leftArm: Int, rightArm: Int,
                                   feet: (Int, Int), lights: Int, light: UInt32) {
        part(&art) {
            $0.rect(12, 34 + dy - feet.0, 2, 2, steel)
            $0.rect(11, 35 + dy - feet.0, 1, 1, steel)
        }
        part(&art) {
            $0.rect(26, 34 + dy - feet.1, 2, 2, steel)
            $0.rect(28, 35 + dy - feet.1, 1, 1, steel)
        }
        part(&art) { $0.rect(3, 22 + dy + leftArm, 3, 7, steel) }
        part(&art) { $0.rect(34, 22 + dy + rightArm, 3, 7, steel) }
        // Ears droop as the antenna offset grows.
        let top = 4 + dy + min(antenna, 5)
        part(&art) {
            $0.line(from: (18, 10 + dy), to: (14, top + 1), steel)
            $0.line(from: (21, 10 + dy), to: (25, top + 1), steel)
            $0.rect(13, top - 1, 2, 2, steel)
            $0.rect(24, top - 1, 3, 3, tip)
            $0.rect(17, 10 + dy, 6, 2, darkWood)
        }
        part(&art) {
            for row in 0..<22 {
                let inset = [3, 1, 1][safe: row] ?? [3, 1, 1][safe: 21 - row] ?? 0
                $0.rect(7 + inset, 12 + row + dy, 26 - inset * 2, 1, row == 0 ? paleWood : row >= 20 ? darkWood : wood)
            }
        }
        art.rect(10, 14 + dy, 20, 14, bezel)
        art.rect(9, 15 + dy, 22, 12, bezel)
        for lamp in 0..<4 { art.rect(11 + lamp * 3, 30 + dy, 2, 1, lamp < lights ? light : darkWood) }
        art.rect(24, 29 + dy, 2, 2, bezel)
        art.rect(28, 29 + dy, 2, 2, red)
        // Wood grain.
        art.dots(darkWood, [(8, 20), (8, 21), (31, 24), (31, 25), (16, 32), (17, 32), (22, 32)].map { ($0.0, $0.1 + dy) })
    }

    /// Amp: a round blue alarm clock with two bells. The knob on the right bell blinks; the dots under the
    /// screen count what's being worked on.
    private static func alarmClock(_ art: inout Sprite, dy: Int, tip: UInt32, antenna: Int, leftArm: Int, rightArm: Int,
                                   feet: (Int, Int), lights: Int, light: UInt32) {
        part(&art) {
            $0.rect(12, 34 + dy - feet.0, 3, 1, gold)
            $0.rect(11, 35 + dy - feet.0, 2, 1, gold)
        }
        part(&art) {
            $0.rect(25, 34 + dy - feet.1, 3, 1, gold)
            $0.rect(27, 35 + dy - feet.1, 2, 1, gold)
        }
        part(&art) { $0.rect(4, 22 + dy + leftArm, 3, 7, steel) }
        part(&art) { $0.rect(33, 22 + dy + rightArm, 3, 7, steel) }
        // The bells, and the knobs on top: the right one blinks, and sinks as the antenna offset grows.
        let knob = min(antenna, 3)
        part(&art) {
            for (x, rows) in [(11, [(1, 4), (0, 6), (0, 6), (0, 6)]), (23, [(1, 4), (0, 6), (0, 6), (0, 6)])] {
                for (row, span) in rows.enumerated() { $0.rect(x + span.0, 7 + row + dy, span.1, 1, gold) }
            }
        }
        part(&art) { $0.rect(13, 5 + dy, 2, 2, steel) }
        part(&art) { $0.rect(24, 3 + dy + knob, 3, 3, tip) }
        part(&art) {
            for row in 0..<23 {
                let insets = [4, 2, 1, 1]
                let inset = insets[safe: row] ?? insets[safe: 22 - row] ?? 0
                $0.rect(8 + inset, 11 + row + dy, 24 - inset * 2, 1, row == 0 ? paleEnamel : row >= 21 ? darkEnamel : enamel)
            }
        }
        // A rim round the screen, like a clock face's.
        art.rect(11, 14 + dy, 18, 14, paleEnamel)
        art.rect(10, 15 + dy, 20, 12, paleEnamel)
        for dot in 0..<4 { art.rect(14 + dot * 3, 30 + dy, 2, 2, dot < lights ? light : darkEnamel) }
    }

    private static func face(_ art: inout Sprite, _ eyes: Eyes, dy: Int, look: Int = 0, color: UInt32 = mint) {
        for x in [15 + look, 23 + look] {
            switch eyes {
            case .open: art.rect(x, 19 + dy, 2, 3, color)
            case .working: art.rect(x, 17 + dy, 2, 2, color)
            case .shut: art.rect(x - 1, 20 + dy, 4, 1, color)
            case .joy: art.dots(color, [(x - 1, 20 + dy), (x, 19 + dy), (x + 1, 19 + dy), (x + 2, 20 + dy)])
            case .wide: art.rect(x - 1, 18 + dy, 3, 4, color); art[x - 1, 18 + dy] = snow
            case .crossed:
                art.dots(color, [(x - 1, 18 + dy), (x + 1, 18 + dy), (x, 19 + dy), (x - 1, 20 + dy), (x + 1, 20 + dy)])
            case .none: break
            }
        }
        switch eyes {
        case .open: art.rect(19 + look, 22 + dy, 2, 1, color)
        case .joy:
            art.rect(18, 22 + dy, 4, 1, color)
            art.rect(19, 23 + dy, 2, 1, pink)
        case .wide: art.rect(19, 23 + dy, 2, 2, color)
        // A wobbly frown.
        case .crossed: art.dots(color, [(17, 24 + dy), (18, 23 + dy), (19, 23 + dy), (20, 23 + dy), (21, 23 + dy), (22, 24 + dy)])
        default: break
        }
    }

    /// What the step looks like on the lower half of the screen.
    private static func readout(_ art: inout Sprite, tool: PetTool, dy: Int, frame: Int) {
        switch tool {
        case .write:
            // Two lines being typed, then cleared.
            let typed = frame % 26
            art.rect(13, 22 + dy, min(typed, 13) + 1, 1, mint)
            if typed > 13 { art.rect(13, 24 + dy, typed - 13, 1, mint) }
            let end = typed > 13 ? (13 + typed - 13, 24) : (14 + typed, 22)
            art.rect(min(end.0, 27), end.1 + dy, 1, 1, gold)
        case .read:
            // Lines of text with a scanning beam.
            for (line, length) in [14, 10, 12].enumerated() { art.rect(13, 21 + line * 2 + dy, length, 1, faint) }
            let beam = 13 + [0, 2, 4, 6, 8, 10, 12, 10, 8, 6, 4, 2][frame % 12]
            art.rect(beam, 20 + dy, 2, 6, gold)
        case .run:
            // A prompt, and level bars while something runs.
            art.dots(gold, [(13, 21 + dy), (14, 22 + dy), (15, 23 + dy), (14, 24 + dy), (13, 25 + dy)])
            for bar in 0..<5 {
                let height = 1 + (frame * 3 + bar * 7 + frame * bar) % 5
                art.rect(18 + bar * 2, 26 + dy - height, 1, height, mint)
            }
        case .build:
            // A wall going up, a brick every three frames, each dropping into place.
            let laid = (frame / 3) % 8, falling = frame % 3
            for brick in 0...laid {
                let row = brick / 4, x = 13 + (brick % 4) * 4 - row
                let y = 24 - row * 3 - (brick == laid ? (2 - falling) : 0)
                art.rect(max(x, 12), y + dy, x < 12 ? 2 : 3, 2, [gold, pink][(brick + row) % 2])
            }
        case .deploy:
            // Chevrons streaming up.
            for row in 20...26 {
                for dx in -4...4 where (row - abs(dx) + frame / 2 + 8) % 4 == 0 { art[(dx < 0 ? 19 : 20) + dx, row + dy] = row < 22 ? faint : mint }
            }
        case .timer:
            // A bar running down, with a tick for every quarter.
            let left = 14 - (frame % 24) * 14 / 24
            art.rect(13, 22 + dy, 14, 2, faint)
            art.rect(13, 22 + dy, max(left, 1), 2, gold)
            for tick in 0..<4 { art[13 + tick * 4 + (tick == 3 ? 1 : 0), 25 + dy] = mint }
        }
    }

    private static func waves(_ art: inout Sprite, dy: Int) {
        art.dots(gold, [(29, 3), (30, 4), (29, 5), (21, 3), (20, 4), (21, 5), (32, 1), (33, 2), (34, 4), (33, 6), (32, 7),
                        (18, 1), (17, 2), (16, 4), (17, 6), (18, 7)].map { ($0.0, $0.1 + dy) })
    }

    /// Up to four tiny radios, one per subagent.
    private static func helpers(_ art: inout Sprite, count: Int, frame: Int) {
        let spots: [(Int, UInt32)] = [(-4, sky), (39, pink), (-11, gold), (46, lilac)]
        for (index, spot) in spots.prefix(max(0, count)).enumerated() {
            let up = (frame / 2 + index) % 2
            let x = spot.0, y = 30 - up
            part(&art) {
                $0.rect(x + 3, y - 3, 1, 3, shade)
                $0.rect(x, y, 5, 6, spot.1)
            }
            art.rect(x + 3, y - 3, 1, 1, up == 1 ? red : gold)
            art.rect(x, y + 1, 5, 3, glass)
            art.dots(mint, [(x + 1, y + 2), (x + 3, y + 2)])
        }
    }

    // MARK: Props

    /// A mug held out by its handle, or at Ohm's mouth for a sip. The handle is always on the hand's side.
    private static func cup(_ art: inout Sprite, dy: Int, frame: Int, sip: Bool = false) {
        let x = sip ? 17 : 39, y = (sip ? 22 : 21) + dy
        let handle = sip ? x + 6 : x - 2
        part(&art) {
            $0.rect(x, y, 6, 6, snow)
            $0.rect(handle, y + 1, 2, 1, snow)
            $0.rect(sip ? handle + 1 : handle, y + 2, 1, 2, snow)
            $0.rect(handle, y + 4, 2, 1, snow)
        }
        art.rect(x, y, 6, 1, brew)
        art.rect(x, y + 3, 6, 1, pink)
        // The hand through the handle: reaching across for a sip, or just out to the side.
        if sip { part(&art) { $0.rect(handle + 1, y + 1, 10, 3, steel) } } else { part(&art) { $0.rect(33, y + 1, 5, 3, steel) } }
        guard !sip else { return }
        // Steam, curling.
        let curl = (frame / 4) % 2
        for (dx, rise) in [(1, 0), (4, 1)] {
            for step in 0..<3 { art[x + dx + (step + curl + rise) % 2, y - 3 - step - rise] = step == 2 ? sleepy : snow }
        }
    }

    /// Climbs past Ohm's right side and off the top, every three seconds.
    private static func rocket(_ art: inout Sprite, frame: Int) {
        let t = frame % 24
        // Rumbles on the ground, then goes.
        let y = t < 6 ? 28 : 28 - (t - 5) * (t - 5) / 5
        let x = 40 + (t < 6 ? t % 2 : 0)
        guard y > -20 else { return }
        part(&art) {
            $0.rect(x + 2, y - 2, 1, 1, red)
            $0.rect(x + 1, y - 1, 3, 1, red)
            $0.rect(x, y, 5, 5, snow)
            $0.rect(x - 1, y + 4, 1, 3, red)
            $0.rect(x + 5, y + 4, 1, 3, red)
            $0.rect(x + 1, y + 5, 3, 1, steel)
        }
        art.rect(x + 2, y + 1, 1, 2, sky)
        let flame = t < 2 ? 0 : t < 6 ? 2 : 3 + t % 2
        for row in 0..<flame { art.rect(x + (row < 2 ? 1 : 2), y + 7 + row, row < 2 ? 3 : 1, 1, row == 0 ? gold : red) }
        // Dust where it stood.
        if (3..<12).contains(t) {
            let spread = min(t - 2, 6)
            for dx in [-spread, spread + 1] { art.rect(42 + dx, 36 - t % 2, 2, 1, smoke) }
        }
    }

    /// Runs for two seconds, then turns over.
    private static func hourglass(_ art: inout Sprite, frame: Int) {
        let t = frame % 24, x = 39, y = 25
        if t >= 21 {
            // On its side, half way round.
            part(&art) {
                $0.rect(x - 1, y + 2, 1, 7, gold)
                $0.rect(x + 9, y + 2, 1, 7, gold)
                $0.rect(x, y + 3, 3, 5, sky)
                $0.rect(x + 3, y + 5, 3, 1, sky)
                $0.rect(x + 6, y + 3, 3, 5, sky)
            }
            art.rect(x + 6, y + 5, 3, 3, gold)
            return
        }
        part(&art) {
            $0.rect(x, y, 9, 1, gold)
            $0.rect(x, y + 10, 9, 1, gold)
            for row in 0..<9 {
                let inset = [1, 1, 2, 3, 4, 3, 2, 1, 1][row]
                $0.rect(x + inset, y + 1 + row, 9 - inset * 2, 1, sky)
            }
        }
        // Four rows of sand, moving from the top to the bottom.
        let fallen = t / 5
        let widths = [7, 7, 5, 3]
        for row in fallen..<4 { art.rect(x + (9 - widths[row]) / 2, y + 1 + row, widths[row], 1, pink) }
        for row in 0..<fallen { art.rect(x + (9 - widths[row]) / 2, y + 9 - row, widths[row], 1, pink) }
        art[x + 4, y + 5 + t % 4] = pink
    }

    /// Stands on the ground to Ohm's left, the hand going round once every eight seconds. Ohm carries it
    /// on a walk.
    private static func stopwatch(_ art: inout Sprite, frame: Int, carried: Bool = false, dy: Int = 0) {
        let x = -3, y = carried ? 24 + dy : 31
        if carried { part(&art) { $0.rect(2, y - 1, 5, 3, steel) } }
        part(&art) {
            $0.rect(x - 1, y - 7, 3, 1, red)
            $0.rect(x, y - 6, 1, 1, gold)
            $0.rect(x - 1, y - 5, 3, 1, gold)
            for (row, width) in [(-4, 5), (-3, 7), (-2, 9), (-1, 9), (0, 9), (1, 9), (2, 9), (3, 7), (4, 5)] { $0.rect(x - width / 2, y + row, width, 1, gold) }
        }
        for (row, width) in [(-3, 5), (-2, 7), (-1, 7), (0, 7), (1, 7), (2, 7), (3, 5)] { art.rect(x - width / 2, y + row, width, 1, snow) }
        // A mark at each quarter.
        art.dots(sleepy, [(x, y - 3), (x + 3, y), (x, y + 3), (x - 3, y)])
        let hand = [(0, -1), (1, -1), (1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0), (-1, -1)][(frame / 8) % 8]
        art[x, y] = ink
        art[x + hand.0, y + hand.1] = ink
        art[x + hand.0 * 2, y + hand.1 * 2] = red
    }

    private static func puffs(_ art: inout Sprite, frame: Int) {
        for puff in 0..<3 {
            let t = (frame + puff * 5) % 15
            let x = 25 + [0, 1, 2, 2, 1][t / 3] + puff, y = 4 - t * 4 / 5, size = 1 + t / 5
            for row in 0..<size { for column in 0..<size where art[x + column, y + row] == nil { art[x + column, y + row] = t > 11 ? steel : smoke } }
        }
    }

    /// A speech bubble by Ohm's raised hand, with what the news is.
    private static func bubble(_ art: inout Sprite, _ news: PetNews, frame: Int, age: Double) {
        let bob = (frame / 4) % 2, x = 35, y = 1 - bob
        // Pops open: a speck first.
        guard age > 0.2 else { return part(&art) { $0.rect(x + 3, y + 6, 4, 4, snow) } }
        part(&art) {
            $0.rect(x + 1, y, 13, 12, snow)
            $0.rect(x, y + 1, 15, 10, snow)
            $0.rect(x + 1, y + 12, 3, 1, snow)
            $0.rect(x, y + 13, 2, 1, snow)
        }
        switch news {
        case .plain, .snow:
            art.rect(x + 6, y + 2, 3, 5, red)
            art.rect(x + 6, y + 8, 3, 2, red)
        case .message:
            art.rect(x + 2, y + 2, 11, 8, sky)
            art.dots(ink, [(2, 2), (3, 3), (4, 4), (5, 5), (6, 6), (7, 6), (8, 6), (9, 5), (10, 4), (11, 3), (12, 2)].map { (x + $0.0, y + $0.1) })
            // The seal, blinking like an unread badge.
            if (frame / 3) % 2 == 0 { art.rect(x + 10, y + 1, 3, 3, red) }
        case .alarm:
            let tilt = frame % 2
            art.dots(red, [(3 + tilt, 2), (4 + tilt, 1), (10 - tilt, 1), (11 - tilt, 2)].map { (x + $0.0, y + $0.1) })
            art.rect(x + 4, y + 3, 7, 7, red)
            art.rect(x + 5, y + 2, 5, 9, red)
            art.rect(x + 5, y + 4, 5, 5, snow)
            art.rect(x + 7, y + 4, 1, 3, ink)
            art.rect(x + 7, y + 6, 2, 1, ink)
        case .power:
            let color = (frame / 2) % 3 == 0 ? leaf : 0xE8A020
            for (row, span) in [(8, 3), (7, 3), (6, 3), (5, 6), (6, 5), (7, 3), (6, 3), (5, 3), (5, 2)].enumerated() {
                art.rect(x + span.0, y + 1 + row, span.1, 1, color)
            }
        }
    }

    private static func headphones(_ art: inout Sprite, dy: Int) {
        part(&art) {
            $0.rect(12, 8 + dy, 16, 2, lilac)
            $0.rect(9, 9 + dy, 4, 2, lilac)
            $0.rect(27, 9 + dy, 4, 2, lilac)
            $0.rect(7, 10 + dy, 2, 5, lilac)
            $0.rect(31, 10 + dy, 2, 5, lilac)
        }
        for x in [5, 31] { part(&art) { $0.rect(x, 14 + dy, 4, 8, pink) } }
        art.rect(6, 15 + dy, 1, 6, shine)
        art.rect(33, 15 + dy, 1, 6, shine)
    }

    /// Notes drifting up either side.
    private static func notes(_ art: inout Sprite, frame: Int) {
        for (index, start) in [(0, 0), (1, 12), (2, 18), (3, 6)] {
            let t = (frame + start) % 24
            let x = [38, -9, 45, -5][index] + [0, 1, 1, 0][(t / 3) % 4], y = 22 - t
            let color = [gold, sky, pink, mint][index]
            part(&art) {
                $0.rect(x, y + 4, 2, 2, color)
                $0.rect(x + 2, y, 1, 6, color)
                $0.rect(x + 3, y + (index % 2), 1, 2, color)
            }
        }
    }

    private static func beanie(_ art: inout Sprite, dy: Int) {
        part(&art) {
            $0.rect(13, 5 + dy, 14, 2, red)
            $0.rect(11, 7 + dy, 18, 4, red)
        }
        for x in stride(from: 12, to: 28, by: 4) { art.rect(x, 8 + dy, 2, 2, snow) }
        part(&art) { $0.rect(9, 11 + dy, 22, 3, snow) }
        for x in stride(from: 11, to: 31, by: 3) { art.rect(x, 12 + dy, 1, 2, sleepy) }
        part(&art) { $0.rect(17, 1 + dy, 5, 4, snow) }
    }

    /// Falling all round, and settled at Ohm's feet.
    private static func flakes(_ art: inout Sprite, frame: Int) {
        for index in 0..<18 {
            let y = (index * 17 + frame * 2) % 48 - 8
            let x = (index * 29 + (frame / 4 + index) % 3) % 62 - 11
            if art[x, y] == nil { art[x, y] = index % 3 == 0 ? sky : snow }
            if index % 4 == 0 { for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] where art[x + dx, y + dy] == nil { art[x + dx, y + dy] = snow } }
        }
        for x in -2..<44 where art[x, 37] == nil { art[x, 37] = x % 5 == 0 ? sky : snow }
        for x in 2..<38 where art[x, 36] == nil && x % 7 != 0 { art[x, 36] = snow }
    }

    private static func letterZ(_ art: inout Sprite, _ x: Int, _ y: Int) {
        art.dots(sleepy, [(x, y), (x + 1, y), (x + 2, y), (x + 3, y), (x + 2, y + 1), (x + 1, y + 2), (x, y + 3), (x + 1, y + 3), (x + 2, y + 3), (x + 3, y + 3)])
    }

    private static func confetti(_ art: inout Sprite, big: Bool, age: Double) {
        let colors = [pink, gold, mint, sky]
        for index in 0..<(big ? 28 : 14) {
            let x = (index * 23 + index * index * 5) % 62 - 12
            let y = Int(age * 14 + Double(index * 19)) % 46 - 8
            // Behind Ohm: only where nothing's drawn.
            for column in x...(x + index % 2) where art[column, y] == nil { art[column, y] = colors[index % colors.count] }
        }
    }
}

/// Ohm, animated from the brain and whatever the window is doing. Frames go straight into a layer: a SwiftUI
/// timeline costs several times more than drawing them does. Stops while the window can't be seen.
class OhmView: NSView {
    private let brain: PetBrain
    private let motion: PetMotion
    private var timer: Timer?

    init(brain: PetBrain, motion: PetMotion) {
        self.brain = brain
        self.motion = motion
        super.init(frame: CGRect(origin: .zero, size: Ohm.size))
        let canvas = CALayer()
        canvas.magnificationFilter = .nearest
        layer = canvas
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        observe()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit { timer?.invalidate() }

    override func accessibilityLabel() -> String? { "\(PetSettings.shared.character.name): \(brain.shownMood.label)" }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        let center = NotificationCenter.default, name = NSWindow.didChangeOcclusionStateNotification
        if let window { center.removeObserver(self, name: name, object: window) }
        if let newWindow { center.addObserver(self, selector: #selector(refresh), name: name, object: newWindow) }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refresh()
    }

    /// Redraws as soon as something changes, rather than on the next frame, which may be a while off or never come.
    private func observe() {
        withObservationTracking {
            _ = pose(at: Date())
            _ = interval
        } onChange: { [weak self] in
            // Called just before the change; the new values are there by the time this runs.
            Task { @MainActor in
                self?.refresh()
                self?.observe()
            }
        }
    }

    /// Seconds between frames. Nil with Reduce Motion: one well-chosen still per mood.
    private var interval: TimeInterval? {
        if motion.reduced { return nil }
        let calm = brain.shownMood == .asleep || brain.shownMood == .spent || motion.saving
        return calm ? 0.5 : 1 / Ohm.framesPerSecond
    }

    private func pose(at now: Date) -> OhmPose {
        OhmPose(mood: brain.shownMood, helpers: brain.shownHelpers, sessions: brain.busyCount, tool: brain.shownTool,
                news: brain.shownNews, music: brain.music, coffee: brain.shownCoffee, tracking: brain.shownTracking,
                big: brain.bigCelebration, walking: Int(motion.walking),
                sincePoke: motion.reduced ? 99 : now.timeIntervalSince(motion.poked),
                age: motion.reduced ? 0.6 : now.timeIntervalSince(brain.moodSince), character: PetSettings.shared.character)
    }

    @objc private func refresh() {
        guard let window, window.occlusionState.contains(.visible) else {
            timer?.invalidate()
            timer = nil
            return
        }
        drawFrame()
        guard timer?.timeInterval != interval else { return }
        timer?.invalidate()
        timer = interval.map { interval in
            let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.drawFrame() }
            }
            timer.tolerance = interval / 10
            // Common modes: keeps going while a menu is open.
            RunLoop.main.add(timer, forMode: .common)
            return timer
        }
    }

    private func drawFrame() {
        let now = Date()
        let time = motion.reduced ? 0.4 : now.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 10_000)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.contents = Ohm.image(pose(at: now), frame: Int(time * Ohm.framesPerSecond))
        CATransaction.commit()
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
