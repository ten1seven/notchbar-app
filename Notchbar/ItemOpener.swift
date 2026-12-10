import AppKit
import ApplicationServices

/// Opens a hidden item's menu.
///
/// AXPress on the owning app's element reports success and does nothing on macOS 27, so we
/// synthesize a real click where the item is drawn and put the cursor back afterwards.
/// If the item isn't drawn on any display we can click, fall back to the system overflow button.
enum ItemOpener {
    static func open(_ item: BarItem, snapshot: LayoutSnapshot, notchScreen: CGRect) {
        if let frame = item.frame, isClickable(frame, notchScreen: notchScreen) {
            click(CGPoint(x: frame.midX, y: frame.midY))
        } else if let indicator = snapshot.overflowIndicator {
            AXUIElementPerformAction(indicator, kAXPressAction as CFString)
        } else {
            NSSound.beep()
        }
    }

    /// A hidden item's reported frame is only trustworthy when it sits on some *other* display,
    /// where the bar has room and the item really is drawn.
    private static func isClickable(_ frame: CGRect, notchScreen: CGRect) -> Bool {
        let centre = CGPoint(x: frame.midX, y: frame.midY)
        if notchScreen.contains(centre) { return false }
        var count: UInt32 = 0
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        CGGetActiveDisplayList(16, &ids, &count)
        return ids.prefix(Int(count)).contains { CGDisplayBounds($0).contains(centre) }
    }

    private static func click(_ point: CGPoint) {
        DispatchQueue.global(qos: .userInteractive).async {
            let saved = CGEvent(source: nil)?.location
            for type in [CGEventType.leftMouseDown, .leftMouseUp] {
                CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?
                    .post(tap: .cghidEventTap)
                usleep(40_000)
            }
            if let saved {
                CGWarpMouseCursorPosition(saved)
                CGAssociateMouseAndMouseCursorPosition(1)
            }
        }
    }
}
