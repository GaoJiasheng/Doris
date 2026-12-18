import SwiftUI
import SwiftData
import DorisCore
import DorisUI

/// A project's 待办: ordinary Doris tasks (same row, same editor, same
/// sub-tasks) grouped by the project's sections, open first, then a folded
/// 「已完成 N」. Undated ones live only here; giving one a date (the 「排期」
/// pill) also puts it on the 待办 list and Today, with the project's tag.
struct ProjectTodoModule: View {
    let project: Folder
    let onOpen: (Note) -> Void
    @ObservedObject private var lang = LanguageSettings.shared
    @Environment(\.modelContext) private var ctx
    /// All notes, so the module refreshes when one is added / edited.
    /// Filtered to this project below.
    @Query private var allNotes: [Note]

    @State private var focusedID: UUID?
    @State private var pendingFocusID: UUID?
    @State private var showDone = false
    @State private var lastAddedAt: Date = .distantPast
    /// Rows whose sub-tasks are unfolded.
    @State private var unfolded: Set<UUID> = []

    init(project: Folder, onOpen: @escaping (Note) -> Void) {
        self.project = project
        self.onOpen = onOpen
        let id = project.id
        _allNotes = Query(filter: #Predicate<Note> { $0.folder?.id == id && $0.deletedAt == nil && !$0.archived })
    }

    private var todos: [Note] { allNotes.filter { !$0.isHabit && !$0.isTrashed && !$0.archived } }
    private var open: [Note] { ProjectEdit.ordered(todos.filter { !$0.done }) }
    private var done: [Note] {
        todos.filter(\.done).sorted { ($0.completedAt ?? $0.updatedAt) > ($1.completedAt ?? $1.updatedAt) }
    }
    private var groups: [(name: String, items: [Note])] {
        ProjectEdit.grouped(open, sections: project.sections)
    }
    /// Rows on screen, top to bottom — what ↑/↓ walk.
    private var visible: [Note] { groups.flatMap(\.items) + (showDone ? done : []) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ProjectSectionHeader(title: L("TO-DOS", "待办"),
                                 detail: todos.isEmpty ? nil : "\(done.count) / \(todos.count)")
            .padding(.bottom, 2)

            if todos.isEmpty {
                Text(L("Nothing here yet. Undated to-dos stay in the project; give one a date and it shows on your to-do list too.",
                       "还没有待办。没排期的只留在项目里，排了日期就会同时出现在待办列表。"))
                    .font(.system(size: 12))
                    .foregroundStyle(.primary.opacity(0.45))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 4)
            }

            VStack(alignment: .leading, spacing: 0) {
                ForEach(groups, id: \.name) { g in
                    if !g.name.isEmpty {
                        groupHeader(g.name)
                    }
                    ForEach(g.items) { n in row(n) }
                }
            }

            addButton(section: "")

            if !done.isEmpty {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { showDone.toggle() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8.5, weight: .bold))
                            .rotationEffect(.degrees(showDone ? 90 : 0))
                        Text(L("Done · \(done.count)", "已完成 \(done.count)"))
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(.primary.opacity(0.5))
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if showDone {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(done) { n in row(n) }
                    }
                }
            }
        }
        .onChange(of: visible.map(\.id)) { _, ids in
            guard let target = pendingFocusID, ids.contains(target) else { return }
            pendingFocusID = nil
            focusedID = target
        }
    }

    private func groupHeader(_ name: String) -> some View {
        HStack(spacing: 6) {
            Text(name)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.primary.opacity(0.55))
            Spacer()
            Button { add(after: nil, section: name) } label: {
                Image(systemName: "plus")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.45))
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L("Add a to-do to \(name)", "在「\(name)」里添加待办"))
        }
        .padding(.top, 10)
        .padding(.bottom, 2)
        .padding(.horizontal, 8)
    }

    @ViewBuilder
    private func row(_ n: Note) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                TodoRow(
                    note: n,
                    focused: $focusedID,
                    onSubmit: { add(after: n, section: n.projectSection) },
                    onExpand: { onOpen(n) },
                    onDeleteEmpty: { deleteEmpty(n) },
                    onDropBefore: { move($0, before: n) },
                    onMoveUp: { focusAdjacent(n, -1) },
                    onMoveDown: { focusAdjacent(n, +1) },
                    inProject: true
                )
                if !subtasks(n).isEmpty {
                    Button {
                        if unfolded.contains(n.id) { unfolded.remove(n.id) } else { unfolded.insert(n.id) }
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .bold))
                            .rotationEffect(.degrees(unfolded.contains(n.id) ? 0 : -90))
                            .foregroundStyle(.primary.opacity(0.45))
                            .frame(width: 18, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(L("Show sub-tasks", "展开子任务"))
                }
            }
            if unfolded.contains(n.id) {
                SubtaskLines(note: n)
                    .padding(.leading, 34)
                    .padding(.bottom, 4)
            }
        }
    }

    private func subtasks(_ n: Note) -> [SubtaskLine] {
        guard n.isChecklist else { return [] }
        return SubtaskLine.parse(n.bodyMarkdown)
    }

    private func addButton(section: String) -> some View {
        Button { add(after: nil, section: section) } label: {
            HStack(spacing: 4) {
                Image(systemName: "plus").font(.system(size: 10, weight: .bold))
                Text(L("Add to-do", "添加待办")).font(.caption2.weight(.medium))
            }
            .foregroundStyle(CyberPalette.neonCyan)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Capsule().fill(CyberPalette.neonCyan.opacity(0.10)))
            .overlay(Capsule().stroke(CyberPalette.neonCyan.opacity(0.35), lineWidth: 0.6))
        }
        .buttonStyle(.plain)
        .padding(.top, 6)
    }

    // MARK: Mutations

    /// New to-do: in the project, in `section`, no date — right after
    /// `previous` when there is one (Enter on a row).
    private func add(after previous: Note?, section: String) {
        let now = Date()
        guard now.timeIntervalSince(lastAddedAt) > 0.3 else { return }
        lastAddedAt = now
        let n = Note(title: "", folder: project)
        n.projectSection = section
        let list = ProjectEdit.ordered(open)
        if let previous, let idx = list.firstIndex(where: { $0.id == previous.id }) {
            // Renumber so the new row sits right below `previous`.
            var seq = list
            seq.insert(n, at: idx + 1)
            for (i, x) in seq.enumerated() { x.order = Double(i) }
        } else {
            n.order = ProjectEdit.nextOrder(list)
        }
        n.touch()
        ctx.insert(n)
        try? ctx.save()
        pendingFocusID = n.id
    }

    private func move(_ draggedID: UUID, before target: Note) {
        guard draggedID != target.id else { return }
        var list = ProjectEdit.ordered(open)
        let dragged: Note
        if let i = list.firstIndex(where: { $0.id == draggedID }) {
            dragged = list.remove(at: i)
        } else {
            // From elsewhere (another project's row): it joins this one.
            var fd = FetchDescriptor<Note>(predicate: #Predicate { $0.id == draggedID })
            fd.fetchLimit = 1
            guard let n = try? ctx.fetch(fd).first, !n.isHabit else { return }
            n.folder = project
            dragged = n
        }
        guard let t = list.firstIndex(where: { $0.id == target.id }) else { return }
        list.insert(dragged, at: t)
        dragged.projectSection = target.projectSection
        for (i, x) in list.enumerated() { x.order = Double(i) }
        dragged.touch()
        try? ctx.save()
    }

    private func focusAdjacent(_ n: Note, _ dir: Int) {
        let rows = visible
        guard let i = rows.firstIndex(where: { $0.id == n.id }), rows.indices.contains(i + dir) else { return }
        let id = rows[i + dir].id
        DispatchQueue.main.async { focusedID = id }
    }

    private func deleteEmpty(_ n: Note) {
        let rows = visible
        guard let i = rows.firstIndex(where: { $0.id == n.id }), i > 0 else { return }
        let prev = rows[i - 1]
        ctx.delete(n)
        try? ctx.save()
        pendingFocusID = prev.id
    }
}

// MARK: - Sub-tasks (read + tick)

/// One `- [ ]` / `- [x]` line of a task's checklist body.
struct SubtaskLine: Identifiable {
    let id: Int          // line index in the body
    let text: String
    let done: Bool

    static func parse(_ body: String) -> [SubtaskLine] {
        body.components(separatedBy: "\n").enumerated().compactMap { i, raw in
            if raw.hasPrefix("- [ ]") {
                return SubtaskLine(id: i, text: String(raw.dropFirst(5)).trimmingCharacters(in: .whitespaces), done: false)
            }
            if raw.hasPrefix("- [x]") || raw.hasPrefix("- [X]") {
                return SubtaskLine(id: i, text: String(raw.dropFirst(5)).trimmingCharacters(in: .whitespaces), done: true)
            }
            return nil
        }
    }
}

/// The sub-tasks under a project to-do, tickable in place. Editing them
/// (add / reword / reorder) is the task editor's job — the same one the
/// 待办 list opens.
struct SubtaskLines: View {
    @Bindable var note: Note

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(SubtaskLine.parse(note.bodyMarkdown)) { line in
                Button { toggle(line) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: line.done ? "checkmark.square.fill" : "square")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(line.done ? CyberPalette.neonCyan.opacity(0.7) : Color.primary.opacity(0.45))
                        Text(line.text.isEmpty ? " " : line.text)
                            .font(.system(size: 12.5))
                            .strikethrough(line.done, color: .secondary)
                            .foregroundStyle(line.done ? Color.primary.opacity(0.4) : Color.primary.opacity(0.8))
                            .lineLimit(2)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func toggle(_ line: SubtaskLine) {
        var lines = note.bodyMarkdown.components(separatedBy: "\n")
        guard lines.indices.contains(line.id) else { return }
        let rest = String(lines[line.id].dropFirst(5))
        lines[line.id] = (line.done ? "- [ ]" : "- [x]") + rest
        note.bodyMarkdown = lines.joined(separator: "\n")
        // Ticking the last one finishes the task, as in the checklist editor.
        if let p = note.checklistProgress, p.done == p.total, !note.done {
            note.done = true
            note.completedAt = Date()
        }
        note.touch()
    }
}
