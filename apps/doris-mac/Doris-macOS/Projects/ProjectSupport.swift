import SwiftUI
import SwiftData
import AppKit
import CoreGraphics
import DorisCore
import DorisUI

// MARK: - Routing

/// "Open this project" requests from places that aren't the main window
/// (the desktop card, the notch's today blocks). The main window consumes
/// the pending request when it's mounted — including a window that's only
/// being created because of the request.
@MainActor
final class ProjectRouter: ObservableObject {
    static let shared = ProjectRouter()
    @Published var pending: UUID?
    private init() {}

    /// Open the main window on the project.
    func open(_ projectID: UUID) {
        pending = projectID
        AppCommands.openMainWindow()
    }
}

// MARK: - Privacy (meetings / screen sharing)

/// Hides the personal project blocks (原则 / 今日习惯 / 今晚复盘) on the
/// Today surfaces while a meeting app is on a call or the screen is being
/// shared. Fed by `MeetingDetector`'s 10-second sample.
@MainActor
final class ProjectPrivacy: ObservableObject {
    static let shared = ProjectPrivacy()
    static let hideKey = "doris.projects.hideWhenSharing"

    /// 开会、共享屏幕时隐藏项目内容 (default on).
    @Published var hideWhenSharing: Bool {
        didSet { UserDefaults.standard.set(hideWhenSharing, forKey: Self.hideKey) }
    }
    /// A meeting or a screen share is going on right now.
    @Published private(set) var sensitiveNow = false

    var shouldHide: Bool { hideWhenSharing && sensitiveNow }

    private init() {
        hideWhenSharing = UserDefaults.standard.object(forKey: Self.hideKey) as? Bool ?? true
    }

    func update(inMeeting: Bool) {
        let now = inMeeting || Self.screenIsShared()
        if now != sensitiveNow { sensitiveNow = now }
    }

    /// The window server's own "this screen is being shared" flag (macOS
    /// Screen Sharing / remote control). Screen sharing from a meeting app
    /// is covered by the meeting check itself.
    static func screenIsShared() -> Bool {
        guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (dict["CGSSessionScreenIsShared"] as? Bool) ?? false
    }
}

// MARK: - Editing helpers

@MainActor
enum ProjectEdit {
    /// Stamp, save and rebuild the project notifications. Call after any
    /// change to a project's settings.
    static func commit(_ project: Folder, _ ctx: ModelContext, notify: Bool = true) {
        project.updatedAt = Date()
        try? ctx.save()
        if notify { ProjectNotifier.sync(in: ctx) }
    }

    /// Live projects, in sidebar order.
    static func live(_ folders: [Folder]) -> [Folder] {
        folders.filter(\.isLiveProject).sorted {
            $0.position != $1.position ? $0.position < $1.position : $0.createdAt < $1.createdAt
        }
    }

    /// A project's items in their manual order.
    static func ordered(_ notes: [Note]) -> [Note] {
        notes.sorted { $0.order != $1.order ? $0.order < $1.order : $0.createdAt < $1.createdAt }
    }

    /// Drop `id` into `group` of the project: one of its own items, or (for
    /// to-dos) one from elsewhere. Lands at the group's end.
    static func drop(_ id: UUID, into group: String, of project: Folder, habit: Bool, _ ctx: ModelContext) -> Bool {
        var fd = FetchDescriptor<Note>(predicate: #Predicate { $0.id == id })
        fd.fetchLimit = 1
        guard let n = try? ctx.fetch(fd).first, n.isHabit == habit else { return false }
        if habit && n.project?.id != project.id { return false }
        n.folder = project
        n.projectSection = group
        n.order = nextOrder(project.liveItems.filter { $0.isHabit == habit })
        n.touch()
        try? ctx.save()
        return true
    }

    /// Next `order` at the end of a list.
    static func nextOrder(_ notes: [Note]) -> Double {
        (notes.map(\.order).max() ?? 0) + 1
    }

    /// Move a note to the trash (the same soft delete tasks use).
    static func trash(_ note: Note, _ ctx: ModelContext) {
        let now = Date()
        note.deleted = true
        note.deletedAt = now
        note.touch()
        try? ctx.save()
    }

    /// Group checks by habit once, instead of each habit filtering them all.
    static func checksByHabit(_ checks: [HabitCheck]) -> [UUID: [HabitCheck]] {
        Dictionary(grouping: checks, by: \.habitID)
    }

    /// Review is due on Today: enabled, not done today, and the reminder
    /// time (18:00 when there's no reminder) has passed.
    static func reviewDue(_ project: Folder, entries: [ReviewEntry], now: Date = Date()) -> Bool {
        guard project.isLiveProject, project.reviewEnabled else { return false }
        let key = DayKey.of(now)
        if entries.contains(where: { $0.projectID == project.id && $0.day == key }) { return false }
        let minute = project.reviewReminderMinute >= 0 ? project.reviewReminderMinute : 18 * 60
        let cal = Calendar.current
        let nowMinute = cal.component(.hour, from: now) * 60 + cal.component(.minute, from: now)
        return nowMinute >= minute
    }

    static func timeLabel(_ minute: Int) -> String {
        String(format: "%02d:%02d", minute / 60, minute % 60)
    }

    /// "12月17日 周四" for a day key.
    static func dayLabel(_ key: String) -> String {
        guard let d = DayKey.date(key) else { return key }
        return d.formatted(.dateTime.month(.abbreviated).day().weekday(.abbreviated))
    }
}

// MARK: - Module identity

@MainActor
enum ProjectModule: CaseIterable {
    case todos, habits, review, principles

    var title: String {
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
        case .principles: return ProjectTint.violet
        }
    }

    var symbol: String {
        switch self {
        case .todos:      return "checklist"
        case .habits:     return "circle.dashed"
        case .review:     return "moon.stars"
        case .principles: return "quote.opening"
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
}

/// A module chip under the project title / in the sidebar.
struct ProjectModuleChip: View {
    let module: ProjectModule
    var body: some View {
        Text(module.title)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(module == .todos ? Color.primary.opacity(0.85) : module.tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill((module == .todos ? Color.primary : module.tint).opacity(0.12)))
            .fixedSize()
    }
}

// MARK: - Small shared views

/// Mono caps header with a hairline, the look Today's sections use.
struct ProjectSectionHeader<Trailing: View>: View {
    let title: String
    var detail: String? = nil
    var tint: Color = .primary
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .kerning(1.5)
                .foregroundStyle(tint)
            if let detail {
                Text(detail)
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundStyle(tint.opacity(0.6))
            }
            Rectangle().fill(tint.opacity(0.2)).frame(height: 0.6)
            trailing()
        }
    }
}

extension ProjectSectionHeader where Trailing == EmptyView {
    init(title: String, detail: String? = nil, tint: Color = .primary) {
        self.init(title: title, detail: detail, tint: tint, trailing: { EmptyView() })
    }
}

/// A habit's round ring: filled when today is done, pink when today is a
/// miss / break.
struct HabitRing: View {
    let state: HabitDayState
    var size: CGFloat = 18

    var body: some View {
        let tint: Color = state == .missed ? CyberPalette.neonPink : CyberPalette.neonCyan
        ZStack {
            Circle()
                .strokeBorder(state == .empty ? Color.primary.opacity(0.4) : tint, lineWidth: size > 16 ? 2 : 1.6)
            if state == .done {
                Circle().fill(tint).padding(size * 0.18)
            } else if state == .missed {
                Image(systemName: "xmark")
                    .font(.system(size: size * 0.45, weight: .bold))
                    .foregroundStyle(tint)
            }
        }
        .frame(width: size, height: size)
    }
}

/// The last-N-days dots.
struct HabitDots: View {
    let days: [HabitDayState]
    var size: CGFloat = 9

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(days.enumerated()), id: \.offset) { _, d in
                RoundedRectangle(cornerRadius: size / 3, style: .continuous)
                    .fill(fill(d))
                    .overlay(
                        RoundedRectangle(cornerRadius: size / 3, style: .continuous)
                            .strokeBorder(d == .empty ? Color.primary.opacity(0.18) : .clear, lineWidth: 1)
                    )
                    .frame(width: size, height: size)
            }
        }
    }

    private func fill(_ d: HabitDayState) -> Color {
        switch d {
        case .done:   return CyberPalette.neonCyan
        case .missed: return CyberPalette.neonPink
        case .empty:  return .clear
        }
    }
}

/// Capsule button in the app's neon style.
struct NeonButton: View {
    let title: String
    var symbol: String? = nil
    var tint: Color = CyberPalette.neonCyan
    var filled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let symbol { Image(systemName: symbol).font(.system(size: 10, weight: .bold)) }
                Text(title).font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(filled ? Color.black.opacity(0.85) : tint)
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(filled ? tint : tint.opacity(0.10)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(filled ? .clear : tint.opacity(0.35), lineWidth: 0.6))
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .fixedSize()
        }
        .buttonStyle(.plain)
    }
}

/// Swatches from `ProjectPalette`.
struct ProjectColorPicker: View {
    @Binding var hex: String?

    var body: some View {
        HStack(spacing: 8) {
            ForEach(ProjectPalette.colors, id: \.self) { c in
                let selected = (hex ?? ProjectPalette.colors[0]).caseInsensitiveCompare(c) == .orderedSame
                Button { hex = c } label: {
                    Circle()
                        .fill(ProjectTint.color(hex: c))
                        .frame(width: 18, height: 18)
                        .overlay(Circle().stroke(Color.primary.opacity(selected ? 0.9 : 0), lineWidth: 2).padding(-3))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 3)
    }
}

/// A rounded panel the project views sit in.
struct ProjectPanel<Content: View>: View {
    var tint: Color = .primary
    var strength: Double = 0.06
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(tint.opacity(strength)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(tint.opacity(0.3), lineWidth: 0.8))
    }
}
