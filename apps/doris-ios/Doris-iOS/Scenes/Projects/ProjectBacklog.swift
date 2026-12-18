import SwiftUI
import SwiftData
import DorisCore
import DorisUI

/// Undated open to-dos of a project — they live only in the project until
/// they get a date.
@MainActor func undatedTodos(of project: Folder, in notes: [Note]) -> [Note] {
    notes.filter { $0.folder?.id == project.id && !$0.isHabit && $0.dueDate == nil && !$0.done }
        .sorted(by: ProjectDetailScreen.manual)
}

/// The 「项目」 row at the top of 待办: each project with to-dos on and how
/// many of its to-dos aren't scheduled yet, and 「N 条未排期 ›」.
struct ProjectsEntryRow: View {
    let projects: [Folder]
    let notes: [Note]
    var onTap: () -> Void
    @ObservedObject private var lang = LanguageSettings.shared

    var body: some View {
        let counts: [(Folder, Int)] = projects.map { ($0, undatedTodos(of: $0, in: notes).count) }
        let total = counts.reduce(0) { $0 + $1.1 }
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 8) {
                header(total: total)
                chips(counts)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(ProjectRowBackground(tint: ProjectStyle.violet))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func header(total: Int) -> some View {
        HStack {
            Image(systemName: "square.stack.3d.up.fill")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(ProjectStyle.violet)
            Text(L("Projects", "项目"))
                .font(.system(size: 13, weight: .bold))
            Spacer()
            Text(total > 0 ? L("\(total) unscheduled ›", "\(total) 条未排期 ›") : L("All scheduled ›", "都排好了 ›"))
                .font(.system(size: 12))
                .foregroundStyle(.primary.opacity(0.55))
        }
    }

    private func chips(_ counts: [(Folder, Int)]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(counts, id: \.0.id) { item in
                    chip(item.0, item.1)
                }
            }
        }
        .allowsHitTesting(false)
    }

    private func chip(_ p: Folder, _ n: Int) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(p.tint).frame(width: 7, height: 7)
            Text(p.displayName).lineLimit(1)
            if n > 0 {
                Text("\(n)")
                    .font(.system(size: 11, weight: .bold).monospacedDigit())
                    .foregroundStyle(p.tint)
            }
        }
        .font(.system(size: 12, weight: .medium))
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Capsule().fill(Color.primary.opacity(0.06)))
    }
}

/// Sheet behind the 「项目」 row: per project, its unscheduled to-dos with
/// 「排期」 and 「打开项目 ›」.
struct ProjectBacklogSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var theme = ThemeSettings.shared
    @ObservedObject private var lang = LanguageSettings.shared

    // Only `isProject` in the predicate (a longer one overwhelms the type
    // checker); live ones picked in memory.
    @Query(filter: #Predicate<Folder> { $0.isProject }, sort: [SortDescriptor(\Folder.position)])
    private var allProjects: [Folder]
    private var projects: [Folder] { allProjects.filter(\.isLiveProject) }

    @Query(filter: #Predicate<Note> { !$0.archived && $0.deletedAt == nil })
    private var notes: [Note]

    @State private var scheduling: Note?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(projects.filter(\.todosEnabled)) { p in
                        section(p)
                    }
                    Text(L("Give one a date and it joins 待办, tagged with its project.",
                           "排了日期，它就正式进「待办」，带着项目标签。"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(16)
            }
            .background { CyberBackground().ignoresSafeArea() }
            .navigationTitle(L("Unscheduled", "未排期"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("Done", "完成")) { dismiss() }
                        .foregroundStyle(CyberPalette.neonCyan)
                }
            }
        }
        .preferredColorScheme(theme.mode.colorScheme)
        .sheet(item: $scheduling) { ScheduleSheet(note: $0) }
    }

    private func section(_ p: Folder) -> some View {
        let rows = undatedTodos(of: p, in: notes)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 3).fill(p.tint).frame(width: 10, height: 10)
                Text(p.displayName)
                    .font(.system(size: 15, weight: .bold))
                Text("\(rows.count)")
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(p.tint)
                Spacer()
                Button {
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { ProjectRouter.shared.open(p.id) }
                } label: {
                    Text(L("Open project ›", "打开项目 ›"))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(CyberPalette.neonCyan)
                }
                .buttonStyle(.plain)
            }
            if rows.isEmpty {
                Text(L("Nothing unscheduled.", "没有未排期的。"))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            }
            ForEach(rows) { n in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(n.title.isEmpty ? L("Untitled", "无标题") : n.title)
                            .font(.system(size: 15))
                            .lineLimit(2)
                        HStack(spacing: 6) {
                            if !n.projectSection.isEmpty {
                                Text(n.projectSection)
                            }
                            if let pr = n.checklistProgress {
                                Text(L("Sub-tasks \(pr.done)/\(pr.total)", "子任务 \(pr.done)/\(pr.total)"))
                            }
                        }
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Button { scheduling = n } label: {
                        Text(L("Schedule", "排期"))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(CyberPalette.neonCyan)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .overlay(RoundedRectangle(cornerRadius: 7)
                                .strokeBorder(CyberPalette.neonCyan.opacity(0.5),
                                              style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(ProjectRowBackground())
            }
        }
    }
}
