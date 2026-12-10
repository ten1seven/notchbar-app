import SwiftUI

/// One line in the panel: a hidden menu bar item, a published item, or both merged.
struct DrawerRow: Identifiable {
    let id: String
    let name: String
    let icon: NSImage?
    let text: String
    let detail: String?
    /// The menu bar item to open on click. Nil for data published by something with no item.
    let item: BarItem?
    /// A URL the publisher asked to be opened on click; preferred over clicking the item.
    let action: URL?

    var isClickable: Bool { item != nil || action != nil }
    var height: CGFloat { detail == nil ? 30 : 44 }
}

final class DrawerModel: ObservableObject {
    static let width: CGFloat = 340
    static let maxHeight: CGFloat = 600
    static let messageHeight: CGFloat = 30
    static let footerHeight: CGFloat = 30

    @Published var expanded = false
    @Published var snapshot = LayoutSnapshot()
    @Published var published: [PublishedItem] = []
    @Published var notchSize = CGSize(width: 185, height: 32)

    var onActivate: (DrawerRow) -> Void = { _ in }

    /// Hidden items in bar order, with published data replacing the Accessibility readout where an
    /// app provides it, followed by published items that have no hidden menu bar item behind them.
    var rows: [DrawerRow] {
        let now = Date()
        var byBundle: [String: PublishedItem] = [:]
        var standalone: [PublishedItem] = []
        for p in published where p.expires.map({ $0 > now }) ?? true {
            if let b = p.bundleId { byBundle[b] = p } else { standalone.append(p) }
        }
        var rows = snapshot.hidden.map { item in
            let p = item.bundleId.flatMap { byBundle.removeValue(forKey: $0) }
            return DrawerRow(id: "item-\(item.pid)", name: item.appName, icon: item.icon,
                             text: p?.text ?? item.label, detail: p?.detail, item: item, action: p?.action)
        }
        // A publisher whose item is already visible in the bar has nothing to add here. One whose app
        // isn't running left its file behind (a crash, or no ttl), so its data is no longer current.
        standalone += byBundle.values
            .filter { !snapshot.visibleBundleIds.contains($0.bundleId ?? "") }
            .filter { !NSRunningApplication.runningApplications(withBundleIdentifier: $0.bundleId ?? "").isEmpty }
            .sorted { $0.name < $1.name }
        rows += standalone.map { p in
            let app = p.bundleId.flatMap(AppInfo.lookup)
            return DrawerRow(id: "published-\(p.name)", name: p.title ?? app?.name ?? p.name,
                             icon: app?.icon, text: p.text, detail: p.detail, item: nil, action: p.action)
        }
        return rows
    }

    /// Height of the visible shape when expanded, including the strip hidden behind the notch.
    var expandedHeight: CGFloat {
        let rows = self.rows
        let body: CGFloat = !snapshot.trusted ? Self.messageHeight * 2
            : rows.isEmpty ? Self.messageHeight
            : rows.reduce(0) { $0 + $1.height }
        return min(notchSize.height + 8 + body + 6 + Self.footerHeight, Self.maxHeight)
    }
}

/// Name and icon of an installed app, for published rows that aren't backed by a menu bar item.
enum AppInfo {
    private static var cache: [String: (name: String, icon: NSImage)?] = [:]

    static func lookup(_ bundleId: String) -> (name: String, icon: NSImage)? {
        if let hit = cache[bundleId] { return hit }
        let info = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId).map { url in
            (name: FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""),
             icon: NSWorkspace.shared.icon(forFile: url.path))
        }
        cache[bundleId] = info
        return info
    }
}

struct DrawerView: View {
    @ObservedObject var model: DrawerModel

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: model.notchSize.height)
            if model.expanded { content.transition(.opacity) }
        }
        .frame(width: model.expanded ? DrawerModel.width : model.notchSize.width,
               height: model.expanded ? model.expandedHeight : model.notchSize.height,
               alignment: .top)
        .background(.black)
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 14, bottomTrailingRadius: 14))
        .frame(width: DrawerModel.width, height: DrawerModel.maxHeight, alignment: .top)
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: model.expanded)
        .animation(.default, value: model.expandedHeight)
    }

    @ViewBuilder private var content: some View {
        let rows = model.rows
        VStack(spacing: 0) {
            Spacer().frame(height: 8)
            if !model.snapshot.trusted {
                message("Notchbar needs Accessibility access to read the menu bar.")
                Button("Open Accessibility Settings") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.blue)
                .frame(height: DrawerModel.messageHeight)
            } else if rows.isEmpty {
                message(model.snapshot.problem ?? "Nothing is hidden on this display.")
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(rows) { row in
                            RowView(row: row) { model.onActivate(row) }
                        }
                    }
                }
                .scrollIndicators(.never)
            }
            Spacer(minLength: 6)
            footer
        }
        .font(.system(size: 12))
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(.white.opacity(0.6))
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: DrawerModel.messageHeight)
    }

    private var footer: some View {
        HStack {
            if model.snapshot.trusted {
                Text("\(model.snapshot.hidden.count) hidden")
            }
            Spacer()
            Button("Quit") { NSApp.terminate(nil) }.buttonStyle(.plain)
        }
        .foregroundStyle(.white.opacity(0.45))
        .font(.system(size: 11))
        .padding(.horizontal, 8)
        .frame(height: DrawerModel.footerHeight)
    }
}

private struct RowView: View {
    let row: DrawerRow
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        if !row.isClickable {
            label
        } else {
            Button(action: action) {
                label
                    .background(.white.opacity(hovering ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 7))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
        }
    }

    private var label: some View {
        HStack(spacing: 8) {
            Group {
                if let icon = row.icon {
                    Image(nsImage: icon).resizable()
                } else {
                    Image(systemName: "dot.radiowaves.left.and.right").foregroundStyle(.white.opacity(0.6))
                }
            }
            .frame(width: 18, height: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.name).lineLimit(1)
                if let detail = row.detail {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Text(row.text)
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.65))
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .frame(height: row.height)
        .accessibilityElement(children: .combine)
    }
}
