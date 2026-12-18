import SwiftUI
import SwiftData
import DorisCore
import DorisUI

/// The 「项目」 row at the top of the 待办 list: each project (with 待办 on)
/// and how many of its to-dos have no date yet, plus 「N 条未排期 ›」, which
/// opens the backlog panel. Shown only when such a project exists.
struct ProjectsStrip: View {
    @Binding var backlogOpen: Bool
    @ObservedObject private var lang = LanguageSettings.shared
    @Query(filter: #Predicate<Folder> { $0.isProject }) private var folders: [Folder]

    private var projects: [Folder] { ProjectEdit.live(folders).filter(\.todosEnabled) }

    static func unscheduled(_ p: Folder) -> [Note] {
        ProjectEdit.ordered(p.todos.filter { !$0.done && $0.dueDate == nil })
    }

    var body: some View {
        let list = projects
        if !list.isEmpty {
            let total = list.map { Self.unscheduled($0).count }.reduce(0, +)
            HStack(spacing: 8) {
                Text(L("PROJECTS", "项目"))
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .kerning(1.2)
                    .foregroundStyle(.primary.opacity(0.5))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(list) { p in
                            let n = Self.unscheduled(p).count
                            Button { ProjectRouter.shared.open(p.id) } label: {
                                HStack(spacing: 5) {
                                    Circle().fill(ProjectTint.color(for: p)).frame(width: 6, height: 6)
                                    Text(p.name).font(.system(size: 11.5)).lineLimit(1)
                                    if n > 0 {
                                        Text("\(n)").font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                                            .foregroundStyle(.primary.opacity(0.5))
                                    }
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(Color.primary.opacity(0.06)))
                                .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .help(L("Open project", "打开项目"))
                        }
                    }
                }
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { backlogOpen.toggle() }
                } label: {
                    HStack(spacing: 3) {
                        Text(L("\(total) unscheduled", "\(total) 条未排期"))
                            .font(.system(size: 11.5, weight: .medium))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                            .rotationEffect(.degrees(backlogOpen ? 180 : 0))
                    }
                    .foregroundStyle(backlogOpen ? CyberPalette.neonCyan : Color.primary.opacity(0.6))
                    .fixedSize()
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(backlogOpen ? L("Hide", "收起") : L("Project to-dos without a date", "项目里还没排期的待办"))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.035)))
        }
    }
}

/// Project to-dos that have no date yet, by project. 「排期」 gives one a
/// date — it then leaves this panel and joins the list on the left, with
/// its project tag.
struct ProjectBacklogPanel: View {
    let onClose: () -> Void
    @ObservedObject private var lang = LanguageSettings.shared
    @Query(filter: #Predicate<Folder> { $0.isProject }) private var folders: [Folder]
    /// Observed so a date given here (or anywhere) moves the row at once.
    @Query(filter: #Predicate<Note> { $0.deletedAt == nil && !$0.archived && $0.dueDate == nil })
    private var undated: [Note]

    private var groups: [(Folder, [Note])] {
        let ids = Set(undated.map(\.id))
        return ProjectEdit.live(folders).filter(\.todosEnabled).compactMap { p in
            let items = ProjectsStrip.unscheduled(p).filter { ids.contains($0.id) }
            return items.isEmpty ? nil : (p, items)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(L("Not scheduled yet", "项目里还没排期的"))
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.primary.opacity(0.55))
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L("Close", "收起"))
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    let gs = groups
                    if gs.isEmpty {
                        Text(L("Every project to-do has a date.", "项目里的待办都排好了。"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .padding(.top, 20)
                            .frame(maxWidth: .infinity)
                    }
                    ForEach(gs, id: \.0.id) { p, items in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Circle().fill(ProjectTint.color(for: p)).frame(width: 7, height: 7)
                                Text(p.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                                Spacer()
                                Button(L("Open project ›", "打开项目 ›")) { ProjectRouter.shared.open(p.id) }
                                    .buttonStyle(.plain)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.primary.opacity(0.5))
                            }
                            ForEach(items) { n in
                                HStack(spacing: 8) {
                                    Text(n.title.isEmpty ? L("Untitled", "无标题") : n.title)
                                        .font(.system(size: 12.5))
                                        .lineLimit(2)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    DueDateChipButton(note: n, compact: false)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.04)))
                                .draggable(n.id.uuidString)
                            }
                        }
                    }
                    Text(L("Once scheduled, a to-do moves to the list with its project tag.",
                           "排期之后，这条就会出现在左边的待办列表里，带着项目标签。"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 14)
            }
        }
    }
}
