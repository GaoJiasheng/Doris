import SwiftUI
import SwiftData
import DorisCore

/// What a history or archive row opens: a to-do, habit or project, by id —
/// it may be archived, in the trash, or gone.
public struct HistoryTarget: Hashable, Identifiable {
    public let id: UUID
    public init(_ id: UUID) { self.id = id }
}

// MARK: - Words

@MainActor
enum HistoryText {
    /// "2027-01-01 14:03", or with seconds: exact times are the point here.
    static func time(_ d: Date, seconds: Bool = false) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = seconds ? "yyyy-MM-dd HH:mm:ss" : "yyyy-MM-dd HH:mm"
        return f.string(from: d)
    }

    static func month(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month], from: d)
        let en = d.formatted(.dateTime.year().month(.wide).locale(Locale(identifier: "en_US")))
        return L(en, "\(c.year ?? 0) 年 \(c.month ?? 0) 月")
    }

    static func label(_ i: HistoryItem) -> String {
        switch i.op {
        case .created:      return L("Created", "新建")
        case .renamed:      return i.subject == .project ? L("Renamed", "改名") : L("Retitled", "改标题")
        case .edited:       return L("Edited the content", "修改内容")
        case .scheduled:
            if i.to.isEmpty { return L("Cleared the date", "清除日期") }
            return i.from.isEmpty ? L("Scheduled", "设定日期") : L("Changed the date", "改日期")
        case .completed:    return L("Completed", "完成")
        case .reopened:     return L("Reopened", "重开")
        case .itemDone:     return L("Ticked a sub-task", "勾选子任务")
        case .itemReopened: return L("Unticked a sub-task", "取消勾选子任务")
        case .archived:     return L("Archived", "归档")
        case .unarchived:   return L("Restored from the archive", "从归档恢复")
        case .moved:        return L("Moved", "移动")
        case .pinned:       return i.to.isEmpty ? L("Unpinned", "取消置顶") : L("Pinned", "置顶")
        case .settings:     return L("Changed settings", "修改设置")
        case .trashed:      return L("Moved to the trash", "移到回收站")
        case .restored:     return L("Restored from the trash", "从回收站恢复")
        case .emptied:      return L("Trash emptied", "清空回收站")
        case .purged:       return L("Deleted for good", "彻底删除")
        case .habitDone:    return L("Checked in", "打卡")
        case .habitMissed:  return L("Marked as missed", "记为没做到")
        case .habitUndone:  return L("Undid a mark", "撤销打卡")
        case .reviewed:     return L("Wrote a review", "写复盘")
        case .reviewSkipped: return L("Skipped the review", "跳过复盘")
        }
    }

    static func detail(_ i: HistoryItem) -> String? {
        func arrow(_ none: String) -> String {
            "\(i.from.isEmpty ? none : i.from) → \(i.to.isEmpty ? none : i.to)"
        }
        switch i.op {
        case .renamed:   return arrow(L("(blank)", "（空）"))
        case .scheduled: return i.from.isEmpty ? i.to : i.to.isEmpty ? i.from : arrow("")
        case .moved:     return arrow(L("No project", "不属于项目"))
        case .pinned:
            let s = i.to.isEmpty ? i.from : i.to
            return s == "longTerm" ? L("Long-term", "长期") : nil
        case .itemDone, .itemReopened, .habitDone, .habitMissed, .reviewed, .reviewSkipped:
            return i.to.isEmpty ? nil : i.to
        case .settings:
            let names = i.to.split(separator: ",").map { key -> String in
                switch key {
                case "modules":    return L("modules", "模块")
                case "sections":   return L("groups", "分组")
                case "principles": return L("principles", "原则")
                case "questions":  return L("review questions", "复盘问题")
                case "reminder":   return L("reminder", "提醒时间")
                case "cadence":    return L("frequency", "频率")
                default:           return String(key)
                }
            }
            return names.joined(separator: L(", ", "、"))
        default: return nil
        }
    }

    /// 「Codex · MacBook Pro」.
    static func who(_ i: HistoryItem) -> String? {
        var parts: [String] = []
        switch i.actor.kind {
        case .user: break
        case .agent: parts.append(i.actor.name.isEmpty ? "Agent" : i.actor.name)
        case .system: parts.append(L("Doris, automatically", "Doris 自动"))
        case .unknown: break
        }
        if !i.device.isEmpty { parts.append(i.device) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func symbol(_ op: HistoryOp) -> String {
        switch op {
        case .created: return "plus"
        case .renamed, .edited: return "pencil"
        case .scheduled: return "calendar"
        case .completed, .itemDone, .habitDone: return "checkmark"
        case .reopened, .itemReopened, .habitUndone: return "arrow.uturn.backward"
        case .archived: return "archivebox"
        case .unarchived, .restored: return "tray.and.arrow.up"
        case .moved: return "arrow.right"
        case .pinned: return "pin"
        case .settings: return "slider.horizontal.3"
        case .trashed, .emptied, .purged: return "trash"
        case .habitMissed: return "xmark"
        case .reviewed, .reviewSkipped: return "text.book.closed"
        }
    }

    static func tint(_ op: HistoryOp) -> Color {
        switch op {
        case .completed, .itemDone, .habitDone: return CyberPalette.doneAccent
        case .trashed, .emptied, .purged, .habitMissed: return CyberPalette.neonPink
        case .archived, .unarchived, .restored: return CyberPalette.neonCyan
        default: return .primary.opacity(0.55)
        }
    }
}

// MARK: - Timeline

/// One line: what, the change, exact time, by whom and where.
struct HistoryLine: View {
    let item: HistoryItem
    /// In the log of everything: lead with what it happened to.
    var showsTitle = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: HistoryText.symbol(item.op))
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(HistoryText.tint(item.op))
                .frame(width: 22, height: 22)
                .background(Circle().fill(HistoryText.tint(item.op).opacity(0.13)))
            VStack(alignment: .leading, spacing: 2) {
                if showsTitle {
                    Text(item.title.isEmpty ? L("Untitled", "无标题") : item.title)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                }
                Text(HistoryText.label(item))
                    .font(.system(size: 13, weight: showsTitle ? .regular : .medium))
                    + Text(HistoryText.detail(item).map { "  " + $0 } ?? "")
                    .font(.system(size: 12.5))
                    .foregroundColor(.secondary)
                HStack(spacing: 6) {
                    Text(HistoryText.time(item.at, seconds: true)).monospacedDigit()
                    if item.estimated {
                        Text(L("estimated", "估计值"))
                            .padding(.horizontal, 5)
                            .background(Capsule().fill(ProjectTint.orange.opacity(0.18)))
                            .help(L("The exact time wasn't recorded back then; this is the last change.",
                                    "当时没有记下准确时间，这里用的是最后修改时间。"))
                    }
                    if let who = HistoryText.who(item) { Text(who).lineLimit(1) }
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
    }
}

/// Everything done to one to-do, habit or project, newest first.
public struct HistoryTimelineView: View {
    @Query private var events: [HistoryEvent]
    @Query private var notes: [Note]
    @Query private var projects: [Folder]
    @Query private var checks: [HabitCheck]
    @Query private var reviews: [ReviewEntry]
    @ObservedObject private var lang = LanguageSettings.shared

    public init(id: UUID) {
        _events = Query(filter: #Predicate<HistoryEvent> { $0.subjectID == id })
        _notes = Query(filter: #Predicate<Note> { $0.id == id })
        _projects = Query(filter: #Predicate<Folder> { $0.id == id })
        _checks = Query(filter: #Predicate<HabitCheck> { $0.habitID == id })
        _reviews = Query(filter: #Predicate<ReviewEntry> { $0.projectID == id })
    }

    public var body: some View {
        let items = HistoryTimeline.items(events: events, notes: notes, projects: projects, checks: checks, reviews: reviews)
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(items) { HistoryLine(item: $0) }
            if items.contains(where: { $0.actor.kind == .unknown }) {
                Text(L("Lines without a device come from times kept before history was recorded; changes in between weren't saved back then.",
                       "没有标注设备的，是开始记录操作之前留下的时间；那之前的中间操作当时没有保存。"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .padding(.top, 8)
            }
        }
    }
}

/// The timeline in a popover (Mac) or sheet (iPhone, iPad).
public struct HistoryButton<Label: View>: View {
    let id: UUID
    let label: Label
    @State private var showing = false

    public init(id: UUID, @ViewBuilder label: () -> Label) {
        self.id = id
        self.label = label()
    }

    public var body: some View {
        Button { showing = true } label: { label }
            .help(L("History", "操作记录"))
            .accessibilityLabel(L("History", "操作记录"))
            #if os(macOS)
            .popover(isPresented: $showing, arrowEdge: .bottom) {
                ScrollView { HistoryTimelineView(id: id).padding(16) }
                    .frame(width: 380, height: 360)
            }
            #else
            .sheet(isPresented: $showing) {
                NavigationStack {
                    ScrollView { HistoryTimelineView(id: id).padding(18) }
                        .navigationTitle(L("History", "操作记录"))
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) { Button(L("Done", "完成")) { showing = false } }
                        }
                }
                .presentationDetents([.medium, .large])
            }
            #endif
    }
}

// MARK: - Archive

/// The archive: to-dos and projects put away, plus the log of everything
/// that was done. Searchable, and filtered by time.
public struct ArchiveBrowser: View {
    enum Tab: Hashable { case all, tasks, projects, log }
    enum Range: Hashable { case any, week, month, year, custom }

    let onOpen: (HistoryTarget) -> Void
    @Environment(\.modelContext) private var ctx
    @ObservedObject private var lang = LanguageSettings.shared
    @Query(filter: #Predicate<Note> { $0.archived && $0.deletedAt == nil }) private var notes: [Note]
    @Query(filter: #Predicate<Folder> { $0.isProject }) private var folders: [Folder]
    /// Only its count is used: to reload the log when iCloud adds lines.
    @Query private var events: [HistoryEvent]

    @State private var tab: Tab
    @State private var search = ""
    @State private var range: Range = .any
    @State private var from = Calendar.current.date(byAdding: .month, value: -1, to: Date()) ?? Date()
    @State private var to = Date()
    @State private var log: [HistoryItem] = []
    @State private var logLimit = 200

    public init(onOpen: @escaping (HistoryTarget) -> Void) {
        self.init(tab: .all, onOpen: onOpen)
    }

    init(tab: Tab, onOpen: @escaping (HistoryTarget) -> Void) {
        _tab = State(initialValue: tab)
        self.onOpen = onOpen
    }

    public var body: some View {
        VStack(spacing: 10) {
            controls
            if tab == .log { logList } else { archiveList }
        }
        .task(id: "\(tab)\(events.count)") { if tab == .log { log = HistoryStore.all(in: ctx) } }
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave).receive(on: RunLoop.main)) { _ in
            if tab == .log { log = HistoryStore.all(in: ctx) }
        }
    }

    // MARK: Filters

    private var controls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("", selection: $tab) {
                Text(L("All", "全部")).tag(Tab.all)
                Text(L("To-dos", "待办")).tag(Tab.tasks)
                Text(L("Projects", "项目")).tag(Tab.projects)
                Text(L("History", "操作记录")).tag(Tab.log)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(.secondary)
                    TextField(tab == .log ? L("Search history", "搜索操作记录") : L("Search titles and content", "搜索标题和内容"),
                              text: $search)
                        .textFieldStyle(.plain)
                        .autocorrectionDisabled()
                    if !search.isEmpty {
                        Button { search = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(L("Clear", "清除"))
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 9).fill(Color.primary.opacity(0.06)))
                Picker(L("Time", "时间"), selection: $range) {
                    Text(L("Any time", "不限时间")).tag(Range.any)
                    Text(L("Last 7 days", "最近 7 天")).tag(Range.week)
                    Text(L("Last 30 days", "最近 30 天")).tag(Range.month)
                    Text(L("This year", "今年")).tag(Range.year)
                    Text(L("Custom…", "自定义…")).tag(Range.custom)
                }
                .labelsHidden()
                .fixedSize()
            }
            if range == .custom {
                HStack(spacing: 8) {
                    DatePicker(L("From", "从"), selection: $from, in: ...to, displayedComponents: .date)
                    DatePicker(L("to", "到"), selection: $to, in: from..., displayedComponents: .date)
                }
                .font(.system(size: 12))
                .fixedSize()
            }
        }
    }

    private var bounds: (since: Date?, until: Date?) {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        switch range {
        case .any:   return (nil, nil)
        case .week:  return (cal.date(byAdding: .day, value: -6, to: today), nil)
        case .month: return (cal.date(byAdding: .day, value: -29, to: today), nil)
        case .year:  return (cal.dateInterval(of: .year, for: today)?.start, nil)
        case .custom:
            return (cal.startOfDay(for: from), cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: to)))
        }
    }

    // MARK: Archived items

    private struct Row: Identifiable {
        let id: UUID
        let title: String
        let at: Date
        let estimated: Bool
        let project: Folder?
        let isProject: Bool
        let done: Bool
        let text: String
    }

    private var rows: [Row] {
        var out: [Row] = []
        if tab != .projects {
            out += notes.map { n in
                Row(id: n.id, title: n.title, at: n.archivedAt ?? n.updatedAt, estimated: n.archivedAt == nil,
                    project: n.project, isProject: false, done: n.done,
                    text: [n.title, n.bodyMarkdown, n.project?.name ?? ""].joined(separator: "\n"))
            }
        }
        if tab != .tasks {
            out += folders.filter { $0.deletedAt == nil }.compactMap { p in
                p.archivedAt.map {
                    Row(id: p.id, title: p.name, at: $0, estimated: false, project: p, isProject: true, done: false,
                        text: [p.name, p.principlesText, p.sectionsText].joined(separator: "\n"))
                }
            }
        }
        let words = HistoryTimeline.words(search), (since, until) = bounds
        return out.filter { r in
            if let since, r.at < since { return false }
            if let until, r.at >= until { return false }
            return words.allSatisfy { r.text.localizedCaseInsensitiveContains($0) }
        }
        .sorted { $0.at > $1.at }
    }

    private var filtering: Bool { !search.isEmpty || range != .any }

    private var archiveList: some View {
        let rows = rows
        let months = Dictionary(grouping: rows) { HistoryText.month($0.at) }
            .sorted { ($0.value.first?.at ?? .distantPast) > ($1.value.first?.at ?? .distantPast) }
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                if rows.isEmpty {
                    empty(filtering ? L("Nothing matches", "没有符合条件的内容") : L("Nothing archived", "还没有归档"),
                          filtering ? nil : L("What you archive on any device is kept here for good, until you delete it yourself.",
                                              "在任意设备上归档的内容都会一直保留在这里，除非你自己删除。"))
                }
                ForEach(months, id: \.key) { month, list in
                    header(month, count: list.count)
                    ForEach(list) { row($0) }
                }
            }
            .padding(.bottom, 20)
        }
    }

    private func header(_ title: String, count: Int) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.system(size: 11.5, weight: .bold))
            Text("\(count)").font(.system(size: 11).monospacedDigit())
        }
        .foregroundStyle(.secondary)
        .padding(.top, 10)
        .padding(.bottom, 2)
    }

    private func row(_ r: Row) -> some View {
        Button { onOpen(HistoryTarget(r.id)) } label: {
            HStack(spacing: 10) {
                Image(systemName: r.isProject ? "square.stack.3d.up" : r.done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(r.isProject ? ProjectTint.color(hex: r.project?.colorHex)
                                     : r.done ? CyberPalette.doneAccent : Color.primary.opacity(0.4))
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text(r.title.isEmpty ? L("Untitled", "无标题") : r.title)
                        .font(.system(size: 14))
                        .lineLimit(1)
                    HStack(spacing: 5) {
                        Text(L("Archived ", "归档于 ") + HistoryText.time(r.at)).monospacedDigit()
                        if r.estimated { Text(L("(estimated)", "（估计值）")) }
                        if !r.isProject, let p = r.project { Text("· \(p.name)").lineLimit(1) }
                    }
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color.primary.opacity(0.035)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Log

    private var logList: some View {
        let (since, until) = bounds
        let items = HistoryTimeline.filter(log, text: search, since: since, until: until)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if items.isEmpty { empty(L("No history here", "没有符合条件的记录"), nil) }
                ForEach(items.prefix(logLimit)) { i in
                    Button { onOpen(HistoryTarget(i.subjectID)) } label: { HistoryLine(item: i, showsTitle: true) }
                        .buttonStyle(.plain)
                }
                if items.count > logLimit {
                    Button(L("Show more", "显示更多")) { logLimit += 200 }.padding(.vertical, 10)
                }
            }
            .padding(.bottom, 20)
        }
    }

    private func empty(_ title: String, _ detail: String?) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "archivebox").font(.system(size: 30, weight: .light))
            Text(title).font(.system(size: 14, weight: .medium))
            if let detail { Text(detail).font(.system(size: 12)).multilineTextAlignment(.center) }
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 50)
    }
}

// MARK: - One item

/// One to-do, habit or project out of the archive or the log, read-only:
/// its content, its times, and everything that was done to it.
public struct ArchiveDetail: View {
    let target: HistoryTarget
    let onOpen: (HistoryTarget) -> Void
    let onClose: () -> Void
    @Query private var notes: [Note]
    @Query private var projects: [Folder]
    @Query(filter: #Predicate<Folder> { $0.isProject }) private var allProjects: [Folder]
    @Environment(\.modelContext) private var ctx
    @ObservedObject private var lang = LanguageSettings.shared
    @State private var confirmingDelete = false

    /// - Parameter onClose: after the item was deleted.
    public init(target: HistoryTarget, onOpen: @escaping (HistoryTarget) -> Void, onClose: @escaping () -> Void) {
        self.target = target
        self.onOpen = onOpen
        self.onClose = onClose
        let id = target.id
        _notes = Query(filter: #Predicate<Note> { $0.id == id })
        _projects = Query(filter: #Predicate<Folder> { $0.id == id })
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let n = notes.first {
                    title(n.title, archived: n.archived, trashed: n.isTrashed, done: n.done, at: n.archivedAt ?? n.updatedAt)
                    actions(archived: n.archived, trashed: n.isTrashed)
                    if let p = n.project {
                        Label(p.name + (n.projectSection.isEmpty ? "" : " / " + n.projectSection), systemImage: "square.stack.3d.up")
                            .font(.system(size: 12.5))
                            .foregroundStyle(ProjectTint.color(for: p))
                    }
                    if let due = n.dueDate {
                        Label(L("Due ", "日期 ") + DayKey.of(due), systemImage: "calendar")
                            .font(.system(size: 12.5)).foregroundStyle(.secondary)
                    }
                    content(n)
                } else if let p = projects.first {
                    title(p.name, archived: p.archivedAt != nil, trashed: p.deletedAt != nil, done: false, at: p.archivedAt ?? p.updatedAt)
                    actions(archived: p.archivedAt != nil, trashed: p.deletedAt != nil)
                    content(p)
                } else {
                    Text(L("This was deleted for good. Its history is kept.", "内容已经彻底删除，操作记录仍然保留。"))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 6) {
                    heading(L("History", "操作记录"))
                    HistoryTimelineView(id: target.id)
                }
            }
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(.bottom, 28)
        }
        .alert(L("Delete this?", "删除这一条？"), isPresented: $confirmingDelete) {
            Button(L("Delete", "删除"), role: .destructive, action: delete)
            Button(L("Cancel", "取消"), role: .cancel) {}
        } message: {
            Text(projects.isEmpty
                 ? L("It moves to the trash and its content is deleted for good after 30 days. Its history stays.",
                     "会移到回收站，30 天后彻底删除内容。操作记录会一直保留。")
                 : L("The project and everything in it move to the trash; the to-dos are deleted for good after 30 days. The history stays.",
                     "项目和里面的所有内容都会移到回收站，其中的待办 30 天后彻底删除。操作记录会一直保留。"))
        }
    }

    private func heading(_ s: String) -> some View {
        Text(s).font(.system(size: 12, weight: .bold)).foregroundStyle(.secondary)
    }

    private func title(_ text: String, archived: Bool, trashed: Bool, done: Bool, at: Date) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(text.isEmpty ? L("Untitled", "无标题") : text)
                .font(.system(size: 20, weight: .bold))
                .textSelection(.enabled)
            HStack(spacing: 8) {
                if trashed { Text(L("In the trash", "在回收站")).foregroundStyle(CyberPalette.neonPink) }
                else if archived { Text(L("Archived ", "归档于 ") + HistoryText.time(at)).monospacedDigit() }
                else { Text(L("Active", "未归档")) }
                if done { Text(L("Completed", "已完成")).foregroundStyle(CyberPalette.doneAccent) }
            }
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func actions(archived: Bool, trashed: Bool) -> some View {
        if archived || trashed {
            HStack(spacing: 10) {
                Button(action: restore) { Label(L("Restore", "恢复"), systemImage: "arrow.uturn.backward") }
                    .buttonStyle(.bordered)
                if !trashed {
                    Button(role: .destructive) { confirmingDelete = true } label: {
                        Label(L("Delete…", "删除…"), systemImage: "trash")
                    }
                    .buttonStyle(.bordered)
                    .tint(.red)
                }
            }
            .controlSize(.small)
        }
    }

    // MARK: Content

    @ViewBuilder
    private func content(_ n: Note) -> some View {
        let lines = n.bodyMarkdown.components(separatedBy: "\n")
        if !n.bodyMarkdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in bodyLine(line) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
        }
    }

    @ViewBuilder
    private func bodyLine(_ line: String) -> some View {
        if let ref = NoteImageMarkup.parse(line: line) {
            NoteImageView(ref: ref)
        } else if line.hasPrefix("- [ ]") || line.lowercased().hasPrefix("- [x]") {
            let done = !line.hasPrefix("- [ ]")
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Image(systemName: done ? "checkmark.square.fill" : "square")
                    .font(.system(size: 12))
                    .foregroundStyle(done ? CyberPalette.doneAccent : Color.primary.opacity(0.45))
                Text(Self.plain(String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)))
                    .strikethrough(done)
                    .foregroundStyle(done ? .secondary : .primary)
                    .textSelection(.enabled)
            }
            .font(.system(size: 13.5))
        } else {
            Text(Self.plain(line).isEmpty ? " " : Self.plain(line))
                .font(.system(size: 13.5))
                .textSelection(.enabled)
        }
    }

    private static func plain(_ s: String) -> String { NoteInlineMarkup.plain(s) }

    @ViewBuilder
    private func content(_ p: Folder) -> some View {
        let items = (p.notes ?? []).filter { !$0.isTrashed || p.deletedAt != nil }
            .sorted { $0.order != $1.order ? $0.order < $1.order : $0.createdAt < $1.createdAt }
        if !p.principles.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                heading(L("Principles", "原则"))
                ForEach(p.principles, id: \.self) { Text("· " + $0).font(.system(size: 13)) }
            }
        }
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                heading(L("In this project (\(items.count))", "项目里的内容（\(items.count)）"))
                ForEach(items) { n in
                    Button { onOpen(HistoryTarget(n.id)) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: n.isHabit ? "repeat" : n.done ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 12))
                                .foregroundStyle(n.done ? CyberPalette.doneAccent : Color.primary.opacity(0.45))
                                .frame(width: 18)
                            Text(n.title.isEmpty ? L("Untitled", "无标题") : n.title).font(.system(size: 13.5)).lineLimit(1)
                            if !p.groupName(of: n).isEmpty {
                                Text(n.projectSection).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            if n.archived { Text(L("Archived", "已归档")).font(.system(size: 11)).foregroundStyle(.secondary) }
                            Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: Changes

    private func restore() {
        if let n = notes.first {
            if n.isTrashed { n.untrash() } else { n.unarchive() }
        } else if let p = projects.first {
            if p.deletedAt != nil { p.untrashProject() } else { p.unarchiveProject(among: allProjects) }
        }
        try? ctx.save()
        ProjectNotifier.sync(in: ctx)
    }

    private func delete() {
        if let n = notes.first { n.trash() } else { projects.first?.trashProject() }
        try? ctx.save()
        ProjectNotifier.sync(in: ctx)
        onClose()
    }
}

/// The archive with its own back button, for the Mac's windows.
public struct ArchivePane: View {
    @State private var path: [HistoryTarget] = []
    @ObservedObject private var lang = LanguageSettings.shared

    public init() {}

    public var body: some View {
        ZStack {
            // Kept alive underneath, so going back finds the same search
            // and scroll position.
            ArchiveBrowser { path.append($0) }
                .opacity(path.isEmpty ? 1 : 0)
                .allowsHitTesting(path.isEmpty)
                .accessibilityHidden(!path.isEmpty)
            if let target = path.last {
                VStack(alignment: .leading, spacing: 10) {
                    Button { path.removeLast() } label: {
                        Label(L("Back", "返回"), systemImage: "chevron.left")
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(Color.primary.opacity(0.06)))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.escape, modifiers: [])
                    ArchiveDetail(target: target, onOpen: { path.append($0) }, onClose: { path.removeLast() })
                        .id(target)
                }
            }
        }
    }
}
