import SwiftUI
import SwiftData
import DorisCore
import DorisUI

// MARK: - Routes

/// Everything the 项目 screens push. One type so a stack needs a single
/// `navigationDestination` for all of it; ids rather than models so a
/// route stays a plain value (each destination resolves its model once,
/// see `FolderHost` / `HabitHost`).
enum ProjectRoute: Hashable {
    case project(UUID)
    case settings(UUID)
    case todo(UUID)
    case habit(UUID)
    case review(project: UUID, day: String)
}

/// Cross-tab navigation into the 项目 tab: a project tag tapped in 待办 or
/// 今日, or 「打开项目」 in the backlog sheet. `RootTabView` switches to the
/// tab; `ProjectsScreen` pushes the project.
@MainActor
final class ProjectRouter: ObservableObject {
    static let shared = ProjectRouter()

    /// The project to show; consumed (set back to nil) by `ProjectsScreen`.
    @Published var pendingProject: UUID?
    /// Bumped to pop the 项目 tab back to its list (after archiving or
    /// deleting the project on screen).
    @Published var popToRoot = 0

    func open(_ id: UUID) { pendingProject = id }
}

/// The destination for every `ProjectRoute`.
struct ProjectDestination: View {
    let route: ProjectRoute

    var body: some View {
        switch route {
        case .project(let id):
            FolderHost(id: id) { ProjectDetailScreen(project: $0) }
        case .settings(let id):
            FolderHost(id: id) { ProjectSettingsScreen(project: $0) }
        case .todo(let id):
            NoteDetailHost(id: id) {}
        case .habit(let id):
            HabitHost(id: id) { HabitDetailScreen(habit: $0) }
        case .review(let pid, let day):
            FolderHost(id: pid) { ReviewScreen(project: $0, day: day) }
        }
    }
}

/// Resolves a project id once into `@State` (same reason as
/// `NoteDetailHost`: list queries churning must not rebuild an editor).
struct FolderHost<Content: View>: View {
    let id: UUID
    @ViewBuilder var content: (Folder) -> Content

    @Environment(\.modelContext) private var ctx
    @State private var folder: Folder?
    @State private var resolved = false

    var body: some View {
        Group {
            if let folder {
                content(folder)
            } else if resolved {
                Text(L("Project not found", "项目不存在")).foregroundStyle(.secondary)
            } else {
                Color.clear
            }
        }
        .task {
            guard !resolved else { return }
            let id = self.id
            var fd = FetchDescriptor<Folder>(predicate: #Predicate { $0.id == id })
            fd.fetchLimit = 1
            folder = try? ctx.fetch(fd).first
            resolved = true
        }
    }
}

struct HabitHost<Content: View>: View {
    let id: UUID
    @ViewBuilder var content: (Note) -> Content

    @Environment(\.modelContext) private var ctx
    @State private var note: Note?
    @State private var resolved = false

    var body: some View {
        Group {
            if let note {
                content(note)
            } else if resolved {
                Text(L("Habit not found", "习惯不存在")).foregroundStyle(.secondary)
            } else {
                Color.clear
            }
        }
        .task {
            guard !resolved else { return }
            let id = self.id
            var fd = FetchDescriptor<Note>(predicate: #Predicate { $0.id == id })
            fd.fetchLimit = 1
            note = try? ctx.fetch(fd).first
            resolved = true
        }
    }
}

// MARK: - Modules

enum ProjectModule: String, CaseIterable, Identifiable, Hashable {
    case todos, habits, review, principles

    var id: String { rawValue }

    @MainActor var label: String {
        switch self {
        case .todos:      return L("To-dos", "待办")
        case .habits:     return L("Habits", "习惯")
        case .review:     return L("Review", "复盘")
        case .principles: return L("Principles", "原则")
        }
    }

    var tint: Color {
        switch self {
        case .todos:      return .primary
        case .habits:     return CyberPalette.neonCyan
        case .review:     return CyberPalette.neonPink
        case .principles: return ProjectStyle.violet
        }
    }

    func isOn(_ p: Folder) -> Bool {
        switch self {
        case .todos:      return p.todosEnabled
        case .habits:     return p.habitsEnabled
        case .review:     return p.reviewEnabled
        case .principles: return p.principlesEnabled
        }
    }

    static func enabled(in p: Folder) -> [ProjectModule] { allCases.filter { $0.isOn(p) } }
}

enum ProjectStyle {
    static let violet = Color(red: 0.71, green: 0.63, blue: 1.0)
    static let orange = Color(red: 1.0, green: 0.70, blue: 0.42)
}

extension Folder {
    /// The project's colour — same rule as the Mac (DorisUI `ProjectTint`).
    var tint: Color { ProjectTint.color(for: self) }
    @MainActor var displayName: String { name.isEmpty ? L("Untitled project", "未命名项目") : name }
}

// MARK: - Small views

/// Project colour square + name — the tag on a dated project to-do in
/// 待办 / 今日 / 时间轴. Tapping it opens the project in the 项目 tab.
struct ProjectTag: View {
    let project: Folder
    var compact = false

    var body: some View {
        Button {
            ProjectRouter.shared.open(project.id)
        } label: {
            HStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(project.tint)
                    .frame(width: 7, height: 7)
                Text(project.displayName)
                    .lineLimit(1)
                if !compact {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 7, weight: .bold))
                        .opacity(0.6)
                }
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(project.tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(project.tint.opacity(0.12)))
            .contentShape(Capsule())
        }
        // Its own tap target inside a list row / NavigationLink.
        .buttonStyle(.borderless)
        .accessibilityLabel(L("Open project \(project.displayName)", "打开项目 \(project.displayName)"))
    }
}

/// A habit's round check: filled when today counts as done, a cross when
/// missed / broken.
struct HabitRing: View {
    let state: HabitDayState
    var tint: Color = CyberPalette.neonCyan
    var size: CGFloat = 26

    var body: some View {
        ZStack {
            switch state {
            case .done:
                Circle().fill(tint)
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.42, weight: .heavy))
                    .foregroundStyle(.black.opacity(0.75))
            case .missed:
                Circle().strokeBorder(CyberPalette.alert, lineWidth: 2)
                Image(systemName: "xmark")
                    .font(.system(size: size * 0.38, weight: .heavy))
                    .foregroundStyle(CyberPalette.alert)
            case .empty:
                Circle().strokeBorder(.primary.opacity(0.35), lineWidth: 2)
            }
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
    }
}

/// The last days as dots, oldest first.
struct HabitDots: View {
    let days: [HabitDayState]
    var tint: Color = CyberPalette.neonCyan
    var size: CGFloat = 7

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(days.enumerated()), id: \.offset) { _, d in
                Group {
                    switch d {
                    case .done:   Circle().fill(tint)
                    case .missed: Circle().fill(CyberPalette.alert)
                    case .empty:  Circle().strokeBorder(.primary.opacity(0.22), lineWidth: 1)
                    }
                }
                .frame(width: size, height: size)
            }
        }
    }
}

struct CadenceChip: View {
    let habit: Note

    var body: some View {
        Text(habit.cadence == .weekly
             ? L("\(max(1, habit.weeklyTarget))×/week", "每周 \(max(1, habit.weeklyTarget)) 次")
             : cadenceLabel(habit.cadence))
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(CyberPalette.neonCyan)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(CyberPalette.neonCyan.opacity(0.12)))
    }
}

@MainActor func cadenceLabel(_ c: HabitCadence) -> String {
    switch c {
    case .daily:    return L("Daily", c.label)
    case .weekly:   return L("Weekly", c.label)
    case .whenever: return L("When it comes up", c.label)
    case .keep:     return L("Keep", c.label)
    }
}

@MainActor func cadenceHint(_ c: HabitCadence) -> String {
    switch c {
    case .daily:    return L("Tick it every day", c.hint)
    case .weekly:   return L("Hit the count each week", c.hint)
    case .whenever: return L("Log did / didn't when it happens", c.hint)
    case .keep:     return L("Held by default; log a break", c.hint)
    }
}

/// Mono caps header with a hairline, like the 待办 section headers.
struct ProjectGroupHeader: View {
    let title: String
    var tint: Color = .primary.opacity(0.55)
    var trailing: String?

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .kerning(1.5)
                .foregroundStyle(tint)
            if let trailing {
                Text(trailing)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced).monospacedDigit())
                    .foregroundStyle(tint.opacity(0.7))
            }
            Rectangle().fill(tint.opacity(0.25)).frame(height: 0.6)
        }
    }
}

/// Rounded glass row background used by the project screens.
struct ProjectRowBackground: View {
    var tint: Color = .primary
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if scheme == .light {
            LightCardSheet(cornerRadius: 14)
        } else {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.ultraThinMaterial.opacity(0.4))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(tint.opacity(0.14), lineWidth: 0.7)
                )
        }
    }
}

// MARK: - Scheduling

/// Date sheet for 「排期」: quick 今天 / 明天, a calendar, and 清除 when the
/// to-do already has a date (which sends a project to-do back to its
/// project only).
struct ScheduleSheet: View {
    @Bindable var note: Note
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var theme = ThemeSettings.shared

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                HStack(spacing: 8) {
                    quick(L("Today", "今天"), offset: 0)
                    quick(L("Tomorrow", "明天"), offset: 1)
                    quick(L("In a week", "一周后"), offset: 7)
                }
                DatePicker(
                    L("Date", "日期"),
                    selection: Binding(
                        get: { note.dueDate ?? Date() },
                        set: { set($0) }
                    ),
                    displayedComponents: [.date]
                )
                .datePickerStyle(.graphical)
                .tint(CyberPalette.neonCyan)

                if note.dueDate != nil {
                    Button(role: .destructive) {
                        note.dueDate = nil
                        note.touch()
                        try? ctx.save()
                        dismiss()
                    } label: {
                        Label(note.project != nil
                              ? L("Clear date (back to the project only)", "清除日期（只留在项目里）")
                              : L("Clear due date", "清除截止日期"),
                              systemImage: "xmark.circle")
                            .foregroundStyle(.red)
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }
            .padding()
            .navigationTitle(L("Schedule", "排期"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("Done", "完成")) { dismiss() }
                        .foregroundStyle(CyberPalette.neonCyan)
                }
            }
            .background { CyberBackground().ignoresSafeArea() }
        }
        .preferredColorScheme(theme.mode.colorScheme)
        .presentationDetents([.large])
    }

    private func quick(_ title: String, offset: Int) -> some View {
        Button {
            let day = Calendar.current.date(byAdding: .day, value: offset,
                                            to: Calendar.current.startOfDay(for: Date())) ?? Date()
            set(day)
            dismiss()
        } label: {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(Capsule().fill(CyberPalette.neonCyan.opacity(0.12)))
                .foregroundStyle(CyberPalette.neonCyan)
        }
        .buttonStyle(.plain)
    }

    private func set(_ date: Date) {
        note.dueDate = date
        note.touch()
        try? ctx.save()
        DueDateNotifier.schedule(noteID: note.id, title: note.title, dueDate: date, done: note.done)
    }
}

// MARK: - Helpers

extension Sequence where Element == HabitCheck {
    func byHabit() -> [UUID: [HabitCheck]] { Dictionary(grouping: self, by: \.habitID) }
}

extension Note {
    /// Marks the to-do done / not done the way every surface does.
    func setDone(_ done: Bool) {
        self.done = done
        completedAt = done ? Date() : nil
        touch()
    }
}

enum ProjectOps {
    /// Next `order` for a new to-do: after everything, so a project to-do
    /// that later gets a date lands at the end of 日常 in 待办.
    @MainActor static func nextOrder(in ctx: ModelContext) -> Double {
        var fd = FetchDescriptor<Note>(sortBy: [SortDescriptor(\.order, order: .reverse)])
        fd.fetchLimit = 1
        return ((try? ctx.fetch(fd).first?.order) ?? 0) + 1
    }

    /// Move a to-do into a project (or out of one with nil).
    @MainActor static func move(_ note: Note, to project: Folder?, in ctx: ModelContext) {
        note.folder = project
        note.projectSection = ""
        note.touch()
        try? ctx.save()
    }

    /// Stamp, save and re-plan the project's notifications — after every
    /// settings change.
    @MainActor static func commit(_ project: Folder, in ctx: ModelContext, notify: Bool = true) {
        project.updatedAt = Date()
        try? ctx.save()
        if notify { ProjectNotifier.sync(in: ctx) }
    }

    /// Trash a habit or to-do like the rest of Doris does.
    @MainActor static func trash(_ note: Note, in ctx: ModelContext) {
        let now = Date()
        note.deleted = true
        note.deletedAt = now
        note.touch()
        try? ctx.save()
    }
}

// MARK: - Project chip in the task editor

/// The task editor's 项目 chip: which project the to-do belongs to (and
/// its group), or 「不属于项目」.
struct NoteProjectChip: View {
    @Bindable var note: Note
    @Environment(\.modelContext) private var ctx
    @ObservedObject private var lang = LanguageSettings.shared

    // Only `isProject` in the predicate (a longer one overwhelms the type
    // checker); live ones picked in memory.
    @Query(filter: #Predicate<Folder> { $0.isProject }, sort: [SortDescriptor(\Folder.position)])
    private var allProjects: [Folder]
    private var projects: [Folder] { allProjects.filter(\.isLiveProject) }

    var body: some View {
        let targets = projects.filter(\.todosEnabled)
        if !targets.isEmpty || note.project != nil {
            Menu {
                ForEach(targets) { p in
                    Button {
                        ProjectOps.move(note, to: p, in: ctx)
                    } label: {
                        if note.project?.id == p.id { Label(p.displayName, systemImage: "checkmark") } else { Text(p.displayName) }
                    }
                }
                if let p = note.project, !p.sections.isEmpty {
                    Divider()
                    Picker(L("Group", "分组"), selection: Binding(
                        get: { p.sections.contains(note.projectSection) ? note.projectSection : "" },
                        set: { note.projectSection = $0; note.touch(); try? ctx.save() }
                    )) {
                        Text(L("No group", "不分组")).tag("")
                        ForEach(p.sections, id: \.self) { Text($0).tag($0) }
                    }
                }
                if note.project != nil {
                    Divider()
                    Button(L("Not in a project", "不属于项目")) { ProjectOps.move(note, to: nil, in: ctx) }
                }
            } label: {
                HStack(spacing: 4) {
                    if let p = note.project {
                        RoundedRectangle(cornerRadius: 2).fill(p.tint).frame(width: 7, height: 7)
                        Text(p.displayName).lineLimit(1)
                    } else {
                        Image(systemName: "square.stack.3d.up").font(.system(size: 10, weight: .semibold))
                        Text(L("Project", "项目"))
                    }
                }
                .font(.caption)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .foregroundStyle(note.project?.tint ?? .primary.opacity(0.5))
                .background(Capsule().fill((note.project?.tint ?? .primary).opacity(0.12)))
            }
        }
    }
}
