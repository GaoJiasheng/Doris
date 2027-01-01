import SwiftUI
import SwiftData
import AppKit
import DorisCore
import DorisUI

/// A transparent region that drags the (borderless) window — used behind the
/// header strip so it acts like a title bar. The window has
/// `isMovableByWindowBackground = false`, so the split divider + content keep
/// their own drag/resize behavior; only this region moves the window.
private struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragNSView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
    private final class DragNSView: NSView {
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    }
}

/// The main window's content — also the popup the notch and the desktop pet
/// open (a separate transient window; see MainWindowController). Adaptive cyber backdrop (dark or light, controlled by
/// `ThemeSettings`) and neon-stroked cards; the header carries the tabs,
/// sync, theme and settings. (The animated-character sidebar is gone: the
/// character lives in the notch logo and the desktop pet.)
struct MainWindowView: View {
    @ObservedObject private var lang = LanguageSettings.shared
    /// Observed here (not just at the controller's view construction)
    /// so flipping the theme via the toolbar / Settings triggers a
    /// SwiftUI re-evaluation. Without this binding the window kept
    /// whatever colorScheme was captured at first mount.
    @ObservedObject private var theme = ThemeSettings.shared
    /// The content is laid out at window size ÷ zoom, so the window's
    /// minimum grows with the zoom: at 110% a 540pt window would leave
    /// only 491pt to lay out in.
    @ObservedObject private var zoom = ZoomSettings.shared
    /// The smallest layout (in content points, before zoom) everything is
    /// designed to fit.
    static let minimumSize = CGSize(width: 540, height: 520)
    /// `MainWindowController.windowID` of the window this view is in.
    var windowID: String = ""
    /// Closes the window this view is in (main window or popup).
    var onClose: () -> Void = {}
    @State private var tab: Tab = .today
    /// Kept here so the notch can pick the Stats tab before the page exists.
    @State private var statsMetric: ActivityMetric = .tokens
    /// Lifted up from `MainNotesList` so the detail header (DORIS
    /// brand + tab buttons) can hide while editing — the editor gets
    /// the entire detail pane. Shared with `MainTodayView` too, so
    /// tapping a pinned/upcoming card on Today opens the same editor
    /// surface used by the TODO tab.
    @State private var editingNote: Note?
    /// Used to fetch a note by id when the focus ring is clicked
    /// (`.dorisOpenNote`) so we can drop straight into its editor.
    @Environment(\.modelContext) private var ctx
    /// The project the 项目 tab shows — set here so a project tag or a
    /// router request can pick it before the tab is on screen.
    @State private var projectID: UUID?
    @ObservedObject private var projectRouter = ProjectRouter.shared

    enum Tab: Hashable { case today, events, notes, projects, tokens }

    var body: some View {
        ZStack {
            CyberBackground(haloIntensity: 0.7)
            detail.dorisZoom()
                .scrollContentBackground(.hidden)
        }
        .frame(minWidth: Self.minimumSize.width * zoom.scale,
               minHeight: Self.minimumSize.height * zoom.scale)
        // The window is borderless + clear, so the content's own rounded
        // shape IS the visible window (with the window's drop shadow). Round
        // the corners + add a hairline edge so it reads as a real window, not
        // a flush rectangle.
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
        .preferredColorScheme(theme.mode.colorScheme)
        // Cmd-+ / Cmd-− / Cmd-0 are intercepted by
        // `MainWindowController.installZoomKeyMonitor` (NSEvent
        // local monitor). The keypress mutates `ZoomSettings.shared.scale`;
        // each `dorisZoom()` above observes that setting and
        // re-renders with the new scale. Dragging the window border
        // is unchanged — it resizes the window's content area,
        // which `dorisZoom()` reflows into without changing the
        // visual font size. So Cmd-+ scales fonts/icons, drag
        // expands layout space.
    }

    // MARK: - Detail

    private var detail: some View {
        // In-content header as a plain HStack at the top of the detail. The
        // window is now BORDERLESS (no title bar), so there is no title-bar
        // safe-area inset to leave a band and no drag strip to steal clicks —
        // the header sits flush at the very top and is fully clickable, with
        // full control over left / Spacer / right alignment (just like the
        // dropdown panel, which is also borderless).
        VStack(spacing: 0) {
            detailHeader
            Group {
                switch tab {
                case .today:  MainTodayView(editing: $editingNote, onOpenTokens: { tab = .tokens })
                case .events: MainEventsList()
                case .notes:  MainNotesList(editing: $editingNote)
                case .projects: ProjectsTabView(selectedID: $projectID)
                case .tokens: MainTokensView(metric: $statsMetric)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .scrollContentBackground(.hidden)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Focus-ring click → open that note's editor. Fetch by id from our
        // own context and set `editingNote` (the editor shows regardless of
        // the current tab).
        .onReceive(NotificationCenter.default.publisher(for: .dorisShowPage)) { note in
            guard note.object as? String == windowID,
                  let page = note.userInfo?["page"] as? NotchPage else { return }
            editingNote = nil
            switch page {
            case .tasks:
                tab = .notes
            case .stats(let metric):
                statsMetric = metric
                tab = .tokens
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .dorisOpenNote)) { note in
            guard let id = note.object as? UUID else { return }
            var fd = FetchDescriptor<Note>(predicate: #Predicate { $0.id == id })
            fd.fetchLimit = 1
            // Opening the note is all we do here — if the focus was on a
            // SUB-task, `ChecklistEditorView` sees the same notification and
            // puts the caret on the matching line itself.
            guard let target = try? ctx.fetch(fd).first else { return }
            editingNote = target
        }
        // A project tag on a task row → that project.
        .onReceive(NotificationCenter.default.publisher(for: .dorisProjectTagTapped)) { note in
            guard let id = note.object as? UUID else { return }
            openProject(id)
        }
        // Today's 项目进展 "all" link → the 项目 tab as it was.
        .onReceive(NotificationCenter.default.publisher(for: .dorisProjectsTabRequested)) { _ in
            editingNote = nil
            tab = .projects
        }
        // "Open this project" from outside the window (desktop card, the
        // Today blocks). Published values replay on subscribe, so a window
        // created by the request still sees it.
        .onReceive(projectRouter.$pending) { id in
            guard let id else { return }
            projectRouter.pending = nil
            openProject(id)
        }
    }

    private func openProject(_ id: UUID) {
        editingNote = nil
        projectID = id
        tab = .projects
    }

    /// Right-pane header: DORIS brand on the left, tab buttons next to
    /// it, and the sync + theme actions tucked on the trailing edge.
    /// We pulled those two off the window toolbar so the title bar
    /// stays minimal and the whole "navigation strip" reads as one row.
    private var detailHeader: some View {
        // Widest row first: ViewThatFits keeps the first one that fits, so
        // a narrow window (or a big ⌘+ zoom) drops the date, then the tab
        // labels, then the wordmark. A row that didn't fit used to push the
        // whole window's content wider than the window, cut off on both sides.
        ViewThatFits(in: .horizontal) {
            headerRow(brand: true, labels: true, date: true)
            headerRow(brand: true, labels: true, date: false)
            headerRow(brand: true, labels: false, date: false)
            headerRow(brand: false, labels: false, date: false)
        }
        // No system traffic lights anymore (borderless window) and the
        // custom close button is the first item in the row, so the header
        // just needs a small leading gutter that clears the rounded corner.
        .padding(.leading, 16)
        .padding(.trailing, 18)
        // Borderless window has no title bar / drag strip to clear — just a
        // small top gutter so the row sits comfortably at the very top.
        .padding(.top, 12)
        .padding(.bottom, 12)
        // This header strip IS the title bar: dragging its empty areas moves
        // the window. (The window is no longer movable-by-background, so the
        // split divider resizes instead of moving the window.) Buttons sit on
        // top and keep their clicks.
        .background(WindowDragArea())
    }

    private func headerRow(brand: Bool, labels: Bool, date: Bool) -> some View {
        HStack(alignment: .center, spacing: 16) {
            // DORIS wordmark — single line, with `.fixedSize` so SwiftUI
            // doesn't squeeze it letter-by-letter into a vertical column
            // when the toolbar fills up. The decorative "cyber helper /
            // 赛博助手" subtitle that used to live here was removed —
            // it duplicates the dock-bar app name and was the main
            // source of visual noise when the row got crowded.
            if brand {
                Text("DORIS")
                    .font(.system(size: 16, weight: .heavy, design: .rounded))
                    .kerning(2)
                    .foregroundStyle(
                        LinearGradient(
                            colors: [CyberPalette.neonPink, CyberPalette.neonCyan],
                            startPoint: .leading, endPoint: .trailing
                        )
                    )
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }

            HStack(spacing: 6) {
                // Today is the landing tab — first slot so it reads
                // as the primary surface. `sparkles` matches the
                // iOS empty-state icon and stays out of the way of
                // the theme toggle's sun/moon glyphs (which sit on
                // the trailing edge of the same strip).
                tabButton(.today, label: L("Today", "今日"), system: "sparkles", showsLabel: labels)
                tabButton(.notes, label: L("To-dos", "待办"), system: "checklist", showsLabel: labels)
                tabButton(.projects, label: L("Projects", "项目"), system: "square.stack.3d.up.fill", showsLabel: labels)
                tabButton(.events, label: L("Events", "事件"), system: "tray.fill", showsLabel: labels)
                tabButton(.tokens, label: L("Stats", "统计"), system: "chart.bar.fill", showsLabel: labels)
            }

            Spacer()

            // Right cluster: date stamp + actions. Putting the date
            // here (rather than between tabs and the spacer) groups
            // "info + actions" as one trailing unit and gives the
            // tab buttons room to breathe — at higher zoom levels
            // the previous middle-positioned date squeezed the tabs
            // hard enough that their labels collapsed vertically.
            // Abbreviated weekday ("Sat, May 16") keeps the stamp
            // narrow without losing day-of-week info.
            HStack(spacing: 10) {
                if date {
                    Text(Date().formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(.primary.opacity(0.6))
                        .lineLimit(1)
                        .fixedSize()
                }
                SyncNowToolbarButton(showsTime: false)
                ThemeToggleButton()

                // Settings used to be reachable only from the menu-bar
                // avatar's menu and the desktop pet — nothing in the window
                // you actually work in. Same circular chip as the theme
                // toggle beside it.
                Button {
                    SettingsWindowController.shared.show()
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary.opacity(0.75))
                        .padding(6)
                        .background(Circle().fill(.primary.opacity(0.06)))
                        .overlay(Circle().stroke(CyberPalette.neonCyan.opacity(0.30), lineWidth: 0.6))
                }
                .buttonStyle(.plain)
                .help(L("Settings", "设置"))

                // Custom window close button — top-RIGHT. The borderless
                // window has no system traffic lights. A plain transparent
                // xmark in `.primary` so it follows the light/dark theme with
                // no jarring colored chip.
                Button {
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary.opacity(0.55))
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L("Close window", "关闭窗口"))
            }
        }
    }

    /// Capsule-style tab button. Selected = cyan-accented, unselected =
    /// dim primary. Same vocabulary as the dropdown panel's tab row so
    /// the two surfaces feel like one product.
    /// `showsLabel: false` is the narrow-window form: icon only, the name
    /// in the tooltip.
    private func tabButton(_ value: Tab, label: String, system: String, showsLabel: Bool = true) -> some View {
        let isSelected = tab == value
        return Button {
            tab = value
            // Leave any open note editor so the tab actually switches (the
            // editor is shown whenever editingNote is set, regardless of tab).
            editingNote = nil
        } label: {
            HStack(spacing: 6) {
                Image(systemName: system)
                    .font(.system(size: 11, weight: .semibold))
                if showsLabel {
                    Text(label)
                        .font(.system(size: 12, weight: isSelected ? .semibold : .regular, design: .rounded))
                        .kerning(0.4)
                        // Without these, SwiftUI compresses the label
                        // when the row gets crowded and the text breaks
                        // into one-character-per-line vertical stacks
                        // ("今日" → 今 / 日, "TODO" → T / O / D / O).
                        // `fixedSize` reserves the natural width; the
                        // surrounding Spacer absorbs any leftover slack.
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .foregroundStyle(
                isSelected
                    ? AnyShapeStyle(Color.primary)
                    : AnyShapeStyle(Color.primary.opacity(0.55))
            )
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                Capsule()
                    .fill(isSelected ? CyberPalette.neonCyan.opacity(0.14) : Color.clear)
            )
            .overlay(
                Capsule()
                    .stroke(isSelected ? CyberPalette.neonCyan.opacity(0.45) : Color.clear, lineWidth: 0.6)
            )
            // Force the whole padded capsule to be hit-testable. Without
            // this, the unselected tab's `Color.clear` background means
            // SwiftUI only counts clicks that land on the text/icon
            // glyphs themselves — users had to aim precisely at the
            // letters and felt the tab "didn't respond" most of the time.
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(label)
    }
}

// MARK: - Events

private struct MainEventsList: View {
    @ObservedObject private var lang = LanguageSettings.shared
    @Environment(\.modelContext) private var ctx

    /// Fetch only today's active messages on appear. Past-day archives
    /// are loaded lazily via `DayCollapsibleEventList`'s per-day
    /// disclosure groups. Was previously a full-history @Query which
    /// materialised every message on every body re-evaluation —
    /// noticeable lag once the Mac side accumulated more than a few
    /// hundred CLI notifications.
    @Query private var todayMessages: [Message]

    init() {
        let startOfToday = Calendar.current.startOfDay(for: Date())
        let activeRaw = MessageState.active.rawValue
        _todayMessages = Query(
            filter: #Predicate<Message> { msg in
                msg.receivedAt >= startOfToday && msg.stateRaw == activeRaw
            },
            sort: [SortDescriptor(\Message.receivedAt, order: .reverse)]
        )
    }

    var body: some View {
        ScrollView {
            if todayMessages.isEmpty && !hasAnyMessage {
                emptyState
                    .padding(.top, 80)
            } else {
                VStack(spacing: 14) {
                    GuideHint(topic: .events) { SettingsWindowController.shared.show(section: .integrations) }
                    DayCollapsibleEventList(today: todayMessages) { m in
                        EventRow(message: m)
                    }
                }
                .padding(20)
            }
        }
    }

    private var hasAnyMessage: Bool {
        var desc = FetchDescriptor<Message>()
        desc.fetchLimit = 1
        let count = (try? ctx.fetchCount(desc)) ?? 0
        return count > 0
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: "bell.slash")
                .font(.system(size: 36))
                .foregroundStyle(.primary.opacity(0.4))
            Text(L("No events yet", "暂无事件"))
                .font(.headline)
                .foregroundStyle(.primary.opacity(0.7))
            Text(L("Notifications from Claude Code, Codex, the CLI and your other devices show up here.",
                   "Claude Code、Codex、命令行和其他设备发来的通知都会出现在这里。"))
                .font(.caption)
                .foregroundStyle(.primary.opacity(0.5))
                .multilineTextAlignment(.center)
            HStack(spacing: 14) {
                Button(L("Connect Claude Code / Codex", "一键接入 Claude Code / Codex")) {
                    SettingsWindowController.shared.show(section: .integrations)
                }
                .buttonStyle(.borderedProminent)
                .tint(CyberPalette.neonCyan.opacity(0.85))
                .controlSize(.small)
                GuideLink(topic: .events)
            }
            .padding(.top, 10)
        }
    }
}

private struct EventRow: View {
    let message: Message

    var body: some View {
        let levelTint = EventLevelStyle.color(for: message.level)
        CyberCard {
            HStack(alignment: .top, spacing: 12) {
                // Severity stripe — full for critical/reminder, dimmed
                // for info via the shared `intensity(for:)` helper so
                // info events stay quietly in the background.
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(levelTint)
                    .frame(width: 3)
                    .opacity(EventLevelStyle.intensity(for: message.level))

                Image(systemName: message.iconName ?? message.source.sfSymbol)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(levelTint.opacity(EventLevelStyle.intensity(for: message.level)))
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(message.title)
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                        if message.level != .info {
                            levelBadge(for: message.level, tint: levelTint)
                        }
                    }
                    if let body = message.bodyMarkdown, !body.isEmpty {
                        Text(body)
                            .font(.subheadline)
                            .foregroundStyle(.primary.opacity(0.7))
                            .lineLimit(3)
                    }
                    HStack(spacing: 6) {
                        Text(message.source.displayName)
                            .font(.caption2)
                            .foregroundStyle(.primary.opacity(0.55))
                        Text("·")
                            .foregroundStyle(.primary.opacity(0.4))
                        // Absolute timestamp; see EventsRowView for
                        // rationale.
                        Text(message.receivedAt,
                             format: .dateTime.month(.twoDigits).day(.twoDigits)
                                              .hour(.twoDigits(amPM: .omitted))
                                              .minute(.twoDigits))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.primary.opacity(0.45))
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(14)
        }
    }

    @ViewBuilder
    private func levelBadge(for level: EventLevel, tint: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: level.sfSymbol)
                .font(.system(size: 9, weight: .semibold))
            Text(level.displayName.uppercased())
                .font(.system(size: 9, weight: .heavy, design: .rounded))
                .kerning(0.5)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .background(Capsule().fill(tint.opacity(0.15)))
        .overlay(Capsule().stroke(tint.opacity(0.45), lineWidth: 0.5))
    }
}

// MARK: - Notes

private struct MainNotesList: View {
    @ObservedObject private var lang = LanguageSettings.shared
    @Environment(\.modelContext) private var ctx
    @Query(sort: [SortDescriptor(\Note.updatedAt, order: .reverse)])
    private var notes: [Note]

    @Binding var editing: Note?
    /// Plain @State (not @FocusState): the TODO rows are AppKit title
    /// fields that drive first-responder themselves. A @FocusState set
    /// with no matching `.focused()` modifier reverts to nil, so the
    /// newly-created row never received the caret.
    @State private var focusedNoteID: UUID?
    /// A note we just created (Enter on a row, or the add button) that we
    /// want to focus *once it actually appears* in `sortedNotes`. The
    /// SwiftData @Query refresh is async, so assigning `focusedNoteID`
    /// straight after insert races the new row's first render and the
    /// focus is silently dropped — we apply it from `.onChange` instead.
    @State private var pendingFocusNoteID: UUID?
    /// Debounce guard: tracks when the last note was created so rapid
    /// successive calls to addNoteAfter (e.g. Enter keypress leaking into
    /// the newly-focused row) are ignored within a 300ms window.
    @State private var lastNoteAddedAt: Date = .distantPast
    @State private var filter: TodoFilter = .active
    @State private var confirmingEmptyTrash = false
    /// Folded sections of the Active list (置顶 / 长期 / 日常). Same key as
    /// the notch popup's list, so folding one folds both.
    @AppStorage("doris.todo.collapsedGroups") private var collapsedRaw = ""

    // MARK: Two columns
    //
    // A wide window shows the list and the selected note side by side
    // (like Evernote); a narrow one — the notch popup, a small window —
    // keeps the one-column list, where opening a note replaces it. The
    // button in the filter bar turns two columns off for a wide window too.

    /// Wide enough for two columns.
    @State private var roomy = false
    /// The user's choice; only matters when there's room.
    @AppStorage("doris.todo.twoColumns") private var twoColumnsOn = true
    /// Showing two columns.
    private var wide: Bool { roomy && twoColumnsOn }
    private static let twoColumnWidth: CGFloat = 860
    /// The note in the right column.
    @State private var selectedID: UUID?
    /// The user closed the right column's note (Back / Delete): show the
    /// empty state rather than falling back to another note.
    @State private var cleared = false
    /// Reopened in the right column next time.
    @AppStorage("doris.todo.lastOpened") private var lastOpenedID: String = ""
    /// The left column's width, dragged at the divider.
    @AppStorage("doris.todo.listWidth") private var listWidth: Double = 330
    @State private var listDragStart: Double?
    /// The right-hand panel of project to-dos that have no date yet.
    @State private var backlogOpen = false

    /// Three-partition filter: trash > archived > active. Each row sits
    /// in exactly one. Sort key flips by view: trash by deletedAt,
    /// archived by archivedAt, active by section/done/order (see
    /// `TodoListLayout.sorted`).
    private var sortedNotes: [Note] {
        let filtered = notes.filter { n in
            switch filter {
            case .trash:    return n.isTrashed
            case .archived: return !n.isTrashed && n.archived
            // Habits and undated project to-dos live in their project.
            case .active:   return !n.isTrashed && !n.archived && n.isListedAsTask
            }
        }
        switch filter {
        case .trash:
            return filtered.sorted { ($0.deletedAt ?? .distantPast) > ($1.deletedAt ?? .distantPast) }
        case .archived:
            return filtered.sorted { ($0.archivedAt ?? .distantPast) > ($1.archivedAt ?? .distantPast) }
        case .active:
            return TodoListLayout.sorted(filtered)
        }
    }

    /// The Active list's sections. Archived and Trash stay one flat list.
    private var sections: [TodoSection] {
        filter == .active ? TodoListLayout.sections(of: sortedNotes) : []
    }
    private var collapsed: Set<TodoGroup> { TodoGroup.decodeSet(collapsedRaw) }
    private func setCollapsed(_ group: TodoGroup, _ folded: Bool) {
        var set = collapsed
        if folded { set.insert(group) } else { set.remove(group) }
        collapsedRaw = TodoGroup.encodeSet(set)
    }

    /// The rows on screen, top to bottom — what ↑/↓ and backspace-merge
    /// walk, so they never land in a folded section.
    private var visibleNotes: [Note] {
        filter == .active
            ? TodoListLayout.visibleRows(sections, collapsed: collapsed)
            : sortedNotes
    }

    /// Reorder: place `draggedID` right before `targetID`, in the target's
    /// section. Only the Active list is manually ordered — Archived and
    /// Trash sort by date, so a drop there never moved anything.
    private func moveDraggedBefore(_ targetID: UUID, dragged draggedID: UUID) {
        guard filter == .active else { return }
        var all = sortedNotes
        guard let target = all.first(where: { $0.id == targetID }) else { return }
        // Dragged in from the project panel: an undated project to-do
        // takes the date of the row it lands on (today if that has none)
        // and joins the list.
        if !all.contains(where: { $0.id == draggedID }),
           let incoming = notes.first(where: { $0.id == draggedID }),
           incoming.project != nil, !incoming.isHabit, incoming.dueDate == nil {
            incoming.dueDate = target.dueDate ?? QuickDate.today
            incoming.touch()
            all.append(incoming)
            all = TodoListLayout.sorted(all)
        }
        guard let dragged = all.first(where: { $0.id == draggedID }),
              TodoListLayout.move(dragged, before: target, in: all) else { return }
        dragged.updatedAt = Date()
        try? ctx.save()
    }

    /// Drop on a section header: the task joins that section, first in it.
    private func moveDragged(_ draggedID: UUID, toTopOf group: TodoGroup) {
        let all = sortedNotes
        guard let dragged = all.first(where: { $0.id == draggedID }),
              TodoListLayout.move(dragged, toTopOf: group, in: all) else { return }
        dragged.updatedAt = Date()
        setCollapsed(group, false)
        try? ctx.save()
    }

    private var doneActiveCount: Int {
        notes.filter { !$0.isTrashed && !$0.archived && $0.done && $0.isListedAsTask }.count
    }
    private var trashCount: Int {
        notes.filter { $0.isTrashed }.count
    }

    var body: some View {
        Group {
            if filter == .archived {
                // The archive has its own search, filters and read-only
                // pages, so it takes the whole width.
                VStack(spacing: 10) {
                    filterBar
                    ArchivePane()
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
            } else if wide {
                twoColumns
            } else if let editing {
                InlineNoteEditor(note: editing) {
                    self.editing = nil
                }
            } else if backlogOpen && filter == .active {
                ProjectBacklogPanel { backlogOpen = false }
            } else {
                listBody
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width >= Self.twoColumnWidth } action: { isRoomy in
            roomy = isRoomy
            // A note open full-width moves into the right column.
            if wide, let open = editing { select(open); editing = nil }
        }
        .onChange(of: twoColumnsOn) {
            if wide, let open = editing { select(open); editing = nil }
        }
        // Opened from elsewhere (focus ring, a banner): into the right
        // column when there is one.
        .onChange(of: editing) { _, open in
            if open != nil {
                backlogOpen = false
                if filter == .archived { filter = .active }
            }
            if wide, let open { select(open); editing = nil }
        }
        // Clicking a row (which puts the caret in its title) shows it on the
        // right, the way a click selects a note in a notes app.
        .onChange(of: focusedNoteID) { _, id in
            if wide, let id, let n = notes.first(where: { $0.id == id }) { select(n) }
        }
    }

    private func select(_ note: Note) {
        selectedID = note.id
        cleared = false
        lastOpenedID = note.id.uuidString
    }

    /// The right column's note: the one picked, else the last one opened,
    /// else the top of the list.
    private var rightNote: Note? {
        if cleared { return nil }
        if let selectedID, let n = notes.first(where: { $0.id == selectedID }), !n.isTrashed { return n }
        if let last = UUID(uuidString: lastOpenedID),
           let n = notes.first(where: { $0.id == last }), !n.isTrashed { return n }
        return visibleNotes.first
    }

    /// Plain SwiftUI columns, not `HSplitView`: an AppKit split view under
    /// the zoom's scale effect is drawn in one place and clicked in another
    /// (the right column couldn't be edited), and its nested hosting views
    /// could loop on layout until AppKit killed the app.
    private var twoColumns: some View {
        let open = rightNote
        return HStack(spacing: 0) {
            listBody
                .frame(width: min(max(listWidth, 260), 480))
            columnDivider
            Group {
                if backlogOpen && filter == .active {
                    ProjectBacklogPanel { backlogOpen = false }
                } else if let open {
                    InlineNoteEditor(note: open) {
                        cleared = true
                        selectedID = nil
                    }
                    // A fresh editor per note — no state carried across.
                    .id(open.id)
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "square.and.pencil")
                            .font(.system(size: 26, weight: .light))
                            .foregroundStyle(.secondary)
                        Text(L("Pick a task on the left", "在左侧选择一个任务"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // The divider moves as it's dragged; measure in the columns' space.
        .coordinateSpace(name: "todoColumns")
    }

    /// A hairline with a wider grab area; drag it to resize the list.
    private var columnDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.08))
            .frame(width: 1)
            .frame(maxHeight: .infinity)
            .padding(.horizontal, 3)
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named("todoColumns"))
                    .onChanged { g in
                        let start = listDragStart ?? min(max(listWidth, 260), 480)
                        listDragStart = start
                        listWidth = min(max(start + g.translation.width, 260), 480)
                    }
                    .onEnded { _ in listDragStart = nil }
            )
    }

    private var listBody: some View {
        VStack(spacing: 0) {
            filterBar
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 4)
            ScrollView {
                // spacing: 0 — adjacent rows touch, no dead non-clickable
                // strip between them. The row's own internal vertical
                // padding (bumped slightly) gives a comfortable click
                // target while keeping the list visually dense.
                VStack(spacing: 0) {
                    if filter == .active {
                        ProjectsStrip(backlogOpen: $backlogOpen)
                            .padding(.bottom, 8)
                    }
                    if sortedNotes.isEmpty {
                        emptyState.padding(.top, 60)
                    } else if TodoListLayout.showsHeaders(sections) {
                        let folded = collapsed
                        ForEach(Array(sections.enumerated()), id: \.element.id) { i, section in
                            TodoSectionHeader(
                                group: section.group,
                                openCount: section.openCount,
                                collapsed: folded.contains(section.group),
                                onToggle: {
                                    setCollapsed(section.group, !folded.contains(section.group))
                                },
                                onDropNote: { moveDragged($0, toTopOf: section.group) }
                            )
                            .padding(.top, i == 0 ? 0 : 10)
                            .padding(.bottom, 2)
                            if !folded.contains(section.group) {
                                ForEach(section.notes) { n in row(n) }
                            }
                        }
                    } else {
                        ForEach(sortedNotes) { n in row(n) }
                    }
                    if filter == .active {
                        addQuickButton.padding(.top, 12)
                        GuideHint(topic: .todos) { SettingsWindowController.shared.show(section: .agents) }
                            .padding(.top, 28)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
        }
        // Apply deferred focus once the freshly-created note shows up in
        // the list. Fires only on structural changes (insert/remove/
        // reorder) — editing a title leaves identity + order unchanged, so
        // this stays quiet during typing.
        .onChange(of: sortedNotes) { _, newValue in
            guard let target = pendingFocusNoteID,
                  newValue.contains(where: { $0.id == target }) else { return }
            pendingFocusNoteID = nil
            focusedNoteID = target
        }
    }

    private func row(_ n: Note) -> some View {
        TodoRow(
            note: n,
            focused: $focusedNoteID,
            onSubmit: { addNoteAfter(n) },
            onExpand: {
                backlogOpen = false
                if wide { select(n) } else { editing = n; lastOpenedID = n.id.uuidString }
            },
            onDeleteEmpty: { deleteEmptyAndFocusPrev(n) },
            onDropBefore: { dragged in
                moveDraggedBefore(n.id, dragged: dragged)
            },
            onMoveUp: { focusAdjacentNote(of: n, direction: -1) },
            onMoveDown: { focusAdjacentNote(of: n, direction: +1) }
        )
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(wide && rightNote?.id == n.id
                      ? CyberPalette.neonCyan.opacity(0.10) : Color.clear)
                .padding(.horizontal, -6)
        )
    }

    private var filterBar: some View {
        HStack(spacing: 6) {
            filterChip(.active,   label: L("Active",   "未归档"), icon: "checklist")
            filterChip(.archived, label: L("Archived", "已归档"), icon: "archivebox")
            filterChip(.trash,    label: L("Trash",    "回收站"), icon: "trash")
            Spacer(minLength: 4)
            // The left column can be narrow: the bulk button drops its text.
            ViewThatFits(in: .horizontal) {
                bulkAction(compact: false)
                bulkAction(compact: true)
            }
            if roomy { columnsToggle }
        }
        .alert(L("Empty trash?", "清空回收站？"),
               isPresented: $confirmingEmptyTrash) {
            Button(L("Empty (\(trashCount))", "清空 (\(trashCount))"), role: .destructive) {
                emptyTrash()
            }
            Button(L("Cancel", "取消"), role: .cancel) {}
        } message: {
            Text(L("Items in the trash will be permanently deleted and can't be recovered.",
                   "回收站中的任务将被彻底删除，无法恢复。"))
        }
    }

    @ViewBuilder
    private func bulkAction(compact: Bool) -> some View {
        if filter == .active && doneActiveCount > 0 {
            bulkButton(
                icon: "tray.full",
                label: L("Archive done (\(doneActiveCount))",
                         "归档已完成 (\(doneActiveCount))"),
                tint: CyberPalette.neonCyan,
                compact: compact,
                help: L("Move all completed tasks to archive",
                        "把所有已完成任务移到归档")
            ) { archiveAllDone() }
        } else if filter == .trash && trashCount > 0 {
            bulkButton(
                icon: "trash.slash",
                label: L("Empty (\(trashCount))", "清空 (\(trashCount))"),
                tint: CyberPalette.neonPink,
                compact: compact,
                help: L("Permanently delete every item in trash",
                        "彻底删除回收站中所有任务")
            ) { confirmingEmptyTrash = true }
        }
    }

    private func bulkButton(icon: String, label: String, tint: Color, compact: Bool = false,
                            help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                if !compact {
                    Text(label)
                        .font(.caption.weight(.medium))
                        .fixedSize()
                }
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Capsule().fill(tint.opacity(0.10)))
            .overlay(Capsule().stroke(tint.opacity(0.4), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .help(compact ? "\(label) — \(help)" : help)
    }

    /// Two columns on or off (shown only when the window has room).
    private var columnsToggle: some View {
        Button { twoColumnsOn.toggle() } label: {
            Image(systemName: twoColumnsOn ? "rectangle.split.2x1.fill" : "rectangle.split.2x1")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.primary.opacity(twoColumnsOn ? 0.75 : 0.45))
                .frame(width: 26, height: 22)
                .background(Capsule().fill(Color.primary.opacity(twoColumnsOn ? 0.10 : 0)))
                .overlay(Capsule().stroke(Color.primary.opacity(0.12), lineWidth: 0.5))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(twoColumnsOn ? L("Show one column", "改为单列显示")
                           : L("Show the list and the task side by side", "列表和任务左右两列显示"))
    }

    private func filterChip(_ value: TodoFilter, label: String, icon: String) -> some View {
        let selected = (filter == value)
        return Button { filter = value } label: {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                Text(label)
                    .font(.caption.weight(selected ? .semibold : .regular))
            }
            .foregroundStyle(selected
                             ? Color.primary
                             : Color.primary.opacity(0.55))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(
                Capsule().fill(selected
                               ? Color.primary.opacity(0.10)
                               : Color.clear)
            )
            .overlay(
                Capsule().stroke(selected
                                 ? Color.primary.opacity(0.20)
                                 : Color.primary.opacity(0.10),
                                 lineWidth: 0.5)
            )
        }
        .buttonStyle(.plain)
    }

    /// Bulk archive: stamps every active+done note as archived in one
    /// pass. Morning routine: yesterday's done items disappear with one
    /// click; undone ones stay rolled over to today.
    private func archiveAllDone() {
        let now = Date()
        for n in notes where !n.isTrashed && !n.archived && n.done && n.isListedAsTask {
            n.archived = true
            n.archivedAt = now
            n.updatedAt = now
        }
        try? ctx.save()
    }

    private func emptyTrash() {
        // `n.deleted` is already the soft-delete flag — by the time a
        // note is in Trash it's already deleted=true. To "empty" the
        // trash we want a hard delete via CloudKit, but `ctx.delete`
        // races against other devices' mirror (same root cause as the
        // Settings Recently Deleted bug: notes resurrect when iOS
        // still has them in its local store and uploads its copy
        // before our tombstone propagates).
        //
        // Workaround: bump deletedAt to 31 days ago so `purgeTombstones`
        // picks them up on the next 60-second poke. By then all
        // devices have surely seen the deleted=true flag, so the hard
        // delete is safe. User loses "instant emptiness" but gains
        // "actually deleted, doesn't come back".
        // Past the retention window, so the next purge takes them.
        let purgeMarker = Date().addingTimeInterval(-(SyncTimer.trashRetention + 24 * 60 * 60))
        for n in notes where n.isTrashed {
            n.deletedAt = purgeMarker
            n.updatedAt = purgeMarker
        }
        try? ctx.save()
    }

    private var addQuickButton: some View {
        HStack {
            Button {
                addNoteAfter(nil)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .bold))
                    Text(L("Add task", "添加任务"))
                        .font(.caption2.weight(.medium))
                }
                .foregroundStyle(CyberPalette.neonCyan)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    Capsule().fill(CyberPalette.neonCyan.opacity(0.10))
                )
                .overlay(
                    Capsule().stroke(CyberPalette.neonCyan.opacity(0.35), lineWidth: 0.6)
                )
            }
            .buttonStyle(.plain)
            Spacer()
        }
    }

    /// Insert an empty TODO at the right position:
    ///   - `previous` non-nil → right AFTER `previous` (Enter on a row),
    ///     in the same section (置顶 / 长期 / 日常).
    ///   - `previous` nil → at the very BOTTOM of the list (button click),
    ///     as a 日常 task.
    private func addNoteAfter(_ previous: Note?) {
        // Debounce: ignore rapid successive calls within 300ms. The AppKit
        // field editor can fire insertNewline AND then the newly-focused row
        // may receive a stale Return event from the event queue — without
        // this guard that creates two rows in quick succession.
        let now = Date()
        guard now.timeIntervalSince(lastNoteAddedAt) > 0.3 else { return }
        lastNoteAddedAt = now

        let n = Note(title: "")
        // Position the new row by `order` so it lands directly BELOW
        // `previous` (or at the end when added from the + button). Once
        // any row has a non-zero `order` (after a drag) a fresh note left
        // at order 0 would jump to the top of its section, so the visible
        // sequence is renumbered — same approach as drag-reorder. Pinned
        // rows keep their relative order, so the Today pinned grid isn't
        // disturbed.
        TodoListLayout.insert(n, after: previous, in: sortedNotes)
        ctx.insert(n)
        // A folded section would hide the new row, and it couldn't take
        // the caret.
        setCollapsed(n.todoGroup, false)
        try? ctx.save()
        // Don't focus here — the row isn't in `sortedNotes` yet (async
        // @Query refresh). `.onChange(of: sortedNotes)` lands the cursor
        // in the new row the moment it renders, at the start of its
        // (empty) title field.
        pendingFocusNoteID = n.id
    }

    /// Backspace on an empty task row → delete it and land the caret at
    /// the END of the previous row. No-op on the first row (nothing to
    /// merge into). Mirrors the checklist editor's backspace-merge.
    private func focusAdjacentNote(of n: Note, direction: Int) {
        let rows = visibleNotes
        guard let idx = rows.firstIndex(where: { $0.id == n.id }) else { return }
        let next = idx + direction
        guard rows.indices.contains(next) else { return }
        let targetID = rows[next].id
        // Defer to the next runloop — setting focus synchronously while we're
        // still inside the field editor's key-event handling doesn't reliably
        // move the first responder (same reason deleteEmptyAndFocusPrev defers).
        DispatchQueue.main.async { focusedNoteID = targetID }
    }

    private func deleteEmptyAndFocusPrev(_ n: Note) {
        let rows = visibleNotes
        guard let idx = rows.firstIndex(where: { $0.id == n.id }), idx > 0 else { return }
        let prev = rows[idx - 1]
        ctx.delete(n)
        try? ctx.save()
        // AppKit title field self-focuses + drops the caret at the end
        // when focusedNoteID matches; pendingFocus applies it once the
        // list settles after the delete.
        pendingFocusNoteID = prev.id
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: emptyIcon)
                .font(.system(size: 36))
                .foregroundStyle(.primary.opacity(0.4))
            Text(emptyTitle)
                .font(.headline)
                .foregroundStyle(.primary.opacity(0.7))
            Text(emptyHint)
                .font(.caption)
                .foregroundStyle(.primary.opacity(0.5))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
        }
    }

    private var emptyIcon: String {
        switch filter {
        case .active:   return "checklist"
        case .archived: return "archivebox"
        case .trash:    return "trash"
        }
    }
    private var emptyTitle: String {
        switch filter {
        case .active:   return L("No tasks yet",       "暂无任务")
        case .archived: return L("No archived tasks",  "暂无归档任务")
        case .trash:    return L("Trash is empty",     "回收站为空")
        }
    }
    private var emptyHint: String {
        switch filter {
        case .active:
            return L("Click \"+ Add task\" below to start.",
                     "点击下方「+ 添加任务」开始。")
        case .archived:
            return L("Tasks you archive show up here. Use the box icon on a row, or the bulk button on the Active list.",
                     "归档的任务会出现在这里。点行尾的箱子图标，或在「未归档」列表里用批量按钮。")
        case .trash:
            return L("Deleted tasks stay here for 30 days — restore them before then.",
                     "删除的任务会在这里保留 30 天，期间随时可以恢复。")
        }
    }
}
