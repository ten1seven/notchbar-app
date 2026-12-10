// Throwaway spike: what can we learn about the notch and menu bar items?
//
//   swift Spike/spike.swift              geometry + window list + AX list (if already trusted)
//   swift Spike/spike.swift --prompt     also ask macOS for Accessibility permission
//   swift Spike/spike.swift --press N    AXPress item N from the Accessibility list

import AppKit
import ApplicationServices

let args = CommandLine.arguments
func section(_ title: String) { print("\n== \(title) ==") }
func f(_ v: CGFloat) -> String { String(format: "%.0f", v) }
func pad(_ s: String, _ n: Int) -> String { s.count >= n ? String(s.prefix(n)) : s + String(repeating: " ", count: n - s.count) }

// MARK: 1. Screens and notch geometry

struct Notch { let leftX: CGFloat; let rightX: CGFloat; let screenMinX: CGFloat; let screenMaxX: CGFloat }
var notch: Notch?

section("Screens")
print("menu bar thickness: \(f(NSStatusBar.system.thickness))pt")
for s in NSScreen.screens {
    let id = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
    let cg = CGDisplayBounds(id)
    let builtin = CGDisplayIsBuiltin(id) != 0
    print("\(s.localizedName)  builtin=\(builtin)  cgBounds=\(cg)  scale=\(s.backingScaleFactor)")
    print("  safeAreaInsets.top=\(f(s.safeAreaInsets.top))")
    if let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea, s.safeAreaInsets.top > 0 {
        // Convert AppKit global x to CoreGraphics global x (same axis, offset by screen origin).
        let dx = cg.minX - s.frame.minX
        let n = Notch(leftX: l.maxX + dx, rightX: r.minX + dx, screenMinX: cg.minX, screenMaxX: cg.maxX)
        notch = n
        print("  NOTCH: x \(f(n.leftX))…\(f(n.rightX))  width=\(f(n.rightX - n.leftX))pt")
        print("  room left of notch=\(f(l.width))pt  room right of notch=\(f(r.width))pt")
    } else {
        print("  no notch reported (external display, or a below-notch display mode is active)")
    }
    if let mode = CGDisplayCopyDisplayMode(id) {
        print("  display mode: \(mode.width)x\(mode.height) pt, \(mode.pixelWidth)x\(mode.pixelHeight) px")
    }
}

func status(x: CGFloat, width: CGFloat, onscreen: Bool) -> String {
    guard let n = notch else { return onscreen ? "visible" : "OFFSCREEN" }
    if x + width <= n.screenMinX || x >= n.screenMaxX { return "other display" }
    if x < n.rightX && x + width > n.leftX { return "BEHIND NOTCH" }
    if !onscreen { return "NOT DRAWN" }
    return x >= n.rightX ? "visible" : "left of notch"
}

// MARK: 2. Status item windows (no permission needed for frames)

// Finding on macOS 27.2: items no longer have their own windows. A MenuBarAgent process owns
// one bar-wide window per display (layer 24), so this list only proves that; frames must come from AX.
section("Menu bar windows (CGWindowList, layers 24-25)")
let infos = (CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]]) ?? []
struct Win { let id: Int; let owner: String; let pid: Int; let name: String; let rect: CGRect; let onscreen: Bool }
var wins: [Win] = []
for i in infos {
    guard [24, 25].contains(i[kCGWindowLayer as String] as? Int ?? -1),
          let b = i[kCGWindowBounds as String] as? NSDictionary,
          let rect = CGRect(dictionaryRepresentation: b) else { continue }
    wins.append(Win(id: i[kCGWindowNumber as String] as? Int ?? 0,
                    owner: i[kCGWindowOwnerName as String] as? String ?? "?",
                    pid: i[kCGWindowOwnerPID as String] as? Int ?? 0,
                    name: i[kCGWindowName as String] as? String ?? "",
                    rect: rect,
                    onscreen: (i[kCGWindowIsOnscreen as String] as? Bool) ?? false))
}
wins.sort { $0.rect.minX < $1.rect.minX }
print("\(pad("x", 7))\(pad("w", 6))\(pad("h", 5))\(pad("status", 14))\(pad("owner", 26))name")
for w in wins {
    print("\(pad(f(w.rect.minX), 7))\(pad(f(w.rect.width), 6))\(pad(f(w.rect.height), 5))" +
          "\(pad(status(x: w.rect.minX, width: w.rect.width, onscreen: w.onscreen), 14))\(pad(w.owner, 26))\(w.name)")
}
let owners = Set(wins.map(\.owner))
print("\(wins.count) windows from \(owners.count) owning processes")

// MARK: 3. Accessibility view of the same items

section("Accessibility (AXExtrasMenuBar per app)")
let trusted = args.contains("--prompt")
    ? AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    : AXIsProcessTrusted()
guard trusted else {
    print("Not trusted for Accessibility. Re-run with --prompt, grant access to the app")
    print("hosting this shell (System Settings > Privacy & Security > Accessibility), then run again.")
    exit(0)
}

func attr(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
}
func str(_ e: AXUIElement, _ name: String) -> String { (attr(e, name) as? String) ?? "" }
func point(_ e: AXUIElement) -> CGPoint? {
    guard let v = attr(e, kAXPositionAttribute) else { return nil }
    var p = CGPoint.zero
    return AXValueGetValue(v as! AXValue, .cgPoint, &p) ? p : nil
}
func size(_ e: AXUIElement) -> CGSize? {
    guard let v = attr(e, kAXSizeAttribute) else { return nil }
    var s = CGSize.zero
    return AXValueGetValue(v as! AXValue, .cgSize, &s) ? s : nil
}

struct Item { let app: String; let label: String; let pos: CGPoint?; let size: CGSize?; let element: AXUIElement }
var items: [Item] = []
for app in NSWorkspace.shared.runningApplications {
    let el = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(el, 0.5)
    guard let bar = attr(el, "AXExtrasMenuBar"),
          let children = attr(bar as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement] else { continue }
    for c in children {
        let label = [str(c, kAXTitleAttribute), str(c, kAXDescriptionAttribute), str(c, kAXIdentifierAttribute)]
            .filter { !$0.isEmpty }.joined(separator: " | ")
        items.append(Item(app: app.localizedName ?? "?", label: label, pos: point(c), size: size(c), element: c))
    }
}
items.sort { ($0.pos?.x ?? -.infinity) < ($1.pos?.x ?? -.infinity) }
print("\(pad("#", 4))\(pad("x", 7))\(pad("w", 6))\(pad("status", 14))\(pad("app", 24))label")
for (n, it) in items.enumerated() {
    let x = it.pos?.x, w = it.size?.width
    let st = (x != nil && w != nil) ? status(x: x!, width: w!, onscreen: true) : "NO FRAME"
    print("\(pad(String(n), 4))\(pad(x.map(f) ?? "-", 7))\(pad(w.map(f) ?? "-", 6))\(pad(st, 14))\(pad(it.app, 24))\(it.label)")
}
print("\(items.count) items")

// The process that actually draws the bar: does it expose the items too, including spilled ones?
var agentItems: [AXUIElement] = []
func dump(_ e: AXUIElement, depth: Int, max: Int) {
    let p = point(e), s = size(e)
    let role = str(e, kAXRoleAttribute)
    let label = [role, str(e, kAXTitleAttribute), str(e, kAXDescriptionAttribute), str(e, kAXIdentifierAttribute)]
        .filter { !$0.isEmpty }.joined(separator: " | ")
    var tag = ""
    if role == "AXButton" || role == "AXMenuBarItem" { tag = "[a\(agentItems.count)] "; agentItems.append(e) }
    print(String(repeating: "  ", count: depth) + "\(tag)\(label)  x=\(p.map { f($0.x) } ?? "-") w=\(s.map { f($0.width) } ?? "-")")
    // Skip apps' main menu bars (full-width); we only care about status items.
    if role == "AXMenuBar", (s?.width ?? 0) > 1000 { return }
    guard depth < max, let kids = attr(e, kAXChildrenAttribute) as? [AXUIElement] else { return }
    for k in kids { dump(k, depth: depth + 1, max: max) }
}
for pid in Set(wins.filter { $0.owner == "MenuBarAgent" }.map(\.pid)) {
    section("AX tree of MenuBarAgent (pid \(pid))")
    let el = AXUIElementCreateApplication(pid_t(pid))
    AXUIElementSetMessagingTimeout(el, 1)
    dump(el, depth: 0, max: 6)
}

func intArg(_ flag: String) -> Int? {
    guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
    return Int(args[i + 1])
}

// --agent-press N: AXPress one of the [aN] elements owned by MenuBarAgent (includes the overflow indicator).
if let n = intArg("--agent-press"), agentItems.indices.contains(n) {
    section("Agent-press a\(n)")
    let e = agentItems[n]
    var names: CFArray?
    AXUIElementCopyActionNames(e, &names)
    print("actions: \((names as? [String]) ?? [])")
    let err = AXUIElementPerformAction(e, kAXPressAction as CFString)
    print(err == .success ? "AXPress returned success. Did anything open?" : "AXPress failed: \(err.rawValue)")
}

// --click N: synthesize a real mouse click at the centre of item N from the per-app list.
if let n = intArg("--click"), items.indices.contains(n), let p = items[n].pos, let s = items[n].size {
    section("Click item \(n) (\(items[n].app))")
    let c = CGPoint(x: p.x + s.width / 2, y: p.y + s.height / 2)
    for type in [CGEventType.leftMouseDown, .leftMouseUp] {
        CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: c, mouseButton: .left)?.post(tap: .cghidEventTap)
        usleep(50_000)
    }
    print("Clicked at \(c). Did its menu open?")
}

if let i = args.firstIndex(of: "--press"), i + 1 < args.count, let n = Int(args[i + 1]), items.indices.contains(n) {
    section("Press item \(n) (\(items[n].app))")
    let err = AXUIElementPerformAction(items[n].element, kAXPressAction as CFString)
    print(err == .success ? "AXPress returned success. Did its menu open?" : "AXPress failed: \(err.rawValue)")
}
