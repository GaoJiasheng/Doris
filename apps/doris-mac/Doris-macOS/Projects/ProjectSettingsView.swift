import SwiftUI
import SwiftData
import DorisCore
import DorisUI

/// 项目设置: name, colour, groups, which modules are on (at least one),
/// the review's questions and reminder, how principles show, and archive /
/// delete. Every change stamps the project and is saved as it's made; the
/// notifications are rebuilt on the way out.
struct ProjectSettingsView: View {
    @Bindable var project: Folder
    let onClose: () -> Void
    @ObservedObject private var lang = LanguageSettings.shared
    @Environment(\.modelContext) private var ctx
    @State private var confirmingDelete = false
    @State private var newSection = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button { close() } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.primary.opacity(0.75))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Color.primary.opacity(0.06)))
                        .overlay(Capsule().stroke(Color.primary.opacity(0.15), lineWidth: 0.6))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.escape, modifiers: [])
                Text(L("Project settings", "项目设置")).font(.headline)
                Spacer()
                HistoryButton(id: project.id) {
                    Label(L("History", "操作记录"), systemImage: "clock.arrow.circlepath").font(.system(size: 12))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    basics
                    groups
                    modules
                    if project.reviewEnabled { review }
                    if project.principlesEnabled { principles }
                    danger
                }
                .frame(maxWidth: 560, alignment: .leading)
                .padding(.horizontal, 22)
                .padding(.bottom, 28)
            }
        }
        .onDisappear { ProjectEdit.commit(project, ctx) }
        .alert(L("Delete this project?", "删除这个项目？"), isPresented: $confirmingDelete) {
            Button(L("Delete", "删除"), role: .destructive) {
                project.trashProject()
                ProjectEdit.commit(project, ctx)
                onClose()
            }
            Button(L("Cancel", "取消"), role: .cancel) {}
        } message: {
            Text(L("The project and everything in it go to the trash, where tasks stay for 30 days.",
                   "项目和里面的所有内容都会移到回收站，任务在回收站保留 30 天。"))
        }
    }

    private func close() {
        ProjectEdit.commit(project, ctx)
        onClose()
    }

    /// Mark the change (saved right away; notifications rebuilt on close).
    private func changed() {
        project.updatedAt = Date()
        try? ctx.save()
    }

    private func heading(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 12, weight: .bold, design: .monospaced))
            .kerning(1.5)
            .foregroundStyle(.primary.opacity(0.6))
    }

    // MARK: Basics

    private var basics: some View {
        VStack(alignment: .leading, spacing: 10) {
            heading(L("NAME & COLOUR", "名称和颜色"))
            TextField(L("Name", "项目名称"), text: Binding(get: { project.name },
                                                          set: { project.name = $0; changed() }))
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 320)
            ProjectColorPicker(hex: Binding(get: { project.colorHex },
                                            set: { project.colorHex = $0; changed() }))
        }
    }

    // MARK: Groups

    private var groups: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading(L("GROUPS", "分组"))
            Text(L("Optional. To-dos and habits can sit in a group; items whose group is removed go back to no group.",
                   "可选。待办和习惯可以放进分组；删掉的分组里的内容会回到「不分组」。"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            let list = project.sections
            ForEach(Array(list.enumerated()), id: \.element) { i, name in
                HStack(spacing: 4) {
                    GroupNameField(name: name) { new in
                        guard project.renameGroup(name, to: new) else { return false }
                        changed()
                        return true
                    }
                    .frame(maxWidth: 240)
                    smallButton("chevron.up", disabled: i == 0) { project.moveGroup(name, by: -1); changed() }
                    smallButton("chevron.down", disabled: i == list.count - 1) { project.moveGroup(name, by: 1); changed() }
                    smallButton("minus.circle", disabled: false) {
                        project.deleteGroup(name); changed()
                    }
                }
            }
            HStack(spacing: 6) {
                TextField(L("New group", "新分组"), text: $newSection)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 240)
                    .onSubmit(addSection)
                Button(L("Add", "添加"), action: addSection)
                    .disabled(!project.canUseGroupName(newSection))
            }
        }
    }

    private func addSection() {
        guard project.addGroup(newSection) else { return }
        newSection = ""
        changed()
    }

    // MARK: Modules

    private var modules: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading(L("MODULES", "模块"))
            moduleToggle(.todos, L("One-off to-dos; dated ones also show on your to-do list.", "一次性的事；排了日期的也会出现在待办列表。"))
            moduleToggle(.habits, L("Things you do by the day. Shown on Today.", "按天来的事，会出现在「今日」。"))
            moduleToggle(.review, L("A few questions and a note each evening.", "每晚几个问题加一段随手记。"))
            moduleToggle(.principles, L("Lines to keep in mind; one a day on Today.", "想提醒自己的话，每天在「今日」显示一条。"))
            Text(L("At least one stays on.", "至少保留一个。"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func moduleToggle(_ m: ProjectModule, _ hint: String) -> some View {
        let on = m.isOn(project)
        let isLast = on && project.enabledModuleCount <= 1
        return Toggle(isOn: Binding(get: { m.isOn(project) }, set: { setModule(m, $0) })) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(m.title).font(.system(size: 13, weight: .semibold))
                    Text(hint).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 12)
            }
        }
        .toggleStyle(.switch)
        .disabled(isLast)
        .frame(maxWidth: 460, alignment: .leading)
    }

    private func setModule(_ m: ProjectModule, _ on: Bool) {
        if !on && project.enabledModuleCount <= 1 { return }
        switch m {
        case .todos:      project.todosEnabled = on
        case .habits:     project.habitsEnabled = on
        case .review:
            project.reviewEnabled = on
            if on && project.reviewQuestions.isEmpty {
                project.reviewQuestions = Folder.defaultReviewQuestions
            }
        case .principles: project.principlesEnabled = on
        }
        ProjectEdit.commit(project, ctx)
    }

    // MARK: Review

    private var review: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading(L("REVIEW", "复盘"))
            let qs = project.reviewQuestions
            ForEach(Array(qs.enumerated()), id: \.element.id) { i, q in
                HStack(spacing: 6) {
                    Text(q.kind == .check ? L("Yes/No", "是/否") : "1–5")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(CyberPalette.neonPink)
                        .frame(width: 40)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(CyberPalette.neonPink.opacity(0.12)))
                    TextField("", text: Binding(get: { q.title }, set: { renameQuestion(q.id, $0) }))
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 300)
                    smallButton("chevron.up", disabled: i == 0) { moveQuestion(i, -1) }
                    smallButton("chevron.down", disabled: i == qs.count - 1) { moveQuestion(i, 1) }
                    smallButton("minus.circle", disabled: false) {
                        var all = project.reviewQuestions; all.remove(at: i); project.reviewQuestions = all; changed()
                    }
                }
            }
            HStack(spacing: 8) {
                Button(L("+ Yes/No question", "+ 打卡题")) {
                    project.reviewQuestions = project.reviewQuestions + [ReviewQuestion(kind: .check, title: L("Did I…?", "今天做到了吗？"))]
                    changed()
                }
                Button(L("+ 1–5 question", "+ 打分题")) {
                    project.reviewQuestions = project.reviewQuestions + [ReviewQuestion(kind: .score, title: L("How was…", "今天的……"))]
                    changed()
                }
            }
            .padding(.top, 2)

            HStack(spacing: 10) {
                Toggle(L("Remind me at", "提醒时间"), isOn: Binding(
                    get: { project.reviewReminderMinute >= 0 },
                    set: { project.reviewReminderMinute = $0 ? 21 * 60 + 30 : -1; changed() }))
                    .toggleStyle(.switch)
                if project.reviewReminderMinute >= 0 {
                    DatePicker("", selection: reminderTime, displayedComponents: [.hourAndMinute])
                        .datePickerStyle(.field)
                        .labelsHidden()
                        .frame(width: 80)
                }
            }
            .padding(.top, 6)
            Text(L("The review card appears on Today from this time (18:00 when there's no reminder).",
                   "从这个时间起「今日」会出现复盘卡片（不提醒时从 18:00 起）。"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var reminderTime: Binding<Date> {
        Binding(
            get: {
                let m = max(0, project.reviewReminderMinute)
                return Calendar.current.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: Date()) ?? Date()
            },
            set: { d in
                let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                project.reviewReminderMinute = (c.hour ?? 21) * 60 + (c.minute ?? 0)
                changed()
            }
        )
    }

    private func renameQuestion(_ id: UUID, _ title: String) {
        var all = project.reviewQuestions
        guard let i = all.firstIndex(where: { $0.id == id }) else { return }
        all[i].title = title
        project.reviewQuestions = all
        changed()
    }

    private func moveQuestion(_ i: Int, _ d: Int) {
        var all = project.reviewQuestions
        guard all.indices.contains(i), all.indices.contains(i + d) else { return }
        all.swapAt(i, i + d)
        project.reviewQuestions = all
        changed()
    }

    // MARK: Principles

    private var principles: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading(L("PRINCIPLES", "原则"))
            Toggle(isOn: Binding(
                get: { project.principlesOnToday }, set: { project.principlesOnToday = $0; changed() })) {
                HStack { Text(L("Show one on Today (rotates daily)", "在「今日」轮播（每天一条）")); Spacer(minLength: 12) }
            }
            .toggleStyle(.switch)
            .frame(maxWidth: 460)
            Toggle(isOn: Binding(
                get: { project.principlesPush }, set: { project.principlesPush = $0; changed() })) {
                HStack { Text(L("Send one each morning (9:00)", "每天推送一句（9:00）")); Spacer(minLength: 12) }
            }
            .toggleStyle(.switch)
            .frame(maxWidth: 460)
            Text(L("Edit the principles themselves on the project page.", "原则本身在项目页右侧编辑。"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Archive / delete

    private var danger: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading(L("PROJECT", "项目"))
            HStack(spacing: 10) {
                NeonButton(title: L("Archive project", "归档项目"), symbol: "archivebox", tint: .primary.opacity(0.75)) {
                    project.archiveProject()
                    ProjectEdit.commit(project, ctx)
                    onClose()
                }
                NeonButton(title: L("Delete project", "删除项目"), symbol: "trash", tint: CyberPalette.neonPink) {
                    confirmingDelete = true
                }
            }
            Text(L("Archived projects leave the list (restore them from the bottom of the sidebar); their dated to-dos stay on your to-do list.",
                   "归档后项目从列表里收起（可在左栏底部恢复），已排期的待办仍留在待办列表。"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func smallButton(_ symbol: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 20, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary.opacity(disabled ? 0.2 : 0.6))
        .disabled(disabled)
    }
}

/// A group's name, renamed on Return or when the field loses focus — not
/// per keystroke, where a half-typed name could match another group's. A
/// name that can't be used goes back to the old one.
private struct GroupNameField: View {
    let name: String
    let rename: (String) -> Bool
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: $draft)
            .textFieldStyle(.roundedBorder)
            .focused($focused)
            .onAppear { draft = name }
            .onSubmit(commit)
            .onChange(of: focused) { _, now in if !now { commit() } }
            .onDisappear(perform: commit)
    }

    private func commit() {
        guard draft != name, !rename(draft) else { return }
        draft = name
    }
}
