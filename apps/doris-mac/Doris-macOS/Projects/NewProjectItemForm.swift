import SwiftUI
import SwiftData
import DorisCore
import DorisUI

/// 「新建」 inside a project: a one-off to-do or a by-the-day habit (the
/// switch only shows when both modules are on), its title and group; a
/// to-do can get a date, a habit its cadence and description.
struct NewProjectItemForm: View {
    let project: Folder
    var initialKind: ProjectItemKind? = nil
    let onDone: (Note?) -> Void
    @ObservedObject private var lang = LanguageSettings.shared
    @Environment(\.modelContext) private var ctx

    @State private var kind: ProjectItemKind = .todo
    @State private var title = ""
    @State private var section = ""
    @State private var dated = false
    @State private var date = Calendar.current.startOfDay(for: Date())
    @State private var cadence: HabitCadence = .daily
    @State private var weeklyTarget = 3
    @State private var detail = ""
    @FocusState private var titleFocused: Bool

    init(project: Folder, initialKind: ProjectItemKind? = nil, group: String = "", onDone: @escaping (Note?) -> Void) {
        self.project = project
        self.initialKind = initialKind
        self.onDone = onDone
        _section = State(initialValue: group)
    }

    private var bothOn: Bool { project.todosEnabled && project.habitsEnabled }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if bothOn {
                Picker("", selection: $kind) {
                    Text(L("One-off to-do", "一次性待办")).tag(ProjectItemKind.todo)
                    Text(L("By the day", "按天习惯")).tag(ProjectItemKind.habit)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            } else {
                Text(kind == .habit ? L("New habit", "新习惯") : L("New to-do", "新待办"))
                    .font(.headline)
            }

            TextField(kind == .habit ? L("Habit", "习惯，比如：每天读 20 分钟") : L("To-do", "要做的事"),
                      text: $title)
                .textFieldStyle(.roundedBorder)
                .focused($titleFocused)
                .onSubmit { if kind == .todo { create() } }

            if !project.sections.isEmpty {
                Picker(L("Group", "分组"), selection: $section) {
                    Text(L("None", "不分组")).tag("")
                    ForEach(project.sections, id: \.self) { Text($0).tag($0) }
                }
            }

            if kind == .todo {
                Toggle(L("Give it a date (shows on the to-do list)", "排个日期（会出现在待办列表）"), isOn: $dated)
                    .toggleStyle(.checkbox)
                if dated {
                    DatePicker("", selection: $date, displayedComponents: [.date])
                        .datePickerStyle(.field)
                        .labelsHidden()
                }
            } else {
                CadencePicker(cadence: $cadence)
                if cadence == .weekly {
                    Stepper(value: $weeklyTarget, in: 1...7) {
                        Text(L("\(weeklyTarget) times a week", "每周 \(weeklyTarget) 次")).font(.system(size: 13))
                    }
                }
                TextField(L("Description (optional)", "说明（可选）"), text: $detail, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...4)
            }

            HStack {
                Spacer()
                Button(L("Cancel", "取消")) { onDone(nil) }
                Button(L("Add", "添加"), action: create)
                    .keyboardShortcut(.defaultAction)
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(16)
        .frame(width: 340)
        .onAppear {
            kind = initialKind ?? (project.todosEnabled ? .todo : .habit)
            if kind == .habit && !project.habitsEnabled { kind = .todo }
            if kind == .todo && !project.todosEnabled { kind = .habit }
            DispatchQueue.main.async { titleFocused = true }
        }
    }

    private func create() {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        let siblings = project.liveItems.filter { kind == .habit ? $0.isHabit : !$0.isHabit }
        let n = Note(title: t, folder: project)
        n.projectSection = section
        n.order = ProjectEdit.nextOrder(siblings)
        if kind == .habit {
            n.itemKind = .habit
            n.cadence = cadence
            n.weeklyTarget = cadence == .weekly ? weeklyTarget : 1
            n.bodyMarkdown = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        } else if dated {
            n.dueDate = Calendar.current.startOfDay(for: date)
            DueDateNotifier.schedule(noteID: n.id, title: n.title, dueDate: n.dueDate!, done: false)
        }
        n.touch()
        ctx.insert(n)
        try? ctx.save()
        onDone(n)
    }
}
