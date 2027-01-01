import SwiftUI
import SwiftData
import DorisCore
import DorisUI

/// The 项目 tab: live projects (sorted by `position`) with their modules
/// and a short status, a 「新建项目」 sheet, and the archived ones folded at
/// the bottom. Tapping a project pushes `ProjectDetailScreen`.
struct ProjectsScreen: View {
    @ObservedObject private var lang = LanguageSettings.shared
    @ObservedObject private var router = ProjectRouter.shared
    @Environment(\.modelContext) private var ctx

    @Query(filter: #Predicate<Folder> { $0.isProject }, sort: [SortDescriptor(\Folder.position)])
    private var allProjects: [Folder]
    /// Not deleted (live + archived).
    private var projects: [Folder] { allProjects.filter { $0.deletedAt == nil } }

    /// Live notes — projects' items read from here so the stats refresh.
    @Query(filter: #Predicate<Note> { !$0.archived && $0.deletedAt == nil })
    private var notes: [Note]

    @Query(filter: #Predicate<HabitCheck> { $0.voidedAt == nil })
    private var checks: [HabitCheck]

    @Query(filter: #Predicate<ReviewEntry> { $0.deletedAt == nil })
    private var reviews: [ReviewEntry]

    @State private var path = NavigationPath()
    @State private var showingNew = false
    @State private var showArchived = false
    @State private var confirmDelete: Folder?
    @State private var openArchived: HistoryTarget?

    private var live: [Folder] { projects.filter(\.isLiveProject) }
    private var archived: [Folder] { projects.filter { $0.archivedAt != nil } }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if live.isEmpty {
                        emptyState
                    }
                    ForEach(live) { p in
                        NavigationLink(value: ProjectRoute.project(p.id)) {
                            ProjectCard(project: p, stats: stats(for: p))
                        }
                        .buttonStyle(.plain)
                        .contextMenu { menu(for: p) }
                    }
                    if !archived.isEmpty {
                        archivedSection
                    }
                    GuideHint(topic: .projects)
                        .padding(.top, 16)
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 40)
            }
            .readableContentWidth(760)
            .scrollContentBackground(.hidden)
            .background { CyberBackground().ignoresSafeArea() }
            .navigationTitle(L("Projects", "项目"))
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showingNew = true } label: {
                        Image(systemName: "plus.circle.fill")
                            .foregroundStyle(CyberPalette.neonCyan)
                    }
                    .accessibilityLabel(L("New project", "新建项目"))
                }
            }
            .navigationDestination(for: ProjectRoute.self) { ProjectDestination(route: $0) }
        }
        .sheet(item: $openArchived) { ArchivedNotesSheet(start: $0) }
        .sheet(isPresented: $showingNew) {
            NewProjectSheet(position: (projects.map(\.position).max() ?? -1) + 1) { p in
                path.append(ProjectRoute.project(p.id))
            }
        }
        .alert(L("Delete this project?", "删除这个项目？"),
               isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } })) {
            Button(L("Delete", "删除"), role: .destructive) {
                if let p = confirmDelete {
                    p.trashProject()
                    try? ctx.save()
                    ProjectNotifier.sync(in: ctx)
                }
                confirmDelete = nil
            }
            Button(L("Cancel", "取消"), role: .cancel) { confirmDelete = nil }
        } message: {
            Text(L("The project and everything in it go to the Trash.", "项目和里面的所有内容会移到废纸篓。"))
        }
        .onAppear(perform: consumePending)
        .onChange(of: router.pendingProject) { _, _ in consumePending() }
        .onChange(of: router.popToRoot) { _, _ in path = NavigationPath() }
    }

    private func consumePending() {
        guard let id = router.pendingProject else { return }
        router.pendingProject = nil
        var p = NavigationPath()
        p.append(ProjectRoute.project(id))
        path = p
    }

    // MARK: - Stats

    private func stats(for p: Folder) -> ProjectCard.Stats {
        let items = notes.filter { $0.folder?.id == p.id }
        let todos = items.filter { !$0.isHabit }
        let habits = items.filter(\.isHabit)
        let byHabit = checks.byHabit()
        let counted = habits.filter { $0.cadence != .whenever }
        let satisfied = counted.filter {
            HabitStats.compute(habit: $0, checks: byHabit[$0.id] ?? []).satisfiedToday
        }.count
        let today = DayKey.of(Date())
        let pending = p.reviewEnabled && !reviews.contains { $0.projectID == p.id && $0.day == today }
        return .init(todosDone: todos.filter(\.done).count, todosTotal: todos.count,
                     scheduled: todos.filter { $0.dueDate != nil && !$0.done }.count,
                     habitsDone: satisfied, habitsTotal: counted.count,
                     reviewPending: pending)
    }

    // MARK: - Menu

    @ViewBuilder
    private func menu(for p: Folder) -> some View {
        let idx = live.firstIndex(where: { $0.id == p.id }) ?? 0
        if idx > 0 {
            Button { move(p, by: -1) } label: { Label(L("Move up", "上移"), systemImage: "arrow.up") }
        }
        if idx < live.count - 1 {
            Button { move(p, by: 1) } label: { Label(L("Move down", "下移"), systemImage: "arrow.down") }
        }
        Button {
            path.append(ProjectRoute.settings(p.id))
        } label: { Label(L("Project settings", "项目设置"), systemImage: "slider.horizontal.3") }
        Divider()
        Button {
            p.archiveProject()
            try? ctx.save()
            ProjectNotifier.sync(in: ctx)
        } label: { Label(L("Archive", "归档"), systemImage: "archivebox") }
        Button(role: .destructive) { confirmDelete = p } label: {
            Label(L("Delete", "删除"), systemImage: "trash")
        }
    }

    /// Swap with the neighbour, renumbering every live project so equal
    /// legacy positions can't tie.
    private func move(_ p: Folder, by delta: Int) {
        var list = live
        guard let i = list.firstIndex(where: { $0.id == p.id }) else { return }
        let j = i + delta
        guard list.indices.contains(j) else { return }
        list.swapAt(i, j)
        let now = Date()
        for (n, f) in list.enumerated() where f.position != n {
            f.position = n
            f.updatedAt = now
        }
        try? ctx.save()
    }

    // MARK: - Archived

    private var archivedSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { showArchived.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: showArchived ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                    Text(L("Archived \(archived.count)", "已归档 \(archived.count)"))
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                    Rectangle().fill(.primary.opacity(0.12)).frame(height: 0.6)
                }
                .foregroundStyle(.primary.opacity(0.5))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 12)

            if showArchived {
                ForEach(archived) { p in
                    HStack(spacing: 10) {
                        Button { openArchived = HistoryTarget(p.id) } label: {
                            HStack(spacing: 10) {
                                RoundedRectangle(cornerRadius: 3).fill(p.tint.opacity(0.6)).frame(width: 10, height: 10)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(p.displayName)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(.primary.opacity(0.7))
                                    if let at = p.archivedAt {
                                        Text(L("Archived ", "归档于 ") + DayKey.of(at))
                                            .font(.system(size: 11.5).monospacedDigit())
                                            .foregroundStyle(.primary.opacity(0.45))
                                    }
                                }
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Button(L("Restore", "恢复")) {
                            p.unarchiveProject(among: projects)
                            ProjectOps.commit(p, in: ctx)
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(CyberPalette.neonCyan)
                        .buttonStyle(.borderless)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .background(ProjectRowBackground())
                    .contextMenu {
                        Button(role: .destructive) { confirmDelete = p } label: {
                            Label(L("Delete", "删除"), systemImage: "trash")
                        }
                    }
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "square.stack.3d.up")
                .font(.system(size: 40))
                .foregroundStyle(CyberPalette.neonCyan.opacity(0.45))
            Text(L("No projects yet", "还没有项目"))
                .font(.system(size: 18, weight: .semibold, design: .rounded))
                .foregroundStyle(.primary.opacity(0.65))
            Text(L("A project holds to-dos, daily habits, an evening review and a few principles — turn on only what you need.",
                   "项目里可以放待办、按天习惯、每晚复盘和几条原则，只开你需要的。"))
                .font(.system(size: 14))
                .foregroundStyle(.primary.opacity(0.45))
                .multilineTextAlignment(.center)
            Button { showingNew = true } label: {
                Label(L("New project", "新建项目"), systemImage: "plus")
                    .font(.system(size: 15, weight: .semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(Capsule().fill(CyberPalette.neonCyan.opacity(0.15)))
                    .foregroundStyle(CyberPalette.neonCyan)
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
        .padding(.horizontal, 20)
    }
}

// MARK: - Card

private struct ProjectCard: View {
    struct Stats {
        var todosDone: Int
        var todosTotal: Int
        var scheduled: Int
        var habitsDone: Int
        var habitsTotal: Int
        var reviewPending: Bool
    }

    let project: Folder
    let stats: Stats

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(project.tint)
                    .frame(width: 12, height: 12)
                Text(project.displayName)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.3))
            }
            HStack(spacing: 6) {
                ForEach(ProjectModule.enabled(in: project)) { m in
                    Text(m.label)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(m.tint)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(m.tint.opacity(0.14)))
                }
            }
            if project.todosEnabled && stats.todosTotal > 0 {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.primary.opacity(0.08))
                        Capsule().fill(project.tint)
                            .frame(width: geo.size.width * CGFloat(stats.todosDone) / CGFloat(max(1, stats.todosTotal)))
                    }
                }
                .frame(height: 5)
            }
            HStack {
                Text(leftLine)
                Spacer(minLength: 8)
                Text(rightLine)
            }
            .font(.system(size: 12))
            .foregroundStyle(.primary.opacity(0.55))
            .lineLimit(1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background {
            ProjectRowBackground(tint: project.tint)
        }
        .contentShape(Rectangle())
    }

    private var leftLine: String {
        guard project.todosEnabled else { return "" }
        return L("To-dos \(stats.todosDone) / \(stats.todosTotal)", "待办 \(stats.todosDone) / \(stats.todosTotal)")
    }

    private var rightLine: String {
        var parts: [String] = []
        if project.habitsEnabled && stats.habitsTotal > 0 {
            parts.append(L("Habits \(stats.habitsDone) / \(stats.habitsTotal)", "今日习惯 \(stats.habitsDone) / \(stats.habitsTotal)"))
        }
        if stats.reviewPending { parts.append(L("Review tonight", "今晚复盘")) }
        if parts.isEmpty && project.todosEnabled && stats.scheduled > 0 {
            parts.append(L("\(stats.scheduled) scheduled", "\(stats.scheduled) 条已排期"))
        }
        return parts.joined(separator: " · ")
    }
}

// MARK: - New project

struct NewProjectSheet: View {
    let position: Int
    var onCreate: (Folder) -> Void

    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var theme = ThemeSettings.shared
    @State private var name = ""
    @State private var color = ProjectPalette.colors[0]
    @FocusState private var focused: Bool

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 22) {
                TextField(L("Project name", "项目名称"), text: $name)
                    .font(.title3.weight(.semibold))
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit(create)
                ColorSwatches(selection: $color)
                Text(L("It starts with to-dos only. Habits, review and principles can be switched on in its settings.",
                       "新项目只开「待办」；习惯、复盘、原则可以在项目设置里打开。"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .padding(20)
            .navigationTitle(L("New project", "新建项目"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Cancel", "取消")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Create", "创建"), action: create).disabled(trimmed.isEmpty)
                }
            }
            .background { CyberBackground().ignoresSafeArea() }
            .onAppear {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { focused = true }
            }
        }
        .preferredColorScheme(theme.mode.colorScheme)
        .presentationDetents([.medium])
    }

    private func create() {
        guard !trimmed.isEmpty else { return }
        let p = Folder.newProject(name: trimmed, colorHex: color, position: position)
        ctx.insert(p)
        try? ctx.save()
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { onCreate(p) }
    }
}

/// The project palette as tappable dots.
struct ColorSwatches: View {
    @Binding var selection: String

    var body: some View {
        HStack(spacing: 14) {
            ForEach(ProjectPalette.colors, id: \.self) { hex in
                let c = Color(hex: hex) ?? CyberPalette.neonCyan
                Button { selection = hex } label: {
                    Circle()
                        .fill(c)
                        .frame(width: 28, height: 28)
                        .overlay {
                            if selection.caseInsensitiveCompare(hex) == .orderedSame {
                                Circle().strokeBorder(.primary, lineWidth: 2.5).padding(-5)
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(hex)
            }
        }
        .padding(.vertical, 4)
    }
}
