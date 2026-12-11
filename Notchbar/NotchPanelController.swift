import AppKit
import SwiftUI

private final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Lets a click on a row register even though the panel never becomes the active window.
private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Owns the panel that sits over the notch: a row of chips on hover, the card grid on click.
///
/// The panel is always the full size and mostly transparent. While collapsed it ignores the mouse,
/// and a global mouse monitor watches for the cursor entering the notch.
final class NotchPanelController {
    private let model = DrawerModel()
    private let published = PublishedStore()
    private var panel: NotchPanel?
    private var exitTimer: Timer?
    private var refreshTimer: Timer?
    private var mouseMonitor: Any?
    private var refreshing = false

    // Geometry of the notch display. `notchRect` is AppKit coordinates; the others are CoreGraphics.
    private var notchRect = CGRect.zero
    private var notchScreenCG = CGRect.zero
    private var notchLeftX: CGFloat = 0
    private var notchRightX: CGFloat = 0

    init() {
        model.onActivate = { [weak self] row in
            guard let self else { return }
            let snapshot = self.model.snapshot
            self.collapse()
            if let url = row.action {
                NSWorkspace.shared.open(url)
            } else if let item = row.item {
                ItemOpener.open(item, snapshot: snapshot, notchScreen: self.notchScreenCG)
            }
        }
        model.onOpenURL = { [weak self] url in
            self?.collapse()
            NSWorkspace.shared.open(url)
        }
        published.onChange = { [weak self] items in
            self?.model.published = items
            // An app that just published has often just resized its menu bar item too. Re-read
            // the bar now, and again once it has settled.
            self?.refresh()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self?.refresh() }
        }
        model.published = published.load()
        // The space beside the notch depends on the front app's menus.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.refresh() }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.configure() }

        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
            guard let self, self.panel != nil, self.model.mode == .collapsed else { return }
            // An item resting beside the notch counts as part of it.
            var hot = self.notchRect
            hot.size.width += self.model.restingWidth
            if self.model.restingOnLeft { hot.origin.x -= self.model.restingWidth }
            if hot.insetBy(dx: 0, dy: -1).contains(NSEvent.mouseLocation) { self.expand() }
        }
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in self?.refresh() }
        configure()
    }

    /// Finds the notch display and places the panel on it. Hides the panel if there is none.
    private func configure() {
        collapse()
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }),
              let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea,
              let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        else {
            panel?.orderOut(nil)
            panel = nil
            return
        }
        let notchHeight = screen.safeAreaInsets.top
        notchRect = CGRect(x: left.maxX, y: screen.frame.maxY - notchHeight,
                           width: right.minX - left.maxX, height: notchHeight)
        notchScreenCG = CGDisplayBounds(id)
        notchLeftX = notchScreenCG.minX + (left.maxX - screen.frame.minX)
        notchRightX = notchScreenCG.minX + (right.minX - screen.frame.minX)
        model.notchSize = notchRect.size

        let panel = self.panel ?? makePanel()
        self.panel = panel
        panel.setFrame(CGRect(x: notchRect.midX - DrawerModel.panelWidth / 2,
                              y: screen.frame.maxY - DrawerModel.maxHeight,
                              width: DrawerModel.panelWidth, height: DrawerModel.maxHeight), display: true)
        panel.orderFrontRegardless()
        refresh()
    }

    private func makePanel() -> NotchPanel {
        let panel = NotchPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                               backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.ignoresMouseEvents = true
        panel.isMovable = false
        let host = FirstMouseHostingView(rootView: DrawerView(model: model))
        host.sizingOptions = []
        panel.contentView = host
        return panel
    }

    private func expand() {
        guard let panel, model.mode == .collapsed else { return }
        model.mode = .glance
        panel.ignoresMouseEvents = false
        refresh()
        exitTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self else { return }
            // The shape's bounding box, which includes the notch it hangs from.
            let size = self.model.shapeSize
            let visible = CGRect(x: self.notchRect.midX - size.width / 2, y: self.notchRect.maxY - size.height,
                                 width: size.width, height: size.height)
            if !visible.insetBy(dx: -12, dy: -12).contains(NSEvent.mouseLocation) { self.collapse() }
        }
    }

    private func collapse() {
        exitTimer?.invalidate()
        exitTimer = nil
        model.mode = .collapsed
        panel?.ignoresMouseEvents = true
    }

    /// Re-reads the menu bar off the main thread; Accessibility calls can block on slow apps.
    private func refresh() {
        guard panel != nil, !refreshing else { return }
        refreshing = true
        let screen = notchScreenCG, leftX = notchLeftX, rightX = notchRightX
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let snapshot = MenuBarLayout.read(notchScreen: screen, notchLeftX: leftX, notchRightX: rightX)
            DispatchQueue.main.async {
                guard let self else { return }
                self.model.snapshot = snapshot
                self.refreshing = false
            }
        }
    }
}
