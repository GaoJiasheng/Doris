import SwiftUI
import DorisCore

/// How each to-do section is drawn — the same pink / violet the Today page
/// uses for its 置顶 and 长期 areas, so a task reads as the same kind there
/// and in the list.
public extension TodoGroup {
    @MainActor var title: String {
        switch self {
        case .pinned:   return L("Pinned", "置顶")
        case .longTerm: return L("Long-term", "长期")
        case .daily:    return L("Day-to-day", "日常")
        }
    }

    var symbol: String {
        switch self {
        case .pinned:   return "pin.fill"
        case .longTerm: return "infinity"
        case .daily:    return "list.bullet"
        }
    }

    var tint: Color {
        switch self {
        case .pinned:   return CyberPalette.neonPink
        case .longTerm: return Color(red: 0.62, green: 0.51, blue: 1.0)
        case .daily:    return Color.primary.opacity(0.5)
        }
    }
}

/// The one-line header above a section of the Active to-do list: icon,
/// name, how many are still open, a hairline and a chevron. Deliberately
/// quieter than the Today page's headers; the list is dense and the rows
/// are what matter. Click to fold the section; drop a row on it to move
/// that task to the top of the section.
public struct TodoSectionHeader: View {
    public let group: TodoGroup
    public let openCount: Int
    public let collapsed: Bool
    public var onToggle: () -> Void
    public var onDropNote: (UUID) -> Void

    @ObservedObject private var lang = LanguageSettings.shared
    @State private var hovering = false
    @State private var isDropTarget = false

    public init(group: TodoGroup, openCount: Int, collapsed: Bool,
                onToggle: @escaping () -> Void,
                onDropNote: @escaping (UUID) -> Void = { _ in }) {
        self.group = group
        self.openCount = openCount
        self.collapsed = collapsed
        self.onToggle = onToggle
        self.onDropNote = onDropNote
    }

    public var body: some View {
        let tint = group.tint
        let m = Metrics.current
        Button(action: onToggle) {
            HStack(spacing: m.spacing) {
                Image(systemName: group.symbol)
                    .font(.system(size: m.icon, weight: .bold))
                    // Same slot width as the row's leading icon, so the
                    // header icon sits right above the rows' pins.
                    .frame(width: m.slot)
                Text(group.title)
                    .font(.system(size: m.title, weight: .semibold))
                    .fixedSize()
                Text("\(openCount)")
                    .font(.system(size: m.count, weight: .medium).monospacedDigit())
                    .opacity(0.6)
                Rectangle()
                    .fill(tint.opacity(0.18))
                    .frame(height: 0.5)
                Image(systemName: "chevron.down")
                    .font(.system(size: m.chevron, weight: .bold))
                    .rotationEffect(.degrees(collapsed ? -90 : 0))
                    .opacity(hovering || collapsed ? 0.9 : 0.45)
                    .frame(width: m.slot)
            }
            .foregroundStyle(tint)
            .padding(.horizontal, m.hPad)
            .padding(.vertical, m.vPad)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(isDropTarget ? tint.opacity(0.14)
                          : hovering ? Color.primary.opacity(0.04) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeInOut(duration: 0.15), value: collapsed)
        .help(collapsed ? L("Expand", "展开") : L("Collapse", "折叠"))
        .dropDestination(for: String.self) { items, _ in
            guard let raw = items.first, let id = UUID(uuidString: raw) else { return false }
            onDropNote(id)
            return true
        } isTargeted: { isDropTarget = $0 }
    }

    /// The Mac list is dense (pointer, 11pt rows); on the iPhone the header
    /// is a tap target between card rows, so it gets text at the size of
    /// the rows' captions and enough height for a thumb, with the icon
    /// slot as wide as the card's leading icon so the two line up.
    private struct Metrics {
        let spacing, icon, slot, title, count, chevron, hPad, vPad: CGFloat

        #if os(iOS)
        static let current = Metrics(spacing: 6, icon: 11, slot: 22, title: 13, count: 12,
                                     chevron: 10, hPad: 12, vPad: 10)
        #else
        static let current = Metrics(spacing: 5, icon: 9, slot: 16, title: 11, count: 10,
                                     chevron: 8, hPad: 8, vPad: 4)
        #endif
    }
}
