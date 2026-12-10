import AppKit
import SwiftUI

private final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Lets a click on a row register even though the panel never becomes the active window.
private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Owns the panel that sits over the notch and expands on hover.
///
/// The panel is always the full expanded size. While collapsed it ignores the mouse, and a
/// global mouse monitor watches for the cursor entering the notch.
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
        published.onChange = { [weak self] items in self?.model.published = items }
        model.published = published.load()
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.configure() }

        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
            guard let self, self.panel != nil, !self.model.expanded else { return }
            if self.notchRect.insetBy(dx: 0, dy: -1).contains(NSEvent.mouseLocation) { self.expand() }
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
        notchRightX = notchScreenCG.minX + (right.minX - screen.frame.minX)
        model.notchSize = notchRect.size

        let panel = self.panel ?? makePanel()
        self.panel = panel
        panel.setFrame(CGRect(x: notchRect.midX - DrawerModel.width / 2,
                              y: screen.frame.maxY - DrawerModel.maxHeight,
                              width: DrawerModel.width, height: DrawerModel.maxHeight), display: true)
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
        guard let panel, !model.expanded else { return }
        model.expanded = true
        panel.ignoresMouseEvents = false
        refresh()
        exitTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self else { return }
            let visible = CGRect(x: self.notchRect.midX - DrawerModel.width / 2,
                                 y: self.notchRect.maxY - self.model.expandedHeight,
                                 width: DrawerModel.width, height: self.model.expandedHeight)
            if !visible.insetBy(dx: -10, dy: -10).contains(NSEvent.mouseLocation) { self.collapse() }
        }
    }

    private func collapse() {
        exitTimer?.invalidate()
        exitTimer = nil
        model.expanded = false
        panel?.ignoresMouseEvents = true
    }

    /// Re-reads the menu bar off the main thread; Accessibility calls can block on slow apps.
    private func refresh() {
        guard panel != nil, !refreshing else { return }
        refreshing = true
        let screen = notchScreenCG, rightX = notchRightX
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let snapshot = MenuBarLayout.read(notchScreen: screen, notchRightX: rightX)
            DispatchQueue.main.async {
                guard let self else { return }
                self.model.snapshot = snapshot
                self.refreshing = false
                DebugLog.record(self.model.rows.map { "\($0.id) | \($0.name) | \($0.text) | \($0.detail ?? "-") | click=\($0.action?.absoluteString ?? ($0.item != nil ? "item" : "none"))" },
                                channel: "rows")
            }
        }
    }
}
