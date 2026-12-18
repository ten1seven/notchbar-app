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
        let view = PetBubbleView(lines: lines, hint: hint)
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
        var origin = NSPoint(x: frame.minX + Ohm.body.midX - size.width / 2, y: frame.maxY - Ohm.body.minY + 2)
        if let visible = (pet.screen ?? NSScreen.main)?.visibleFrame {
            origin.x = min(max(origin.x, visible.minX + 4), visible.maxX - size.width - 4)
            origin.y = min(origin.y, visible.maxY - size.height)
        }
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

struct PetBubbleView: View {
    let lines: [PetLine]
    let hint: String?
    /// The most lines shown; the rest are counted.
    static let most = 5
    static let widest: CGFloat = 320

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(lines.prefix(Self.most), id: \.self) { line in
                    (Text(line.what).fontWeight(.semibold)
                        + Text(line.detail.map { "  \($0)" } ?? "").foregroundStyle(.white.opacity(0.65)))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                if lines.count > Self.most {
                    Text("and \(lines.count - Self.most) more").foregroundStyle(.white.opacity(0.65))
                }
                if let hint {
                    Text(hint).font(.system(size: 10)).foregroundStyle(.white.opacity(0.5)).padding(.top, 1)
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(alignment: .leading)
            .background(Color(white: 0.1).opacity(0.94), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            // The tail, pointing down at Ohm.
            Triangle().fill(Color(white: 0.1).opacity(0.94)).frame(width: 12, height: 6)
        }
        .padding(4)
    }

    private struct Triangle: Shape {
        func path(in rect: CGRect) -> Path {
            Path { p in
                p.move(to: CGPoint(x: rect.minX, y: rect.minY))
                p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
                p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
                p.closeSubpath()
            }
        }
    }
}
