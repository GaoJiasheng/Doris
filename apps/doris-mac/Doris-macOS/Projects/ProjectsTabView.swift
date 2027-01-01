import SwiftUI
import SwiftData
import DorisCore
import DorisUI

/// The main window's 项目 tab: the projects on the left, the selected one
/// on the right.
struct ProjectsTabView: View {
    @ObservedObject private var lang = LanguageSettings.shared
    @Environment(\.modelContext) private var ctx
    @Query(filter: #Predicate<Folder> { $0.isProject }) private var folders: [Folder]
    @Query(filter: #Predicate<HabitCheck> { $0.voidedAt == nil }) private var checks: [HabitCheck]
    @Query(filter: #Predicate<ReviewEntry> { $0.deletedAt == nil }) private var reviews: [ReviewEntry]

    /// Lifted to the main window so a project tag / router request can
    /// pick the project before this view exists.
    @Binding var selectedID: UUID?
    @AppStorage("doris.projects.lastSelected") private var lastSelected = ""
    @State private var creating = false
    @State private var showArchived = false
    /// An archived project (and items in it) open on the right.
    @State private var archivedPath: [HistoryTarget] = []

    private var live: [Folder] { ProjectEdit.live(folders) }
    private var archived: [Folder] {
        folders.filter { $0.isProject && $0.deletedAt == nil && $0.archivedAt != nil }
            .sorted { ($0.archivedAt ?? .distantPast) > ($1.archivedAt ?? .distantPast) }
    }

    private var selected: Folder? {
        if let selectedID, let p = live.first(where: { $0.id == selectedID }) { return p }
        if let last = UUID(uuidString: lastSelected), let p = live.first(where: { $0.id == last }) { return p }
        return live.first
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 210)
            Rectangle().fill(Color.primary.opacity(0.08)).frame(width: 1)
            Group {
                if let target = archivedPath.last {
                    VStack(alignment: .leading, spacing: 10) {
                        Button { archivedPath.removeLast() } label: {
                            Label(L("Back", "返回"), systemImage: "chevron.left")
                                .font(.system(size: 12, weight: .semibold))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut(.escape, modifiers: [])
                        ArchiveDetail(target: target, onOpen: { archivedPath.append($0) },
                                      onClose: { archivedPath.removeLast() })
                            .id(target)
                    }
                    .padding(.horizontal, 22)
                    .padding(.top, 16)
                } else if let p = selected {
                    ProjectDetailView(project: p)
                        .id(p.id)
                } else {
                    emptyState
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: selectedID) { _, id in
            archivedPath = []
            if let id { lastSelected = id.uuidString }
        }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(L("PROJECTS", "项目"))
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .kerning(1.5)
                .foregroundStyle(.primary.opacity(0.5))
                .padding(.horizontal, 10)
                .padding(.bottom, 6)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(live) { p in sidebarRow(p) }
                    Button { creating = true } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "plus").font(.system(size: 11, weight: .semibold))
                            Text(L("New project", "新建项目")).font(.system(size: 13))
                        }
                        .foregroundStyle(.primary.opacity(0.55))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $creating, arrowEdge: .trailing) {
                        NewProjectForm { p in
                            creating = false
                            select(p)
                        }
                    }
                }
            }
            if !archived.isEmpty { archivedBlock }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 14)
    }

    private func select(_ p: Folder) {
        archivedPath = []
        selectedID = p.id
        lastSelected = p.id.uuidString
    }

    private func sidebarRow(_ p: Folder) -> some View {
        let isSelected = selected?.id == p.id
        return Button { select(p) } label: {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(ProjectTint.color(for: p))
                    .frame(width: 10, height: 10)
                VStack(alignment: .leading, spacing: 2) {
                    Text(p.name.isEmpty ? L("Untitled", "未命名") : p.name)
                        .font(.system(size: 13.5, weight: .semibold))
                        .lineLimit(1)
                    Text(meta(p))
                        .font(.system(size: 11))
                        .foregroundStyle(.primary.opacity(0.5))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isSelected ? Color.primary.opacity(0.09) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(L("Archive project", "归档项目")) {
                p.archiveProject()
                ProjectEdit.commit(p, ctx)
            }
        }
        .dropDestination(for: String.self) { items, _ in
            // A task dragged from elsewhere in the window into a project.
            guard let raw = items.first, let id = UUID(uuidString: raw) else { return false }
            var fd = FetchDescriptor<Note>(predicate: #Predicate { $0.id == id })
            fd.fetchLimit = 1
            guard let n = try? ctx.fetch(fd).first, !n.isHabit else { return false }
            n.folder = p
            n.projectSection = ""
            n.touch()
            try? ctx.save()
            return true
        }
    }

    /// Short stats: to-dos done/total · habits today x/y · review pending.
    private func meta(_ p: Folder) -> String {
        var parts: [String] = []
        if p.todosEnabled {
            let todos = p.todos
            let done = todos.filter(\.done).count
            parts.append(L("\(done)/\(todos.count) to-dos", "待办 \(done)/\(todos.count)"))
        }
        if p.habitsEnabled {
            let habits = p.habits.filter { $0.cadence != .whenever }
            if !habits.isEmpty {
                let byHabit = ProjectEdit.checksByHabit(checks)
                let ok = habits.filter {
                    HabitStats.compute(habit: $0, checks: byHabit[$0.id] ?? []).satisfiedToday
                }.count
                parts.append(L("habits \(ok)/\(habits.count)", "习惯 \(ok)/\(habits.count)"))
            }
        }
        if p.reviewEnabled {
            let key = DayKey.of(Date())
            if !reviews.contains(where: { $0.projectID == p.id && $0.day == key }) {
                parts.append(L("review due", "待复盘"))
            }
        }
        if parts.isEmpty {
            parts = ProjectModule.allCases.filter { $0.isOn(p) }.map(\.title)
        }
        return parts.joined(separator: " · ")
    }

    private var archivedBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { showArchived.toggle() }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8.5, weight: .bold))
                        .rotationEffect(.degrees(showArchived ? 90 : 0))
                    Text(L("Archived · \(archived.count)", "已归档 \(archived.count) 个"))
                        .font(.system(size: 12))
                }
                .foregroundStyle(.primary.opacity(0.5))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if showArchived {
                ForEach(archived) { p in
                    HStack(spacing: 8) {
                        Button { archivedPath = [HistoryTarget(p.id)] } label: {
                            HStack(spacing: 8) {
                                Circle().fill(ProjectTint.color(for: p).opacity(0.6)).frame(width: 7, height: 7)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(p.name).font(.system(size: 12)).lineLimit(1)
                                        .foregroundStyle(.primary.opacity(0.7))
                                    if let at = p.archivedAt {
                                        Text(DayKey.of(at)).font(.system(size: 10.5).monospacedDigit())
                                            .foregroundStyle(.primary.opacity(0.45))
                                    }
                                }
                                Spacer(minLength: 4)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Button(L("Restore", "恢复")) {
                            p.unarchiveProject(among: folders)
                            ProjectEdit.commit(p, ctx)
                            select(p)
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(CyberPalette.neonCyan)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                }
            }
        }
    }

    // MARK: Empty

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "square.stack.3d.up")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(ProjectTint.violet.opacity(0.7))
            Text(L("No projects yet", "还没有项目"))
                .font(.system(size: 17, weight: .semibold, design: .rounded))
                .foregroundStyle(.primary.opacity(0.7))
            Text(L("A project gathers to-dos, daily habits, an evening review and a few principles around one goal. Turn on only the parts you need.",
                   "项目把一件事的待办、日常习惯、每晚复盘和几条原则放在一起。需要哪块开哪块。"))
                .font(.system(size: 12.5))
                .foregroundStyle(.primary.opacity(0.5))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)
            NeonButton(title: L("New project", "新建项目"), symbol: "plus", filled: true) { creating = true }
            HStack(spacing: 4) {
                Text(L("Or ask your agent: \"start a project for…\"", "也可以让 agent 来建：「帮我建个……项目」"))
                    .font(.system(size: 12))
                    .foregroundStyle(.primary.opacity(0.45))
                GuideLink(topic: .projects)
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Name + colour. New projects start with only 待办 on.
struct NewProjectForm: View {
    @Environment(\.modelContext) private var ctx
    @Query(filter: #Predicate<Folder> { $0.isProject }) private var folders: [Folder]
    @State private var name = ""
    @State private var hex: String? = ProjectPalette.colors[0]
    @FocusState private var nameFocused: Bool
    let onCreated: (Folder) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("New project", "新建项目")).font(.headline)
            TextField(L("Name", "项目名称"), text: $name)
                .textFieldStyle(.roundedBorder)
                .focused($nameFocused)
                .onSubmit(create)
            ProjectColorPicker(hex: $hex)
            Text(L("Starts with To-dos only — turn on Habits, Review or Principles in its settings.",
                   "先只开「待办」，习惯、复盘、原则可以在项目设置里打开。"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(L("Create", "创建"), action: create)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(16)
        .frame(width: 280)
        .onAppear {
            hex = ProjectPalette.colors[folders.filter(\.isProject).count % ProjectPalette.colors.count]
            DispatchQueue.main.async { nameFocused = true }
        }
    }

    private func create() {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let position = (folders.map(\.position).max() ?? -1) + 1
        let p = Folder.newProject(name: title, colorHex: hex, position: position)
        ctx.insert(p)
        try? ctx.save()
        onCreated(p)
    }
}
