import ApplicationServices

/// Thin helpers over the C Accessibility API.
enum AX {
    static func attr(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }

    static func string(_ e: AXUIElement, _ name: String) -> String {
        (attr(e, name) as? String) ?? ""
    }

    static func role(_ e: AXUIElement) -> String { string(e, kAXRoleAttribute) }

    static func children(_ e: AXUIElement) -> [AXUIElement] {
        (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? []
    }

    /// Frame in CoreGraphics global coordinates (origin top-left of the main display).
    static func frame(_ e: AXUIElement) -> CGRect? {
        guard let p = attr(e, kAXPositionAttribute), let s = attr(e, kAXSizeAttribute) else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &point),
              AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: point, size: size)
    }

    /// First descendant with the given role, searching at most `depth` levels down.
    static func firstDescendant(of e: AXUIElement, role wanted: String, depth: Int) -> AXUIElement? {
        guard depth > 0 else { return nil }
        for child in children(e) {
            if role(child) == wanted { return child }
            if let hit = firstDescendant(of: child, role: wanted, depth: depth - 1) { return hit }
        }
        return nil
    }
}
