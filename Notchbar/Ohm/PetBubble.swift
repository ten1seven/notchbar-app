import AppKit
import SwiftUI

/// One line of what Ohm is up to: what it's acting out, and what for.
struct PetLine: Hashable {
    var what: String
    var detail: String?
}

/// Says in words what Ohm is acting out, in a bubble above its head while the cursor is on it.
@MainActor
final class PetBubble {
    private var panel: NSPanel?
    private var host: NSHostingView<PetBubbleView>?

    var isShown: Bool { panel?.isVisible == true }

    /// Shows or refreshes the bubble over Ohm's window.
    func show(_ lines: [PetLine], hint: String?, over pet: NSWindow) {
        var view = PetBubbleView(lines: lines, hint: hint)
        if panel == nil {
            let made = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            made.isOpaque = false
            made.backgroundColor = .clear
            made.hasShadow = false
            made.ignoresMouseEvents = true
            made.isReleasedWhenClosed = false
            made.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            let host = NSHostingView(rootView: view)
            made.contentView = host
            panel = made
            self.host = host
        } else {
            host?.rootView = view
        }
        guard let panel, let host else { return }
        // Long titles are cut short rather than stretching it across the screen.
        let fitting = host.fittingSize
        let size = CGSize(width: min(fitting.width, PetBubbleView.widest), height: fitting.height)
        let frame = pet.frame
        // Centred over Ohm's head, kept on its display.
        let antenna = frame.minX + Ohm.antennaX
        var origin = NSPoint(x: antenna - size.width / 2, y: frame.maxY - Ohm.body.minY + 2)
        if let visible = (pet.screen ?? NSScreen.main)?.visibleFrame {
            origin.x = min(max(origin.x, visible.minX + 4), visible.maxX - size.width - 4)
            origin.y = min(origin.y, visible.maxY - size.height)
        }
        // Pushed aside by the screen's edge, the bubble still points at Ohm.
        view.tailOffset = antenna - (origin.x + size.width / 2)
        host.rootView = view
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        if panel.parent == nil {
            panel.level = pet.level
            // A child window moves with Ohm on its walks.
            pet.addChildWindow(panel, ordered: .above)
        }
        panel.orderFront(nil)
    }

    func hide() {
        guard let panel else { return }
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }
}

/// Drawn like Ohm: its shell colours, an ink outline one Ohm pixel thick, stepped corners and a
/// stepped tail, in a Chicago-style face.
struct PetBubbleView: View {
    let lines: [PetLine]
    let hint: String?
    /// How far right of the bubble's middle the tail sits, in points.
    var tailOffset: CGFloat = 0
    /// The most lines shown; the rest are counted.
    static let most = 5
    static let widest: CGFloat = 320

    private static let p = Ohm.pixel
    private static func color(_ hex: UInt32) -> Color {
        Color(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
    // Ohm's own: ink, shell, the shell's shade and shine, and steel.
    static let ink = color(0x1E2234), shell = color(0xE8DCBE), shade = color(0xB8A88E), shine = color(0xFAF4E0), steel = color(0x626A84)
    /// Silom ships with macOS; the system face if it's ever missing.
    private static func face(_ size: CGFloat) -> Font {
        NSFont(name: "Silom", size: size) != nil ? .custom("Silom", size: size) : .system(size: size, weight: .bold, design: .monospaced)
    }
    /// Rows of the tail below the bubble, in Ohm pixels.
    private static let tail = 4

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(lines.prefix(Self.most), id: \.self) { line in
                (Text(line.what).foregroundStyle(Self.ink)
                    + Text(line.detail.map { "  \($0)" } ?? "").foregroundStyle(Self.steel))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            if lines.count > Self.most {
                Text("and \(lines.count - Self.most) more").foregroundStyle(Self.steel)
            }
            if let hint {
                Text(hint).font(Self.face(9)).foregroundStyle(Self.steel.opacity(0.75)).padding(.top, 1)
            }
        }
        .font(Self.face(11))
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .padding(.bottom, 9)
        .frame(alignment: .leading)
        .padding(.bottom, CGFloat(Self.tail) * Self.p)
        // Over the tail's room too, so the tail isn't clipped.
        .background { Canvas { context, size in Self.draw(in: &context, size: size, tail: tailOffset) } }
        .padding(Self.p)
    }

    /// The bubble on whole Ohm pixels, so its edges are as crisp as Ohm's.
    private static func draw(in context: inout GraphicsContext, size: CGSize, tail offset: CGFloat) {
        let w = Int(size.width / p), h = Int(size.height / p) - tail
        guard w > 8, h > 6 else { return }
        func px(_ x: Int, _ y: Int, _ width: Int, _ height: Int, _ color: Color) {
            context.fill(Path(CGRect(x: CGFloat(x) * p, y: CGFloat(y) * p, width: CGFloat(width) * p, height: CGFloat(height) * p)), with: .color(color))
        }
        // The fill, a pixel in from the corners.
        px(2, 1, w - 4, h - 2, shell)
        px(1, 2, w - 2, h - 4, shell)
        px(2, 1, w - 4, 1, shine)
        px(2, h - 2, w - 4, 1, shade)
        // The outline, with a pixel stepped in at each corner.
        px(2, 0, w - 4, 1, ink)
        px(2, h - 1, w - 4, 1, ink)
        px(0, 2, 1, h - 4, ink)
        px(w - 1, 2, 1, h - 4, ink)
        for (x, y) in [(1, 1), (w - 2, 1), (1, h - 2), (w - 2, h - 2)] { px(x, y, 1, 1, ink) }
        // The tail, out of the middle of the bottom edge, a pixel narrower a side each row down.
        // Never into the stepped corners.
        let c = min(max(w / 2 + Int((offset / p).rounded()), tail + 1), w - tail - 2)
        for row in 0..<tail {
            let half = tail - 1 - row, y = h - 1 + row
            if half > 0 { px(c - half + 1, y, half * 2 - 1, 1, row == 0 ? shade : shell) }
            px(c - half, y, 1, 1, ink)
            px(c + half, y, 1, 1, ink)
        }
    }
}
