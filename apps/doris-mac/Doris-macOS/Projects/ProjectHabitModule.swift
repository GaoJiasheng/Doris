import SwiftUI
import SwiftData
import DorisCore
import DorisUI

/// A project's 习惯: round ring (tap = the obvious mark for its cadence),
/// title, cadence, the last 7 days, and a one-line summary. Click a row
/// for the habit's page.
struct ProjectHabitModule: View {
    let project: Folder
    let onOpen: (Note) -> Void
    @ObservedObject private var lang = LanguageSettings.shared
    @Environment(\.modelContext) private var ctx
    @Query private var items: [Note]
    @Query(filter: #Predicate<HabitCheck> { $0.voidedAt == nil }) private var checks: [HabitCheck]
    @State private var adding = false
    @State private var addingTo = ""

    init(project: Folder, onOpen: @escaping (Note) -> Void) {
        self.project = project
        self.onOpen = onOpen
        let id = project.id
        _items = Query(filter: #Predicate<Note> { $0.folder?.id == id && $0.deletedAt == nil && !$0.archived })
    }

    private var habits: [Note] { ProjectEdit.ordered(items.filter { $0.isHabit && !$0.isTrashed }) }

    var body: some View {
        let byHabit = ProjectEdit.checksByHabit(checks)
        let stats = Dictionary(uniqueKeysWithValues: habits.map {
            ($0.id, HabitStats.compute(habit: $0, checks: byHabit[$0.id] ?? []))
        })
        let counted = habits.filter { $0.cadence != .whenever }
        let ok = counted.filter { stats[$0.id]?.satisfiedToday == true }.count

        VStack(alignment: .leading, spacing: 6) {
            ProjectSectionHeader(title: L("HABITS", "习惯"),
                                 detail: counted.isEmpty ? nil : L("today \(ok) / \(counted.count)", "今天 \(ok) / \(counted.count)"),
                                 tint: CyberPalette.neonCyan)
            .padding(.bottom, 2)

            if habits.isEmpty {
                Text(L("Habits are the things you do by the day — daily, a few times a week, when the moment comes, or a line you hold. None of them is required.",
                       "习惯是按天来的事：每天、每周几次、遇到时，或者一条要守住的线。都是可选的，不打卡也没关系。"))
                    .font(.system(size: 12))
                    .foregroundStyle(.primary.opacity(0.45))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 4)
            }

            // With to-dos on, a new group waits to be filled there.
            ForEach(project.itemGroups(habits, siblings: habits)
                .filter { !$0.items.isEmpty || !project.todosEnabled }) { g in
                if !g.name.isEmpty {
                    ProjectGroupBar(project: project, name: g.name, count: g.items.count,
                                    tint: ProjectTint.color(for: project),
                                    onAdd: { addingTo = g.name; adding = true },
                                    onDropItem: { ProjectEdit.drop($0, into: g.name, of: project, habit: true, ctx) })
                }
                ForEach(g.items) { h in
                    if let s = stats[h.id] { HabitRow(habit: h, stats: s) { onOpen(h) } }
                }
            }

            HStack(spacing: 8) {
            Button { addingTo = ""; adding = true } label: {
                HStack(spacing: 4) {
                    Image(systemName: "plus").font(.system(size: 10, weight: .bold))
                    Text(L("Add habit", "添加习惯")).font(.caption2.weight(.medium))
                }
                .foregroundStyle(CyberPalette.neonCyan)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(CyberPalette.neonCyan.opacity(0.10)))
                .overlay(Capsule().stroke(CyberPalette.neonCyan.opacity(0.35), lineWidth: 0.6))
            }
            .buttonStyle(.plain)
            .popover(isPresented: $adding, arrowEdge: .bottom) {
                NewProjectItemForm(project: project, initialKind: .habit, group: addingTo) { _ in adding = false }
            }
            if !project.todosEnabled { NewGroupButton(project: project) }
            }
            .padding(.top, 6)
        }
    }
}

/// One habit in the project list.
struct HabitRow: View {
    let habit: Note
    let stats: HabitStats
    let onOpen: () -> Void
    @Environment(\.modelContext) private var ctx
    @State private var hovering = false
    /// A narrow row drops the dots and the cadence chip before the title.
    @State private var narrow = false

    var body: some View {
        HStack(spacing: 12) {
            Button {
                HabitStore.primaryTap(habit, in: ctx)
            } label: {
                HabitRing(state: stats.today).contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help(HabitText.primaryHelp(habit))

            Button(action: onOpen) {
                HStack(spacing: 12) {
                    Text(habit.title.isEmpty ? L("Untitled", "未命名") : habit.title)
                        .font(.system(size: 13.5))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !narrow {
                    Text(HabitText.cadenceChip(habit))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.primary.opacity(0.7))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.07)))
                        .fixedSize()
                    HabitDots(days: stats.days)
                    }
                    Text(stats.summary(for: habit))
                        .font(.system(size: 11.5))
                        .foregroundStyle(HabitText.summaryTint(habit, stats))
                        .lineLimit(1)
                        .fixedSize()
                        .frame(minWidth: 92, alignment: .trailing)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(CyberPalette.neonCyan.opacity(hovering ? 0.08 : 0.04)))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
            .strokeBorder(CyberPalette.neonCyan.opacity(0.12), lineWidth: 0.8))
        .onHover { hovering = $0 }
        .onGeometryChange(for: Bool.self) { $0.size.width < 560 } action: { narrow = $0 }
        .draggable(habit.id.uuidString)
        .contextMenu {
            Button(L("Open", "打开")) { onOpen() }
            if habit.cadence == .whenever {
                Button(L("Did it", "做到了")) { HabitStore.mark(habit, delta: 1, in: ctx) }
                Button(L("Didn't", "没做到")) { HabitStore.mark(habit, delta: -1, in: ctx) }
            }
            Divider()
            MoveToGroupMenu(note: habit)
            Button(L("Move to trash", "移到回收站"), role: .destructive) { ProjectEdit.trash(habit, ctx) }
        }
    }
}

/// Copy shared by the habit views.
@MainActor
enum HabitText {
    /// 「每天」, 「每周 3 次」, 「遇到时」, 「守住」.
    static func cadenceChip(_ h: Note) -> String {
        h.cadence == .weekly ? L("\(max(1, h.weeklyTarget))× a week", "每周 \(max(1, h.weeklyTarget)) 次") : h.cadence.label
    }

    static func primaryHelp(_ h: Note) -> String {
        switch h.cadence {
        case .daily:    return L("Did it today (click again to undo)", "今天做到了（再点撤销）")
        case .weekly:   return L("Mark today (click again to undo)", "记今天一次（再点撤销）")
        case .whenever: return L("Did it (click again to undo)", "做到了（再点撤销）")
        case .keep:     return L("Broke it today (click again to undo)", "今天破了（再点撤销）")
        }
    }

    static func summaryTint(_ h: Note, _ s: HabitStats) -> Color {
        if s.today == .missed { return CyberPalette.neonPink }
        if h.cadence == .keep { return ProjectTint.orange }
        if s.satisfiedToday && h.cadence != .whenever { return CyberPalette.neonCyan }
        return .primary.opacity(0.55)
    }
}
