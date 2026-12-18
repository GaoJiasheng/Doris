import SwiftUI
import SwiftData
import DorisCore
import DorisUI

/// One project: a segmented control over its enabled modules (待办 · 习惯 ·
/// 复盘 · 原则), the module below, and a + for new to-dos / habits.
struct ProjectDetailScreen: View {
    @Bindable var project: Folder
    @ObservedObject private var lang = LanguageSettings.shared
    @Environment(\.modelContext) private var ctx

    @Query(filter: #Predicate<Note> { !$0.archived && $0.deletedAt == nil })
    private var notes: [Note]

    @Query(filter: #Predicate<HabitCheck> { $0.voidedAt == nil })
    private var checks: [HabitCheck]

    // Only `isProject` in the predicate (a longer one overwhelms the type
    // checker); live ones picked in memory.
    @Query(filter: #Predicate<Folder> { $0.isProject }, sort: [SortDescriptor(\Folder.position)])
    private var allProjects: [Folder]
    private var projects: [Folder] { allProjects.filter(\.isLiveProject) }

    @State private var picked: ProjectModule?
    @State private var newItem: NewItemRequest?
    @State private var scheduling: Note?
    @State private var showDone = false

    private var modules: [ProjectModule] { ProjectModule.enabled(in: project) }
    private var current: ProjectModule {
        if let picked, modules.contains(picked) { return picked }
        return modules.first ?? .todos
    }

    private var items: [Note] { notes.filter { $0.folder?.id == project.id } }
    private var todos: [Note] { items.filter { !$0.isHabit } }
    private var habits: [Note] { items.filter(\.isHabit) }

    /// "" (no group) first, then the project's groups in order. An item
    /// whose group was removed falls back to "".
    private var groups: [String] { [""] + project.sections }
    private func group(of n: Note) -> String {
        project.sections.contains(n.projectSection) ? n.projectSection : ""
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                if modules.count > 1 {
                    Picker(L("Module", "模块"), selection: Binding(get: { current }, set: { picked = $0 })) {
                        ForEach(modules) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                switch current {
                case .todos:      todosSection
                case .habits:     habitsSection
                case .review:     ReviewModuleView(project: project)
                case .principles: PrinciplesEditor(project: project)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 110)
        }
        .readableContentWidth(760)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background { CyberBackground().ignoresSafeArea() }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: ProjectRoute.settings(project.id)) {
                    Image(systemName: "ellipsis.circle")
                        .foregroundStyle(.primary.opacity(0.75))
                }
                .accessibilityLabel(L("Project settings", "项目设置"))
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if current == .todos || current == .habits {
                Button {
                    newItem = NewItemRequest(kind: current == .habits ? .habit : .todo)
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(.black.opacity(0.85))
                        .frame(width: 56, height: 56)
                        .background(Circle().fill(CyberPalette.neonCyan))
                        .shadow(color: CyberPalette.neonCyan.opacity(0.35), radius: 12, y: 4)
                }
                .padding(.trailing, 20)
                .padding(.bottom, 24)
                .accessibilityLabel(L("New", "新建"))
            }
        }
        .sheet(item: $newItem) { req in
            NewProjectItemSheet(project: project, kind: req.kind)
        }
        .sheet(item: $scheduling) { ScheduleSheet(note: $0) }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(project.tint)
                .frame(width: 14, height: 14)
            Text(project.displayName)
                .font(.system(size: 24, weight: .heavy, design: .rounded))
                .foregroundStyle(.primary)
                .lineLimit(2)
        }
    }

    // MARK: - To-dos

    @ViewBuilder
    private var todosSection: some View {
        let open = todos.filter { !$0.done }
        let done = todos.filter(\.done).sorted { ($0.completedAt ?? $0.updatedAt) > ($1.completedAt ?? $1.updatedAt) }
        if todos.isEmpty {
            moduleEmpty(icon: "checklist",
                        text: L("No to-dos yet. Tap + to add one — give it a date and it also shows in 待办.",
                                "还没有待办。点 + 加一条；排了日期就会同时出现在「待办」里。"))
        }
        ForEach(groups, id: \.self) { g in
            let rows = open.filter { group(of: $0) == g }.sorted(by: Self.manual)
            if !rows.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    if !g.isEmpty { ProjectGroupHeader(title: g, tint: project.tint) }
                    ForEach(rows) { todoRow($0) }
                }
            }
        }
        if !done.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { showDone.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: showDone ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                        ProjectGroupHeader(title: L("Done \(done.count)", "已完成 \(done.count)"),
                                           tint: CyberPalette.doneAccent)
                    }
                    .foregroundStyle(CyberPalette.doneAccent)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if showDone {
                    ForEach(done) { todoRow($0) }
                }
            }
            .padding(.top, 4)
        }
    }

    static func manual(_ a: Note, _ b: Note) -> Bool {
        if a.order != b.order { return a.order < b.order }
        return a.createdAt < b.createdAt
    }

    private func todoRow(_ n: Note) -> some View {
        HStack(spacing: 10) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { n.setDone(!n.done) }
                try? ctx.save()
            } label: {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(n.done ? CyberPalette.doneAccent : .primary.opacity(0.45), lineWidth: 1.5)
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(n.done ? CyberPalette.doneAccent : .clear))
                    .overlay {
                        if n.done {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .heavy))
                                .foregroundStyle(.black.opacity(0.7))
                        }
                    }
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(n.done ? L("Mark as not done", "标为未完成") : L("Mark as done", "标为已完成"))

            NavigationLink(value: ProjectRoute.todo(n.id)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(n.title.isEmpty ? L("Untitled", "无标题") : n.title)
                        .font(.system(size: 15))
                        .strikethrough(n.done, color: CyberPalette.doneAccent)
                        .foregroundStyle(n.done ? Color.primary.opacity(0.45) : Color.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    if let p = n.checklistProgress {
                        Text(L("Sub-tasks \(p.done)/\(p.total)", "子任务 \(p.done)/\(p.total)"))
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(.primary.opacity(0.5))
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            dateButton(n)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(ProjectRowBackground())
        .contextMenu { todoMenu(n) }
    }

    @ViewBuilder
    private func dateButton(_ n: Note) -> some View {
        Button { scheduling = n } label: {
            if let due = n.dueDate {
                let color = dueColor(due, done: n.done)
                Text(dueLabel(due))
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(color)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 7).fill(color.opacity(0.12)))
            } else if !n.done {
                Text(L("Schedule", "排期"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary.opacity(0.55))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .overlay(
                        RoundedRectangle(cornerRadius: 7)
                            .strokeBorder(.primary.opacity(0.3), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                    )
            }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func todoMenu(_ n: Note) -> some View {
        Button {
            n.setDone(!n.done)
            try? ctx.save()
        } label: {
            Label(n.done ? L("Mark as not done", "标为未完成") : L("Mark as done", "标为已完成"),
                  systemImage: n.done ? "circle" : "checkmark.circle.fill")
        }
        Button { scheduling = n } label: {
            Label(n.dueDate == nil ? L("Schedule", "排期") : L("Change date", "改日期"), systemImage: "calendar")
        }
        if !project.sections.isEmpty {
            Menu {
                ForEach(groups, id: \.self) { g in
                    Button {
                        n.projectSection = g
                        n.touch()
                        try? ctx.save()
                    } label: {
                        if group(of: n) == g { Label(groupTitle(g), systemImage: "checkmark") } else { Text(groupTitle(g)) }
                    }
                }
            } label: { Label(L("Move to group", "移到分组"), systemImage: "folder") }
        }
        MoveToProjectMenu(note: n, projects: projects)
        Divider()
        Button {
            n.archive()
            try? ctx.save()
        } label: { Label(L("Archive", "归档"), systemImage: "archivebox") }
        Button(role: .destructive) { ProjectOps.trash(n, in: ctx) } label: {
            Label(L("Move to Trash", "移到废纸篓"), systemImage: "trash")
        }
    }

    private func groupTitle(_ g: String) -> String { g.isEmpty ? L("No group", "不分组") : g }

    private func dueColor(_ due: Date, done: Bool) -> Color {
        if done { return CyberPalette.doneAccent }
        let cal = Calendar.current
        if cal.startOfDay(for: due) < cal.startOfDay(for: Date()) { return CyberPalette.overdueAccent }
        if cal.isDateInToday(due) { return CyberPalette.todayAccent }
        return CyberPalette.neonCyan
    }

    private func dueLabel(_ due: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(due) { return L("Today", "今天") }
        if cal.isDateInTomorrow(due) { return L("Tomorrow", "明天") }
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: Date()), to: cal.startOfDay(for: due)).day ?? 0
        if days > 0 && days < 7 { return due.formatted(.dateTime.weekday(.abbreviated)) }
        return due.formatted(.dateTime.month(.defaultDigits).day())
    }

    // MARK: - Habits

    @ViewBuilder
    private var habitsSection: some View {
        let byHabit = checks.byHabit()
        if habits.isEmpty {
            moduleEmpty(icon: "circle.dashed",
                        text: L("No habits yet. Tap + to add one: daily, N times a week, when it comes up, or one to keep.",
                                "还没有习惯。点 + 加一个：每天、每周 N 次、遇到时、或者守住。"))
        }
        ForEach(groups, id: \.self) { g in
            let rows = habits.filter { group(of: $0) == g }.sorted(by: Self.manual)
            if !rows.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    if !g.isEmpty { ProjectGroupHeader(title: g, tint: project.tint) }
                    ForEach(rows) { h in
                        HabitRow(habit: h, stats: HabitStats.compute(habit: h, checks: byHabit[h.id] ?? []))
                            .contextMenu {
                                if !project.sections.isEmpty {
                                    Menu {
                                        ForEach(groups, id: \.self) { g in
                                            Button(groupTitle(g)) {
                                                h.projectSection = g
                                                h.touch()
                                                try? ctx.save()
                                            }
                                        }
                                    } label: { Label(L("Move to group", "移到分组"), systemImage: "folder") }
                                }
                                Button(role: .destructive) { ProjectOps.trash(h, in: ctx) } label: {
                                    Label(L("Delete habit", "删除习惯"), systemImage: "trash")
                                }
                            }
                    }
                }
            }
        }
    }

    private func moduleEmpty(icon: String, text: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 30))
                .foregroundStyle(project.tint.opacity(0.5))
            Text(text)
                .font(.system(size: 14))
                .foregroundStyle(.primary.opacity(0.5))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .padding(.horizontal, 12)
    }
}

/// Which kind of item the + sheet starts on.
struct NewItemRequest: Identifiable {
    let kind: ProjectItemKind
    var id: String { kind.rawValue }
}

// MARK: - Habit row

/// Ring (the cadence's primary tap), title, cadence chip, last 7 days and
/// the summary line. The rest of the row opens the habit.
struct HabitRow: View {
    let habit: Note
    let stats: HabitStats
    @Environment(\.modelContext) private var ctx

    var body: some View {
        HStack(spacing: 12) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { HabitStore.primaryTap(habit, in: ctx) }
            } label: {
                HabitRing(state: stats.today, tint: habit.project?.tint ?? CyberPalette.neonCyan, size: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("Check \(habit.title)", "打卡 \(habit.title)"))

            NavigationLink(value: ProjectRoute.habit(habit.id)) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(habit.title.isEmpty ? L("Untitled", "无标题") : habit.title)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        CadenceChip(habit: habit)
                    }
                    HStack(spacing: 8) {
                        HabitDots(days: stats.days, tint: habit.project?.tint ?? CyberPalette.neonCyan)
                        Text(stats.summary(for: habit))
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(.primary.opacity(0.5))
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.primary.opacity(0.25))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(ProjectRowBackground(tint: CyberPalette.neonCyan))
    }
}

// MARK: - Move to project

/// 「移到项目」 ▸ project names + 「不属于项目」. Shared by the 待办 list,
/// the project screen and the task editor.
struct MoveToProjectMenu: View {
    let note: Note
    let projects: [Folder]
    @Environment(\.modelContext) private var ctx

    var body: some View {
        let targets = projects.filter { $0.isLiveProject && $0.todosEnabled }
        if !targets.isEmpty || note.project != nil {
            Menu {
                ForEach(targets) { p in
                    Button {
                        ProjectOps.move(note, to: p, in: ctx)
                    } label: {
                        if note.project?.id == p.id {
                            Label(p.displayName, systemImage: "checkmark")
                        } else {
                            Text(p.displayName)
                        }
                    }
                }
                if note.project != nil {
                    Divider()
                    Button(L("Not in a project", "不属于项目")) {
                        ProjectOps.move(note, to: nil, in: ctx)
                    }
                }
            } label: {
                Label(L("Move to project", "移到项目"), systemImage: "square.stack.3d.up")
            }
        }
    }
}
