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
            // Pressing the button while it's already expanded would collapse it again.
            let wasExpanded = snapshot.overflowExpanded
            if !wasExpanded { AXUIElementPerformAction(indicator, kAXPressAction as CFString) }
            clickOnceRevealed(item, notchScreen: notchScreen, delay: wasExpanded ? 0 : 0.5,
                              collapseOnFailure: wasExpanded ? nil : indicator)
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

    /// Once the system overflow button has expanded the bar, hidden items are drawn left of the notch
    /// and their apps report a frame there. Click it, so one click on a row is enough on the laptop alone.
    ///
    /// The expanded bar only holds what fits left of the notch, so the lowest-priority items can be
    /// missing even then. In that case beep, and put the bar back if we were the ones who expanded it.
    private static func clickOnceRevealed(_ item: BarItem, notchScreen: CGRect, delay: TimeInterval,
                                          collapseOnFailure indicator: AXUIElement?) {
        DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + delay) {
            let app = AXUIElementCreateApplication(item.pid)
            AXUIElementSetMessagingTimeout(app, 0.5)
            if let bar = AX.attr(app, "AXExtrasMenuBar"),
               let frame = AX.children(bar as! AXUIElement).first.flatMap(AX.frame) {
                let centre = CGPoint(x: frame.midX, y: frame.midY)
                if notchScreen.contains(centre), centre.y - notchScreen.minY < 40 {
                    click(centre)
                    return
                }
            }
            if let indicator { AXUIElementPerformAction(indicator, kAXPressAction as CFString) }
            DispatchQueue.main.async { NSSound.beep() }
        }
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
