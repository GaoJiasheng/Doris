import SwiftUI
import SwiftData
import DorisCore

/// 「移到分组」 ▸ the groups of the item's project. Shows nothing when the
/// project has none.
public struct MoveToGroupMenu: View {
    let note: Note
    @Environment(\.modelContext) private var ctx

    public init(note: Note) { self.note = note }

    public var body: some View {
        if let p = note.project, !p.sections.isEmpty {
            Menu {
                ForEach([""] + p.sections, id: \.self) { name in
                    Button {
                        note.projectSection = name
                        note.touch()
                        try? ctx.save()
                    } label: {
                        let title = name.isEmpty ? L("No group", "不分组") : name
                        if p.groupName(of: note) == name { Label(title, systemImage: "checkmark") } else { Text(title) }
                    }
                }
            } label: {
                Label(L("Move to group", "移到分组"), systemImage: "folder")
            }
        }
    }
}

/// A group's title line on the project page: name, count, + and a menu to
/// rename, reorder or delete it in place. Items can be dropped on it.
public struct ProjectGroupBar: View {
    let project: Folder
    let name: String
    let count: Int
    let tint: Color
    let onAdd: () -> Void
    /// Takes a dragged item's id; nil where nothing can be dragged.
    let onDropItem: ((UUID) -> Bool)?
    @Environment(\.modelContext) private var ctx
    @State private var renaming = false
    @State private var draft = ""
    @State private var targeted = false

    public init(project: Folder, name: String, count: Int, tint: Color,
                onAdd: @escaping () -> Void, onDropItem: ((UUID) -> Bool)? = nil) {
        self.project = project
        self.name = name
        self.count = count
        self.tint = tint
        self.onAdd = onAdd
        self.onDropItem = onDropItem
    }

    #if os(macOS)
    private let fontSize: CGFloat = 12, hit: CGFloat = 20
    #else
    private let fontSize: CGFloat = 13, hit: CGFloat = 34
    #endif

    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                // The project's colour as a mark, not as the text: bright
                // ones can't be read on the light theme.
                Capsule().fill(tint).frame(width: 3, height: fontSize)
                Text(name)
                    .font(.system(size: fontSize, weight: .bold))
                    .foregroundStyle(.primary.opacity(0.8))
                    .lineLimit(1)
                Text("\(count)")
                    .font(.system(size: fontSize - 1, weight: .medium).monospacedDigit())
                    .foregroundStyle(.primary.opacity(0.4))
                Rectangle().fill(tint.opacity(0.22)).frame(height: 0.6)
                Button(action: onAdd) { icon("plus") }
                    .buttonStyle(.plain)
                    .help(L("Add to “\(name)”", "添加到「\(name)」"))
                    .accessibilityLabel(L("Add to \(name)", "添加到「\(name)」"))
                Menu { actions } label: { icon("ellipsis") }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel(L("Group options", "分组选项"))
            }
            if count == 0 {
                Text(emptyHint)
                    .font(.system(size: fontSize - 0.5))
                    .foregroundStyle(.primary.opacity(0.38))
                    .padding(.bottom, 4)
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 8)
        .contentShape(Rectangle())
        .background(RoundedRectangle(cornerRadius: 8).fill(tint.opacity(targeted ? 0.14 : 0)))
        .contextMenu { actions }
        .modifier(DropItem(action: onDropItem, targeted: $targeted))
        .alert(L("Rename group", "重命名分组"), isPresented: $renaming) {
            TextField(L("Name", "名称"), text: $draft)
            Button(L("Cancel", "取消"), role: .cancel) {}
            Button(L("Save", "保存")) {
                if project.renameGroup(name, to: draft) { try? ctx.save() }
            }
        }
    }

    private var emptyHint: String {
        onDropItem == nil
            ? L("Nothing here. Tap + to add, or long-press an item to move it here.", "这里还没有内容。点 + 添加，或长按其他条目移过来。")
            : L("Nothing here. Click + to add, or drag an item onto this line.", "这里还没有内容。点 + 添加，或把条目拖到这一行。")
    }

    @ViewBuilder
    private var actions: some View {
        let list = project.sections
        let i = list.firstIndex(of: name) ?? 0
        Button { draft = name; renaming = true } label: { Label(L("Rename…", "重命名…"), systemImage: "pencil") }
        Button { change { project.moveGroup(name, by: -1) } } label: { Label(L("Move up", "上移"), systemImage: "arrow.up") }
            .disabled(i == 0)
        Button { change { project.moveGroup(name, by: 1) } } label: { Label(L("Move down", "下移"), systemImage: "arrow.down") }
            .disabled(i >= list.count - 1)
        Divider()
        Button(role: .destructive) { change { project.deleteGroup(name) } } label: {
            Label(L("Delete group (keep its items)", "删除分组（保留里面的内容）"), systemImage: "trash")
        }
    }

    private func change(_ edit: () -> Void) {
        withAnimation(.easeInOut(duration: 0.15)) { edit() }
        try? ctx.save()
    }

    private func icon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: fontSize - 1, weight: .semibold))
            .foregroundStyle(.primary.opacity(0.5))
            .frame(width: hit, height: hit)
            .contentShape(Rectangle())
    }

    private struct DropItem: ViewModifier {
        let action: ((UUID) -> Bool)?
        @Binding var targeted: Bool

        func body(content: Content) -> some View {
            if let action {
                content.dropDestination(for: String.self) { items, _ in
                    guard let raw = items.first, let id = UUID(uuidString: raw) else { return false }
                    return action(id)
                } isTargeted: { targeted = $0 }
            } else {
                content
            }
        }
    }
}

/// 「新分组」 on the project page itself.
public struct NewGroupButton: View {
    let project: Folder
    @Environment(\.modelContext) private var ctx
    @State private var asking = false
    @State private var draft = ""

    public init(project: Folder) { self.project = project }

    public var body: some View {
        Button { draft = ""; asking = true } label: {
            HStack(spacing: 4) {
                Image(systemName: "folder.badge.plus").font(.system(size: 10, weight: .semibold))
                Text(L("New group", "新分组")).font(.caption2.weight(.medium))
            }
            .foregroundStyle(.primary.opacity(0.6))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.primary.opacity(0.05)))
            .overlay(Capsule().stroke(Color.primary.opacity(0.18), lineWidth: 0.6))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .alert(L("New group", "新分组"), isPresented: $asking) {
            TextField(L("Name", "名称"), text: $draft)
            Button(L("Cancel", "取消"), role: .cancel) {}
            Button(L("Add", "添加")) {
                if project.addGroup(draft) { try? ctx.save() }
            }
        } message: {
            Text(L("Groups split this project's to-dos and habits.", "用来把这个项目里的待办和习惯分开放。"))
        }
    }
}
