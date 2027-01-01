import SwiftUI
import SwiftData
import DorisCore
import DorisUI

/// New item inside a project. 一次性: title, group, optional date and
/// sub-tasks (an ordinary Doris task). 按天: title, group, cadence (with the
/// weekly target) and a description. The kind switch only shows when the
/// project has both to-dos and habits on.
struct NewProjectItemSheet: View {
    let project: Folder
    @State var kind: ProjectItemKind

    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var theme = ThemeSettings.shared
    @ObservedObject private var lang = LanguageSettings.shared

    @State private var title = ""
    @State private var section = ""
    @State private var hasDate = false
    @State private var date = Date()
    @State private var subtasks: [String] = []
    @State private var cadence: HabitCadence = .daily
    @State private var weeklyTarget = 3
    @State private var detail = ""
    @FocusState private var titleFocused: Bool

    init(project: Folder, kind: ProjectItemKind, group: String = "") {
        self.project = project
        _section = State(initialValue: group)
        // Only what the project has switched on.
        let k: ProjectItemKind = kind == .habit && !project.habitsEnabled ? .todo
            : kind == .todo && !project.todosEnabled ? .habit : kind
        _kind = State(initialValue: k)
    }

    private var trimmed: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                if project.todosEnabled && project.habitsEnabled {
                    Section {
                        Picker(L("Kind", "类型"), selection: $kind) {
                            Text(L("One-off", "一次性")).tag(ProjectItemKind.todo)
                            Text(L("Daily (habit)", "按天（习惯）")).tag(ProjectItemKind.habit)
                        }
                        .pickerStyle(.segmented)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                    }
                }
                Section {
                    TextField(kind == .habit ? L("Habit", "习惯") : L("What needs doing?", "要做什么？"),
                              text: $title, axis: .vertical)
                        .font(.title3.weight(.semibold))
                        .focused($titleFocused)
                        .lineLimit(1...3)
                    if !project.sections.isEmpty {
                        Picker(L("Group", "分组"), selection: $section) {
                            Text(L("No group", "不分组")).tag("")
                            ForEach(project.sections, id: \.self) { Text($0).tag($0) }
                        }
                    }
                }
                .listRowBackground(CyberPalette.listRowFill)

                if kind == .todo { todoFields } else { habitFields }
            }
            .scrollContentBackground(.hidden)
            .background { CyberBackground().ignoresSafeArea() }
            .navigationTitle(L("New · \(project.displayName)", "新建 · \(project.displayName)"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Cancel", "取消")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Add", "添加"), action: save)
                        .fontWeight(.semibold)
                        .disabled(trimmed.isEmpty)
                }
            }
            .onAppear {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { titleFocused = true }
            }
        }
        .preferredColorScheme(theme.mode.colorScheme)
    }

    // MARK: - One-off

    @ViewBuilder
    private var todoFields: some View {
        Section {
            Toggle(L("Date", "日期"), isOn: $hasDate.animation())
                .tint(CyberPalette.neonCyan)
            if hasDate {
                DatePicker(L("Day", "哪天"), selection: $date, displayedComponents: [.date])
                    .tint(CyberPalette.neonCyan)
            }
        } footer: {
            Text(hasDate
                 ? L("With a date it also shows in 待办, tagged with this project.",
                     "有日期就会同时出现在「待办」里，带着这个项目的标签。")
                 : L("No date: it stays in the project until you schedule it.",
                     "不填日期就只放在项目里，什么时候排期再说。"))
        }
        .listRowBackground(CyberPalette.listRowFill)

        Section {
            ForEach(subtasks.indices, id: \.self) { i in
                HStack(spacing: 10) {
                    Image(systemName: "square")
                        .font(.system(size: 14))
                        .foregroundStyle(.primary.opacity(0.4))
                    TextField(L("Sub-task", "子任务"), text: $subtasks[i])
                }
            }
            .onDelete { subtasks.remove(atOffsets: $0) }
            Button {
                subtasks.append("")
            } label: {
                Label(L("Add sub-task", "添加子任务"), systemImage: "plus")
                    .foregroundStyle(CyberPalette.neonCyan)
            }
        } header: {
            Text(L("Sub-tasks", "子任务"))
        }
        .listRowBackground(CyberPalette.listRowFill)
    }

    // MARK: - Habit

    @ViewBuilder
    private var habitFields: some View {
        Section {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(HabitCadence.allCases, id: \.self) { c in
                    Button { cadence = c } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(c == .weekly ? L("N× a week", "每周 N 次") : cadenceLabel(c))
                                .font(.system(size: 15, weight: .semibold))
                            Text(cadenceHint(c))
                                .font(.system(size: 11))
                                .opacity(0.7)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                        .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                        .padding(10)
                        .foregroundStyle(cadence == c ? CyberPalette.neonCyan : .primary)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(cadence == c ? CyberPalette.neonCyan.opacity(0.1) : .primary.opacity(0.03))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(cadence == c ? CyberPalette.neonCyan : .primary.opacity(0.1), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            if cadence == .weekly {
                Stepper(value: $weeklyTarget, in: 1...7) {
                    Text(L("\(weeklyTarget) times a week", "每周 \(weeklyTarget) 次"))
                }
                .listRowBackground(CyberPalette.listRowFill)
            }
        } header: {
            Text(L("Cadence", "节奏"))
        }

        Section {
            TextField(L("What it means, why it matters (optional)", "说明：具体指什么、为什么（可不填）"),
                      text: $detail, axis: .vertical)
                .lineLimit(2...6)
        } header: {
            Text(L("Description", "说明"))
        }
        .listRowBackground(CyberPalette.listRowFill)
    }

    // MARK: - Save

    private func save() {
        guard !trimmed.isEmpty else { return }
        let n = Note(title: trimmed)
        // Inserted before the relationship is set: SwiftData can refuse a
        // link between a registered and an unregistered object.
        ctx.insert(n)
        n.folder = project
        n.projectSection = section
        n.order = ProjectOps.nextOrder(in: ctx)
        if kind == .habit {
            n.itemKind = .habit
            n.cadence = cadence
            n.weeklyTarget = cadence == .weekly ? weeklyTarget : 1
            n.bodyMarkdown = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            let subs = subtasks.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            if !subs.isEmpty {
                n.isChecklist = true
                n.bodyMarkdown = subs.map { "- [ ] " + $0 }.joined(separator: "\n")
            }
            if hasDate { n.dueDate = Calendar.current.startOfDay(for: date) }
        }
        n.touch()
        try? ctx.save()
        if let due = n.dueDate {
            DueDateNotifier.schedule(noteID: n.id, title: n.title, dueDate: due, done: false)
        }
        dismiss()
    }
}
