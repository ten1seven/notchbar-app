import Foundation

/// The characters that aren't gadgets. Lumen glows through its own skin, so it takes the gadgets' poses with
/// no screen. Static is an animal, and has poses of its own.
extension Ohm {
    // MARK: Lumen

    private static let deep: UInt32 = 0x4B3F9E, dim: UInt32 = 0x3A3470, rim: UInt32 = 0xA79BF5, trail: UInt32 = 0x7C6FD6, flush: UInt32 = 0x7A2E52

    /// Lumen: a jellyfish that glows from inside. One tentacle lights up per thing being worked on, and the
    /// spots on its crown blink.
    static func jellyfish(_ art: inout Sprite, frame: Int, dy: Int, tip: UInt32, sag: Int, leftArm: Int, rightArm: Int,
                          feet: (Int, Int), lights: Int, light: UInt32, screen: UInt32) {
        let skin = screen == alarmGlass ? flush : screen == darkGlass ? dim : deep
        let edge = screen == darkGlass ? trail : rim
        // Four tentacles, swaying slowly.
        for index in 0..<4 {
            let lit = index < lights, lift = index % 2 == 0 ? feet.0 : feet.1
            part(&art) {
                for row in 0..<(index == 0 || index == 3 ? 8 : 10) {
                    let sway = [0, 1, 1, 0, -1, -1][(row / 2 + frame / 6 + index) % 6]
                    $0.rect(11 + index * 5 + sway, 27 + row + dy - lift, 2, 1, lit ? (light == leaf ? mint : light) : trail)
                }
            }
        }
        // Two longer ones do for arms: they curl out from under the bell, and up when raised.
        for (side, offset) in [(-1, leftArm), (1, rightArm)] {
            part(&art) {
                for row in 0..<8 {
                    let out = (offset < -3 ? [5, 6, 6, 5, 4, 3, 1, 0] : [0, 1, 2, 2, 2, 2, 1, 0])[row]
                    $0.rect(side < 0 ? 5 - out : 33 + out, 22 + row + offset + dy, 2, 1, edge)
                }
            }
        }
        let top = min(sag, 2)
        part(&art) {
            for row in top..<21 {
                let inset = [9, 6, 4, 3, 2, 1, 1][safe: row - top] ?? 0
                $0.rect(6 + inset, 6 + row + dy, 28 - inset * 2, 1, row - top < 2 ? edge : skin)
                // Light catching the edge of the bell.
                if row - top >= 2 { $0.rect(6 + inset, 6 + row + dy, 2, 1, edge) }
            }
            // A scalloped hem.
            for scallop in 0..<5 { $0.rect(7 + scallop * 5 + scallop / 2, 27 + dy, 4, 1, edge) }
        }
        art.rect(14, 10 + top + dy, 3, 2, trail)
        art.rect(19, 9 + top + dy, 2, 2, trail)
        art.rect(24, 10 + top + dy, 3, 2, tip)
    }

    /// Round eyes and pink cheeks, glowing through the bell.
    static func glowingFace(_ art: inout Sprite, dy: Int, look: Int, shine: Bool) {
        for x in [13 + look, 23 + look] {
            art.rect(x + 1, 17 + dy, 2, 5, mint)
            art.rect(x, 18 + dy, 4, 3, mint)
            if shine { art[x + 1, 18 + dy] = snow }
        }
        art.rect(11, 22 + dy, 2, 1, pink)
        art.rect(27, 22 + dy, 2, 1, pink)
        art.dots(mint, [(18, 22), (19, 23), (20, 23), (21, 22)].map { ($0.0 + look, $0.1 + dy) })
    }

    // MARK: Static

    private static let fur: UInt32 = 0xF2A154, stripe: UInt32 = 0xCB6B2C, paleFur: UInt32 = 0xFFCB8E, iris: UInt32 = 0x9BE07A
    private static let silver: UInt32 = 0xC3C9D6, paleSilver: UInt32 = 0xE9ECF2, darkSilver: UInt32 = 0x8E95A8, logo: UInt32 = 0x4A5168

    private enum Ears { case up, flat }

    /// Static: an orange tabby. He works on a laptop, walks on four legs and curls up to sleep.
    static func cat(_ pose: OhmPose, frame: Int) -> Sprite {
        let blink = frame % 34 == 0
        let poked = pose.sincePoke < 0.7
        let hop = pose.sincePoke < 0.5 ? Int((5 * sin(pose.sincePoke / 0.5 * .pi)).rounded()) : 0
        let swish = [0, 1, 2, 1][(frame / 10) % 4]
        var art = Sprite()

        if pose.walking != 0 { return prowling(pose, frame: frame, blink: blink) }
        switch pose.mood {
        case .idle:
            let glance = [0, 0, 0, 1, 1, 0, 0, -1][(frame / 12) % 8]
            let sip = pose.coffee && !poked && (40..<56).contains(frame % 80)
            sitting(&art, dy: -hop, tail: swish, left: poked ? 14 : nil, right: poked && !pose.coffee ? 14 : nil, rightLeg: !pose.coffee)
            head(&art, poked ? .joy : sip || blink ? .shut : .open, dy: -hop, look: sip ? 0 : glance)
            if pose.coffee { mug(&art, dy: -hop, frame: frame, sip: sip) }
        case .working, .helpers:
            // Typing, an arm at a time: quicker with more going on. The lid hides the screen, so what he's
            // doing shows in how he does it.
            let beat = pose.sessions >= 3 ? 2 : pose.sessions == 2 ? 3 : 4
            let tap = (frame / beat) % 2, reading = pose.tool == .read && !poked
            let scan = reading ? [-1, 0, 1, 1, 0, -1][(frame / 4) % 6] : 0
            sitting(&art, dy: -hop, tail: swish)
            head(&art, poked ? .joy : blink ? .shut : .working, dy: -hop, look: scan)
            if reading { glasses(&art, dy: -hop) }
            if pose.music { headphones(&art, dy: -hop) }
            elbows(&art, dy: -hop, left: reading ? 0 : tap, right: reading ? 0 : 1 - tap)
            laptop(&art, dy: -hop, lights: max(pose.sessions, 1))
            apple(&art, dy: -hop, filled: pose.tool == .run ? (frame % 24) * 11 / 24 : 0)
            if pose.mood == .helpers { return kittens(art, count: pose.helpers, frame: frame) }
            switch pose.tool {
            case .deploy: rocket(&art, frame: frame)
            case .timer: hourglass(&art, frame: frame)
            case .build: wall(&art, frame: frame)
            // Set down beside him: both paws are busy.
            case .write, .read, .run: if pose.coffee { cup(&art, dy: 9, frame: frame, held: false) }
            }
        case .asking:
            let wave = (frame / 4) % 2
            sitting(&art, dy: -hop, tail: swish, right: 13 + wave * 2)
            head(&art, blink ? .shut : .wide, dy: -hop)
            bubble(&art, nil, frame: frame, age: pose.age)
        case .celebrating:
            let bounce = [0, 2, 4, 5, 4, 2][frame % 6]
            let dy = -(pose.big ? bounce : (bounce + 1) / 2)
            sitting(&art, dy: dy, tail: 2, left: 12 + frame % 2, right: 13 - frame % 2)
            head(&art, .joy, dy: dy)
            confetti(&art, big: pose.big, age: pose.age)
        case .failed:
            // A shock: fur on end, ears back, and a wisp of smoke.
            sitting(&art, dy: -hop, tail: 2, bristling: true)
            head(&art, .crossed, dy: -hop, ears: .flat, bristling: true)
            puffs(&art, frame: frame)
            if pose.age < 1 { return art.shifted(frame % 2 == 0 ? -1 : 1) }
        case .news:
            let wave = (frame / 2) % 2 == 0
            switch pose.news {
            case .snow:
                sitting(&art, dy: -hop, tail: swish, left: wave ? 17 : 18, right: wave ? 18 : 17)
                head(&art, .joy, dy: -hop)
                beanie(&art, dy: -hop)
                flakes(&art, frame: frame)
            case .alarm:
                let ring = frame % 8 < 5
                sitting(&art, dy: -hop, tail: 2, right: 14)
                head(&art, .wide, dy: -hop)
                if ring { art = art.shifted(wave ? -1 : 1) }
                bubble(&art, .alarm, frame: frame, age: pose.age)
            case .plain, .message, .power:
                sitting(&art, dy: -hop, tail: swish, right: 14)
                head(&art, blink ? .shut : pose.news == .plain ? .wide : .joy, dy: -hop)
                bubble(&art, pose.news, frame: frame, age: pose.age)
            }
        case .dancing:
            let beat = (frame / 8) % 4
            sitting(&art, dy: -hop, tail: beat % 2 * 2, left: beat < 2 ? 15 : nil, right: beat < 2 ? nil : 15)
            head(&art, .joy, dy: -hop)
            headphones(&art, dy: -hop)
            notes(&art, frame: frame / 2)
        case .spent:
            // Slumped behind the laptop, its battery flat.
            sitting(&art, dy: -hop, tail: 0)
            head(&art, .shut, dy: 1 - hop, ears: .flat)
            laptop(&art, dy: -hop, lights: 0)
            battery(&art, dy: 9 - hop, frame: frame)
        case .asleep:
            curled(&art, dy: -hop, breath: (frame / 12) % 2)
            let drift = (frame / 4) % 4
            letterZ(&art, 32, 16 - drift)
            if drift > 0 { letterZ(&art, 38, 11 - drift) }
        }
        return art
    }

    /// The body from the front. A paw given a height is raised to it; otherwise it's on the ground.
    private static func sitting(_ art: inout Sprite, dy: Int, tail: Int, left: Int? = nil, right: Int? = nil, rightLeg: Bool = true,
                                bristling: Bool = false) {
        // The tail curls up on the left, its tip moving.
        part(&art) {
            $0.rect(5, 32 + dy, 9, 3, fur)
            $0.rect(3, 24 + dy, 3, 10, fur)
            $0.rect(2 + tail, 21 + dy, 3, 4, stripe)
            $0.rect(3, 28 + dy, 3, 1, stripe)
            if bristling { for row in stride(from: 22, to: 33, by: 3) { $0.rect(1, row + dy, 7, 1, fur) } }
        }
        part(&art) {
            for row in 0..<14 {
                let inset = [4, 3, 3, 2, 2, 1, 1, 0, 0, 0, 0, 0, 0, 1][row]
                $0.rect(10 + inset, 22 + row + dy, 20 - inset * 2, 1, fur)
            }
        }
        art.rect(16, 24 + dy, 8, 9, snow)
        for y in [28, 31] { for x in [10, 27] { art.rect(x, y + dy, 3, 1, stripe) } }
        for (x, standing) in [(14, left == nil), (22, right == nil && rightLeg)] where standing {
            part(&art) {
                $0.rect(x, 28 + dy, 4, 6, fur)
                $0.rect(x, 33 + dy, 4, 3, snow)
            }
        }
        // Raised beside the head, pads showing.
        for (x, height) in [(4, left), (32, right)] {
            guard let height else { continue }
            part(&art) {
                $0.rect(x, height + 3 + dy, 4, max(27 - height, 4), fur)
                $0.rect(x < 20 ? x : 27, 27 + dy, x < 20 ? 9 : 9, 3, fur)
                $0.rect(x, height + dy, 4, 4, snow)
            }
            art.rect(x + 1, height + 2 + dy, 2, 1, pink)
        }
    }

    private static func head(_ art: inout Sprite, _ eyes: Eyes, dx: Int = 0, dy: Int, look: Int = 0, ears: Ears = .up, bristling: Bool = false) {
        // Drawn for the left, and mirrored: the head's middle is between 19 and 20.
        func both(_ piece: inout Sprite, _ x: Int, _ y: Int, _ w: Int, _ h: Int, _ color: UInt32) {
            piece.rect(x + dx, y + dy, w, h, color)
            piece.rect(40 - x - w + dx, y + dy, w, h, color)
        }
        part(&art) {
            switch ears {
            case .up:
                for (row, width) in [2, 3, 4, 5, 6, 7].enumerated() { both(&$0, 9, 3 + row, width, 1, fur) }
            case .flat:
                for (row, width) in [4, 6, 7].enumerated() { both(&$0, 5 + row, 9 + row, width, 1, fur) }
            }
            for row in 0..<15 {
                let inset = [4, 2, 1, 1][safe: row] ?? [4, 2, 1][safe: 14 - row] ?? 0
                $0.rect(8 + inset + dx, 8 + row + dy, 24 - inset * 2, 1, fur)
            }
            if bristling {
                for x in stride(from: 12, to: 28, by: 4) { $0.rect(x + 1 + dx, 5 + dy, 1, 3, fur) }
                for row in [13, 16, 19] { both(&$0, 6, row, 2, 1, fur) }
            }
        }
        if ears == .up {
            both(&art, 10, 6, 1, 1, pink)
            both(&art, 10, 7, 2, 2, pink)
        }
        // Tabby marks.
        both(&art, 16, 8, 1, 3, stripe)
        art.rect(19 + dx, 8 + dy, 2, 4, stripe)
        both(&art, 8, 14, 2, 1, stripe)
        both(&art, 8, 17, 2, 1, stripe)
        // Muzzle, nose and mouth.
        art.rect(16 + dx, 18 + dy, 8, 4, snow)
        art.rect(17 + dx, 17 + dy, 6, 1, snow)
        art.rect(19 + dx, 17 + dy, 2, 1, pink)
        switch eyes {
        case .wide: art.rect(19 + dx, 19 + dy, 2, 2, ink)
        case .joy:
            both(&art, 17, 19, 1, 1, ink)
            art.rect(18 + dx, 20 + dy, 4, 1, ink)
            art.rect(19 + dx, 21 + dy, 2, 1, pink)
        case .crossed: art.dots(ink, [(17, 21), (18, 20), (19, 20), (20, 20), (21, 20), (22, 21)].map { ($0.0 + dx, $0.1 + dy) })
        default:
            // A small smile, or a flat line when it's worn out.
            if ears == .up { both(&art, 18, 19, 1, 1, ink) }
            art.rect(19 + dx, 20 + dy, 2, 1, ink)
            if ears == .flat { both(&art, 18, 20, 1, 1, ink) }
        }
        switch eyes {
        case .open, .working, .wide:
            // Slit pupils, wide with surprise, and looking down at work.
            let tall = eyes == .wide ? 5 : 4
            both(&art, 11, 17 - tall, 4, tall, iris)
            let down = eyes == .working ? 1 : 0
            for x in [12, 26] { art.rect(x + look + dx, 17 - tall + down + dy, 2, tall - down, ink) }
            for x in [12, 26] { art[x + look + dx, 17 - tall + down + dy] = snow }
        case .shut: both(&art, 11, 15, 4, 1, ink)
        case .joy:
            both(&art, 11, 15, 1, 1, ink)
            both(&art, 12, 14, 2, 1, ink)
            both(&art, 14, 15, 1, 1, ink)
        case .crossed:
            for x in [11, 26] { art.dots(ink, [(0, 13), (2, 13), (1, 14), (0, 15), (2, 15)].map { (x + $0.0 + dx, $0.1 + dy) }) }
        case .none: break
        }
    }

    /// Open in front of him, its lid to us. Lights along the base count what's being worked on.
    private static func laptop(_ art: inout Sprite, dy: Int, lights: Int) {
        part(&art) {
            $0.rect(11, 23 + dy, 18, 1, paleSilver)
            $0.rect(10, 24 + dy, 20, 10, silver)
        }
        part(&art) {
            $0.rect(8, 34 + dy, 24, 1, paleSilver)
            $0.rect(9, 35 + dy, 22, 1, darkSilver)
        }
        for index in 0..<min(lights, 4) { art.rect(14 + index * 3, 34 + dy, 2, 1, leaf) }
    }

    /// The Apple logo on the lid. Fills up from the bottom as something runs.
    private static func apple(_ art: inout Sprite, dy: Int, filled: Int) {
        let shape = ["....##..",
                     "....#...",
                     ".######.",
                     "#######.",
                     "#####...",
                     "#####...",
                     "########",
                     ".######.",
                     "..####.."]
        for (row, line) in shape.enumerated() {
            for (column, mark) in line.enumerated() where mark == "#" {
                art[16 + column, 24 + row + dy] = shape.count - row <= filled ? leaf : logo
            }
        }
    }

    /// Either side of the laptop, going up and down as he types.
    private static func elbows(_ art: inout Sprite, dy: Int, left: Int, right: Int) {
        for (x, lift) in [(6, left), (30, right)] { part(&art) { $0.rect(x, 25 - lift + dy, 4, 7, fur) } }
    }

    private static func glasses(_ art: inout Sprite, dy: Int) {
        for x in [10, 24] {
            for y in [12, 17] { art.rect(x, y + dy, 6, 1, ink) }
            for side in [x, x + 5] { art.rect(side, 12 + dy, 1, 6, ink) }
        }
        art.rect(16, 14 + dy, 8, 1, ink)
    }

    /// Going up beside him, a brick every three frames, each dropping into place.
    private static func wall(_ art: inout Sprite, frame: Int) {
        let laid = (frame / 3) % 8, falling = frame % 3
        for brick in 0...laid {
            let row = brick / 2, y = 33 - row * 4 - (brick == laid ? (2 - falling) * 2 : 0)
            part(&art) { $0.rect(37 + (brick % 2) * 6 + row % 2 * 2, y, 5, 3, (brick + row) % 2 == 0 ? red : pink) }
        }
    }

    private static func mug(_ art: inout Sprite, dy: Int, frame: Int, sip: Bool) {
        if !sip { part(&art) { $0.rect(26, 24 + dy, 9, 3, fur) } }
        cup(&art, dy: dy + (sip ? -2 : 2), frame: frame, sip: sip, hand: fur)
    }

    /// Side on, on four legs, its face to the front. Drawn walking right, and mirrored for left.
    private static func prowling(_ pose: OhmPose, frame: Int, blink: Bool) -> Sprite {
        let step = (frame / 2) % 2
        var art = Sprite()
        part(&art) {
            $0.rect(-5, 14 - step, 3, 9, fur)
            $0.rect(-5 + step, 12 - step, 3, 3, stripe)
            $0.rect(-4, 22 - step, 6, 3, fur)
        }
        for (x, lift) in [(0, step), (5, 1 - step), (16, step), (21, 1 - step)] {
            part(&art) {
                $0.rect(x, 29 - lift, 4, 5, fur)
                $0.rect(x, 33 - lift, 4, 3, snow)
            }
        }
        part(&art) {
            for row in 0..<10 {
                let inset = [2, 1][safe: row] ?? [2, 1][safe: 9 - row] ?? 0
                $0.rect(-1 + inset, 21 + row - step, 27 - inset * 2, 1, row < 2 ? paleFur : fur)
            }
        }
        for x in [3, 7, 11] { art.rect(x, 21 - step, 2, 5, stripe) }
        head(&art, blink ? .shut : .open, dx: 7, dy: 3 - step, look: 1)
        if pose.walking < 0 { art = art.mirrored() }
        // Riding on its back.
        if pose.tracking { stopwatch(&art, frame: frame, x: pose.walking > 0 ? 3 : 36, y: 15 - step) }
        return art
    }

    /// Asleep in a ball, tail round its paws.
    private static func curled(_ art: inout Sprite, dy: Int, breath: Int) {
        part(&art) {
            for row in 0..<(15 + breath) {
                let inset = [9, 6, 4, 3, 2, 1, 1][safe: row] ?? [3, 1][safe: 14 + breath - row] ?? 0
                $0.rect(4 + inset, 21 - breath + row + dy, 32 - inset * 2, 1, row == 0 ? paleFur : fur)
            }
        }
        for x in [22, 26, 30] { art.rect(x, 23 - breath + (x - 18) / 4 + dy, 2, 5, stripe) }
        // A low, sideways head, on the left.
        part(&art) {
            for (row, width) in [2, 3, 4].enumerated() {
                $0.rect(3, 21 + row + dy, width, 1, fur)
                $0.rect(19 - width, 21 + row + dy, width, 1, fur)
            }
            for row in 0..<10 {
                let inset = [2, 1][safe: row] ?? [3, 1][safe: 9 - row] ?? 0
                $0.rect(2 + inset, 24 + row + dy, 18 - inset * 2, 1, fur)
            }
        }
        art.rect(10, 24 + dy, 2, 3, stripe)
        art.rect(5, 28 + dy, 4, 1, ink)
        art.rect(13, 28 + dy, 4, 1, ink)
        art.rect(8, 30 + dy, 6, 3, snow)
        art.rect(10, 30 + dy, 2, 1, pink)
        part(&art) {
            $0.rect(14, 33 + dy, 20, 3, fur)
            $0.rect(11, 33 + dy, 4, 3, stripe)
        }
        for x in [20, 25, 30] { art.rect(x, 33 + dy, 2, 3, stripe) }
    }

    /// One per helper, where the gadgets have tiny radios.
    private static func kittens(_ scene: Sprite, count: Int, frame: Int) -> Sprite {
        var art = scene
        for (index, spot) in [(-4, sky), (39, pink), (-11, gold), (46, lilac)].prefix(max(0, count)).enumerated() {
            let x = spot.0, y = 30 - (frame / 4 + index) % 2
            part(&art) {
                $0.rect(x, y - 1, 1, 1, spot.1)
                $0.rect(x + 4, y - 1, 1, 1, spot.1)
                $0.rect(x, y, 5, 6, spot.1)
            }
            art.dots(ink, [(x + 1, y + 2), (x + 3, y + 2)])
            art[x + 2, y + 3] = snow
        }
        return art
    }
}
