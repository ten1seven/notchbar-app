import AppKit

/// Whether a display is showing a full-screen app's space: a film, a presentation, a game.
///
/// macOS has no public way to ask. A window that joins all spaces is still drawn over full-screen
/// apps, so Notchbar asks the window server for each display's current space, as menu bar managers
/// do. If those calls ever go away, the answer is "no" and Notchbar behaves as it did before.
enum FullScreen {
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias CopySpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?

    private static let calls: (MainConnection, CopySpaces)? = {
        guard let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW),
              let connection = dlsym(handle, "CGSMainConnectionID"),
              let spaces = dlsym(handle, "CGSCopyManagedDisplaySpaces") else { return nil }
        return (unsafeBitCast(connection, to: MainConnection.self), unsafeBitCast(spaces, to: CopySpaces.self))
    }()

    /// The space type the window server gives a full-screen app's space.
    private static let fullScreenType = 4

    static func isActive(on display: CGDirectDisplayID) -> Bool {
        guard let (connection, copySpaces) = calls,
              let list = copySpaces(connection())?.takeRetainedValue() as? [[String: Any]],
              let uuid = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue() else { return false }
        let id = CFUUIDCreateString(nil, uuid) as String
        // With displays mirrored, or only one, the window server may name it "Main".
        let entry = list.first { ($0["Display Identifier"] as? String) == id }
            ?? (CGDisplayIsMain(display) != 0 ? list.first { ($0["Display Identifier"] as? String) == "Main" } : nil)
        let current = entry?["Current Space"] as? [String: Any]
        return (current?["type"] as? Int) == fullScreenType
    }
}
