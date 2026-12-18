import SwiftUI
import SwiftData
import DorisCore
import DorisUI

/// Project settings: name, colour, groups, which modules are on, the
/// review's questions and reminder, the principles' 今日 / push switches,
/// archive and delete. Every change stamps the folder and re-plans the
/// project notifications.
struct ProjectSettingsScreen: View {
    @Bindable var project: Folder
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var lang = LanguageSettings.shared

    private enum Prompt: Identifiable {
        case newGroup
        case renameGroup(Int)
        case newQuestion(ReviewQuestion.Kind)
        case renameQuestion(UUID)

        var id: String {
            switch self {
            case .newGroup: return "ng"
            case .renameGroup(let i): return "rg\(i)"
            case .newQuestion(let k): return "nq\(k.rawValue)"
            case .renameQuestion(let id): return "rq\(id)"
            }
        }
    }

    @State private var prompt: Prompt?
    /// Separate from `prompt` so the alert dismissing can't clear what its
    /// OK button is about to apply.
    @State private var showingPrompt = false
    @State private var draft = ""
    @State private var confirmingDelete = false
    @State private var confirmingArchive = false
    @State private var nameTask: Task<Void, Never>?

    var body: some View {
        Form {
            basicsSection
            groupsSection
            modulesSection
            if project.reviewEnabled { reviewSection }
            if project.principlesEnabled { principlesSection }
            dangerSection
        }
        .readableContentWidth(700)
        .scrollContentBackground(.hidden)
        .background { CyberBackground().ignoresSafeArea() }
        .navigationTitle(L("Project settings", "项目设置"))
        .navigationBarTitleDisplayMode(.inline)
        .alert(promptTitle, isPresented: $showingPrompt) {
            TextField(L("Name", "名称"), text: $draft)
            Button(L("OK", "好")) { applyPrompt() }
            Button(L("Cancel", "取消"), role: .cancel) {}
        }
        .alert(L("Archive this project?", "归档这个项目？"), isPresented: $confirmingArchive) {
            Button(L("Archive", "归档")) {
                project.archiveProject()
                ProjectOps.commit(project, in: ctx)
                ProjectRouter.shared.popToRoot += 1
            }
            Button(L("Cancel", "取消"), role: .cancel) {}
        } message: {
            Text(L("It leaves the list, Today and reminders. Its dated to-dos stay in 待办. Restore it from 已归档.",
                   "它会离开项目列表、今日和提醒；已排期的待办仍在「待办」里。可以在「已归档」里恢复。"))
        }
        .alert(L("Delete this project?", "删除这个项目？"), isPresented: $confirmingDelete) {
            Button(L("Delete", "删除"), role: .destructive) {
                project.trashProject()
                ProjectOps.commit(project, in: ctx)
                ProjectRouter.shared.popToRoot += 1
            }
            Button(L("Cancel", "取消"), role: .cancel) {}
        } message: {
            Text(L("The project and everything in it go to the Trash.", "项目和里面的所有内容会移到废纸篓。"))
        }
        .onDisappear {
            if nameTask != nil {
                nameTask?.cancel()
                ProjectOps.commit(project, in: ctx)
            }
        }
    }

    // MARK: - Basics

    private var basicsSection: some View {
        Section {
            TextField(L("Project name", "项目名称"), text: $project.name)
                .font(.system(size: 17, weight: .semibold))
                .onChange(of: project.name) { _, _ in
                    nameTask?.cancel()
                    nameTask = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(1000))
                        guard !Task.isCancelled else { return }
                        ProjectOps.commit(project, in: ctx)
                    }
                }
            ColorSwatches(selection: Binding(
                get: { project.colorHex ?? "" },
                set: { project.colorHex = $0; ProjectOps.commit(project, in: ctx, notify: false) }
            ))
        } header: {
            Text(L("Name & colour", "名称和颜色"))
        }
        .listRowBackground(CyberPalette.listRowFill)
    }

    // MARK: - Groups

    private var groupsSection: some View {
        Section {
            ForEach(Array(project.sections.enumerated()), id: \.offset) { i, name in
                Text(name)
                    .contentShape(Rectangle())
                    .onTapGesture { ask(.renameGroup(i), name) }
                    .contextMenu {
                        Button { ask(.renameGroup(i), name) } label: { Label(L("Rename", "重命名"), systemImage: "pencil") }
                        if i > 0 {
                            Button { moveGroup(i, by: -1) } label: { Label(L("Move up", "上移"), systemImage: "arrow.up") }
                        }
                        if i < project.sections.count - 1 {
                            Button { moveGroup(i, by: 1) } label: { Label(L("Move down", "下移"), systemImage: "arrow.down") }
                        }
                        Button(role: .destructive) { deleteGroup(i) } label: { Label(L("Delete", "删除"), systemImage: "trash") }
                    }
            }
            .onDelete { idx in idx.sorted(by: >).forEach(deleteGroup) }
            Button { ask(.newGroup, "") } label: {
                Label(L("Add group", "添加分组"), systemImage: "plus")
                    .foregroundStyle(CyberPalette.neonCyan)
            }
        } header: {
            Text(L("Groups", "分组"))
        } footer: {
            Text(L("Groups split the to-dos and habits inside the project. Deleting one moves its items to 不分组.",
                   "分组把项目里的待办和习惯分开放。删掉分组，里面的东西会移到「不分组」。"))
        }
        .listRowBackground(CyberPalette.listRowFill)
    }

    private func moveGroup(_ i: Int, by d: Int) {
        var s = project.sections
        guard s.indices.contains(i), s.indices.contains(i + d) else { return }
        s.swapAt(i, i + d)
        project.sections = s
        ProjectOps.commit(project, in: ctx, notify: false)
    }

    private func deleteGroup(_ i: Int) {
        var s = project.sections
        guard s.indices.contains(i) else { return }
        let name = s.remove(at: i)
        for n in project.notes ?? [] where n.projectSection == name {
            n.projectSection = ""
            n.touch()
        }
        project.sections = s
        ProjectOps.commit(project, in: ctx, notify: false)
    }

    // MARK: - Modules

    private var modulesSection: some View {
        Section {
            moduleToggle(.todos, L("To-dos", "开启待办"), \.todosEnabled)
            moduleToggle(.habits, L("Habits", "开启习惯"), \.habitsEnabled)
            moduleToggle(.review, L("Review", "开启复盘"), \.reviewEnabled)
            moduleToggle(.principles, L("Principles", "开启原则"), \.principlesEnabled)
        } header: {
            Text(L("Modules", "模块"))
        } footer: {
            Text(L("Any module can be off, but one stays on. Off hides it from 今日 and reminders; its data is kept.",
                   "四个模块都能关，至少留一个。关掉后它不在今日页和提醒里出现，数据保留，再打开就回来。"))
        }
        .listRowBackground(CyberPalette.listRowFill)
    }

    private func moduleToggle(_ m: ProjectModule, _ title: String, _ key: ReferenceWritableKeyPath<Folder, Bool>) -> some View {
        let isOn = project[keyPath: key]
        let isLast = isOn && project.enabledModuleCount <= 1
        return Toggle(isOn: Binding(
            get: { project[keyPath: key] },
            set: { on in
                guard on || project.enabledModuleCount > 1 else { return }
                project[keyPath: key] = on
                if m == .review && on && project.reviewQuestions.isEmpty {
                    project.reviewQuestions = Folder.defaultReviewQuestions
                }
                ProjectOps.commit(project, in: ctx)
            }
        )) {
            HStack(spacing: 8) {
                Circle().fill(m == .todos ? Color.primary.opacity(0.6) : m.tint).frame(width: 7, height: 7)
                Text(title)
            }
        }
        .tint(CyberPalette.neonCyan)
        .disabled(isLast)
    }

    // MARK: - Review

    private var reviewSection: some View {
        Section {
            ForEach(project.reviewQuestions) { q in
                HStack(spacing: 10) {
                    Image(systemName: q.kind == .check ? "checkmark.square" : "number.square")
                        .foregroundStyle(CyberPalette.neonPink)
                    Text(q.title)
                    Spacer()
                    Text(q.kind == .check ? L("Yes/No", "打卡") : L("1–5", "打分"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
                .onTapGesture { ask(.renameQuestion(q.id), q.title) }
                .contextMenu {
                    Button { ask(.renameQuestion(q.id), q.title) } label: { Label(L("Rename", "重命名"), systemImage: "pencil") }
                    Button { moveQuestion(q.id, by: -1) } label: { Label(L("Move up", "上移"), systemImage: "arrow.up") }
                    Button { moveQuestion(q.id, by: 1) } label: { Label(L("Move down", "下移"), systemImage: "arrow.down") }
                    Button(role: .destructive) { deleteQuestion(q.id) } label: { Label(L("Delete", "删除"), systemImage: "trash") }
                }
            }
            .onDelete { idx in
                let ids = idx.map { project.reviewQuestions[$0].id }
                ids.forEach(deleteQuestion)
            }
            Button { ask(.newQuestion(.check), "") } label: {
                Label(L("Add a yes/no question", "添加打卡题（是 / 否）"), systemImage: "plus")
                    .foregroundStyle(CyberPalette.neonCyan)
            }
            Button { ask(.newQuestion(.score), "") } label: {
                Label(L("Add a 1–5 question", "添加打分题（1–5）"), systemImage: "plus")
                    .foregroundStyle(CyberPalette.neonCyan)
            }
            Toggle(L("Reminder", "提醒"), isOn: Binding(
                get: { project.reviewReminderMinute >= 0 },
                set: { project.reviewReminderMinute = $0 ? 21 * 60 + 30 : -1; ProjectOps.commit(project, in: ctx) }
            ))
            .tint(CyberPalette.neonCyan)
            if project.reviewReminderMinute >= 0 {
                DatePicker(L("Time", "时间"), selection: Binding(
                    get: {
                        Calendar.current.date(bySettingHour: project.reviewReminderMinute / 60,
                                              minute: project.reviewReminderMinute % 60, second: 0, of: Date()) ?? Date()
                    },
                    set: {
                        let c = Calendar.current.dateComponents([.hour, .minute], from: $0)
                        project.reviewReminderMinute = (c.hour ?? 21) * 60 + (c.minute ?? 30)
                        ProjectOps.commit(project, in: ctx)
                    }
                ), displayedComponents: [.hourAndMinute])
                .tint(CyberPalette.neonCyan)
            }
        } header: {
            Text(L("Review", "复盘"))
        } footer: {
            Text(L("Every review also has a free text box. 今日 shows 今晚复盘 from the reminder time (18:00 when off).",
                   "每次复盘都带一个自由文本框。到了提醒时间（关掉提醒则 18:00 后），「今日」会出现「今晚复盘」。"))
        }
        .listRowBackground(CyberPalette.listRowFill)
    }

    private func moveQuestion(_ id: UUID, by d: Int) {
        var qs = project.reviewQuestions
        guard let i = qs.firstIndex(where: { $0.id == id }), qs.indices.contains(i + d) else { return }
        qs.swapAt(i, i + d)
        project.reviewQuestions = qs
        ProjectOps.commit(project, in: ctx, notify: false)
    }

    private func deleteQuestion(_ id: UUID) {
        project.reviewQuestions = project.reviewQuestions.filter { $0.id != id }
        ProjectOps.commit(project, in: ctx, notify: false)
    }

    // MARK: - Principles

    private var principlesSection: some View {
        Section {
            HStack {
                Text(L("Principles", "原则"))
                Spacer()
                Text(L("\(project.principles.count) — edit under 原则", "\(project.principles.count) 条 · 在「原则」里编辑"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Toggle(L("Show on 今日", "今日页轮播"), isOn: Binding(
                get: { project.principlesOnToday },
                set: { project.principlesOnToday = $0; ProjectOps.commit(project, in: ctx) }
            ))
            .tint(CyberPalette.neonCyan)
            Toggle(L("A daily notification", "每天推送一句"), isOn: Binding(
                get: { project.principlesPush },
                set: { project.principlesPush = $0; ProjectOps.commit(project, in: ctx) }
            ))
            .tint(CyberPalette.neonCyan)
        } header: {
            Text(L("Principles", "原则"))
        } footer: {
            Text(L("The notification arrives at 9:00 with that day's principle.", "推送在每天 9:00，内容是当天那一条。"))
        }
        .listRowBackground(CyberPalette.listRowFill)
    }

    // MARK: - Archive / delete

    private var dangerSection: some View {
        Section {
            Button { confirmingArchive = true } label: {
                Label(L("Archive project", "归档项目"), systemImage: "archivebox")
                    .foregroundStyle(CyberPalette.neonCyan)
            }
            Button(role: .destructive) { confirmingDelete = true } label: {
                Label(L("Delete project", "删除项目"), systemImage: "trash")
                    .foregroundStyle(.red)
            }
        }
        .listRowBackground(CyberPalette.listRowFill)
    }

    // MARK: - Prompt

    private var promptTitle: String {
        switch prompt {
        case .newGroup?: return L("New group", "新分组")
        case .renameGroup?: return L("Rename group", "重命名分组")
        case .newQuestion(let k)?: return k == .check ? L("New yes/no question", "新打卡题") : L("New 1–5 question", "新打分题")
        case .renameQuestion?: return L("Edit question", "编辑题目")
        case nil: return ""
        }
    }

    private func ask(_ p: Prompt, _ initial: String) {
        draft = initial
        prompt = p
        showingPrompt = true
    }

    private func applyPrompt() {
        let t = draft.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
        guard !t.isEmpty, let p = prompt else { return }
        switch p {
        case .newGroup:
            guard !project.sections.contains(t) else { return }
            project.sections = project.sections + [t]
        case .renameGroup(let i):
            var s = project.sections
            guard s.indices.contains(i), !s.contains(t) else { return }
            let old = s[i]
            s[i] = t
            for n in project.notes ?? [] where n.projectSection == old {
                n.projectSection = t
                n.touch()
            }
            project.sections = s
        case .newQuestion(let kind):
            project.reviewQuestions = project.reviewQuestions + [ReviewQuestion(kind: kind, title: t)]
        case .renameQuestion(let id):
            var qs = project.reviewQuestions
            guard let i = qs.firstIndex(where: { $0.id == id }) else { return }
            qs[i].title = t
            project.reviewQuestions = qs
        }
        ProjectOps.commit(project, in: ctx, notify: false)
    }
}
