import SwiftUI
import SwiftData
import DorisCore
import DorisUI

/// iOS Today tab — three blocks:
///   1. Weather card — full-width ambient weather panel, then (when a Mac
///      has recorded any) today's tokens / meeting time / typing
///   2. Pinned tasks — 2-column grid of compact cards
///   3. Calendar — upcoming / overdue notes sorted by dueDate
///
/// The three card types (`TodayWeatherCard`, `TodayPinnedCard`,
/// `TodayCalendarRow`) live in `DorisUI/Today/TodayComponents.swift`
/// and are shared with the macOS `MainTodayView` so visual tweaks land
/// on both platforms from one file.
struct TodayScreen: View {
    @ObservedObject private var lang = LanguageSettings.shared
    @ObservedObject private var weather = WeatherViewModel.shared
    @Environment(\.modelContext) private var ctx

    @Query(
        // `!deleted` matters as much as `!archived`: a trashed note is only
        // soft-deleted, so without it a pinned note sitting in the Trash keeps
        // showing up here — looking exactly like a sync bug against macOS,
        // which has always filtered both.
        filter: #Predicate<Note> { note in !note.archived && note.deletedAt == nil },
        sort: [SortDescriptor(\Note.updatedAt, order: .reverse)]
    )
    private var allNotes: [Note]

    /// The to-dos Today lists: no habits, no unscheduled project to-dos.
    private var tasks: [Note] { allNotes.listedAsTasks() }

    // Only `isProject` in the predicate (a longer one overwhelms the type
    // checker); live ones picked in memory.
    @Query(filter: #Predicate<Folder> { $0.isProject }, sort: [SortDescriptor(\Folder.position)])
    private var allProjects: [Folder]
    private var projects: [Folder] { allProjects.filter(\.isLiveProject) }

    @Query(filter: #Predicate<HabitCheck> { $0.voidedAt == nil })
    private var habitChecks: [HabitCheck]

    @Query(filter: #Predicate<ReviewEntry> { $0.deletedAt == nil })
    private var reviews: [ReviewEntry]

    @State private var reviewing: Folder?

    /// Projects showing a principle on 今日.
    private var principleProjects: [Folder] {
        projects.filter { $0.principlesEnabled && $0.principlesOnToday && !$0.principles.isEmpty }
    }

    /// Habits of live projects with habits on, project order then manual.
    private var todayHabits: [Note] {
        let rank = Dictionary(projects.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        return allNotes
            .filter { n in
                guard n.isHabit, let p = n.project, p.isLiveProject, p.habitsEnabled else { return false }
                return true
            }
            .sorted { a, b in
                let ra = rank[a.folder?.id ?? UUID()] ?? 0, rb = rank[b.folder?.id ?? UUID()] ?? 0
                if ra != rb { return ra < rb }
                return ProjectDetailScreen.manual(a, b)
            }
    }

    /// What the Macs recorded (the iPhone records nothing). Small: one row
    /// per Mac launch per day.
    @Query private var activityRows: [ActivityDay]

    @State private var path = NavigationPath()
    /// Regular (iPad): more cards per row and a capped column, instead of
    /// two phone-width cards stretched across the whole landscape screen.
    @Environment(\.horizontalSizeClass) private var hSize

    /// Pinned notes sorted by urgency:
    ///   1. Notes with a `dueDate` come first, sorted ascending (most
    ///      overdue → today → soonest future).
    ///   2. Notes without a `dueDate` come after, sorted by `updatedAt`
    ///      descending (most recently touched first).
    /// Regular "置顶" pins (pinned, not long-term).
    private var regularPinnedNotes: [Note] {
        pinnedSorted(tasks.filter { $0.pinned && !$0.longTerm })
    }

    /// "长期" / long-term pins — own bucket below the regular pins.
    private var longTermNotes: [Note] {
        pinnedSorted(tasks.filter { $0.pinned && $0.longTerm })
    }

    /// Manual drag-order wins first (0 until reordered → falls through
    /// to due-date / recency).
    private func pinnedSorted(_ notes: [Note]) -> [Note] {
        notes.sorted { a, b in
            if a.order != b.order { return a.order < b.order }
            switch (a.dueDate, b.dueDate) {
            case let (l?, r?): return l < r
            case (_?, nil):    return true
            case (nil, _?):    return false
            case (nil, nil):   return a.updatedAt > b.updatedAt
            }
        }
    }

    /// Same filter as the macOS Today view — past + completed rows are
    /// hidden by default; overdue (past + not done) stays visible. The
    /// `isPastAndCompleted` helper lives on Note so the rule is shared.
    private var calendarNotes: [Note] {
        tasks
            .filter { $0.dueDate != nil && !$0.isPastAndCompleted() }
            .sorted { ($0.dueDate ?? .distantFuture) < ($1.dueDate ?? .distantFuture) }
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {

                    // ── Block 0: a principle from each project ──────────
                    TodayPrinciplesCard(projects: principleProjects)

                    // ── Block 1: Weather ─────────────────────────────────
                    TodayWeatherCard(vm: weather)

                    // ── Block 1b: Stats from the Macs ─────────────────────
                    if !activityRows.isEmpty {
                        sectionHeader(
                            icon: "chart.bar.fill",
                            title: L("Stats", "统计"),
                            tint: ActivityMetric.tokens.color
                        )
                        NavigationLink {
                            StatsScreen()
                        } label: {
                            ActivityTodayCard(totals: ActivityTotals.byDay(activityRows.map(ActivityRecord.init)))
                        }
                        .buttonStyle(.plain)
                    }

                    // ── Block 1c: 今日习惯 + 今晚复盘 ──────────────────────
                    if !todayHabits.isEmpty {
                        TodayHabitsSection(
                            habits: todayHabits,
                            checks: habitChecks,
                            columns: hSize == .regular
                                ? [GridItem(.adaptive(minimum: 220, maximum: 320), spacing: 8)]
                                : [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
                            onOpen: { path.append(ProjectRoute.habit($0.id)) }
                        )
                    }
                    TodayReviewCards(projects: projects, reviews: reviews) { reviewing = $0 }

                    // ── Block 2: Pinned tasks ─────────────────────────────
                    // Pink = 置顶 (attention / user-flagged), violet =
                    // 长期 (long-term), cyan = upcoming schedule.
                    if !regularPinnedNotes.isEmpty {
                        sectionHeader(
                            icon: "pin.fill",
                            title: L("Pinned", "置顶"),
                            tint: CyberPalette.neonPink
                        )
                        pinnedGrid(regularPinnedNotes)
                    }

                    // ── Block 2b: Long-term ───────────────────────────────
                    if !longTermNotes.isEmpty {
                        sectionHeader(
                            icon: "infinity",
                            title: L("Long-term", "长期"),
                            tint: Color(red: 0.62, green: 0.51, blue: 1.0)
                        )
                        pinnedGrid(longTermNotes)
                    }

                    // ── Block 3: Calendar ─────────────────────────────────
                    if !calendarNotes.isEmpty {
                        sectionHeader(
                            icon: "calendar",
                            title: L("Upcoming", "日程"),
                            tint: CyberPalette.neonCyan
                        )
                        VStack(spacing: 8) {
                            ForEach(calendarNotes) { n in
                                NavigationLink(value: n.id) {
                                    TodayCalendarRow(note: n)
                                }
                                .buttonStyle(.plain)
                                // A project's to-do: its project tag.
                                .overlay(alignment: .bottomTrailing) {
                                    if let p = n.project {
                                        ProjectTag(project: p, compact: true)
                                            .padding(.trailing, 28)
                                            .padding(.bottom, 9)
                                    }
                                }
                                .noteContextMenu(for: n) { path.append(n.id) }
                            }
                        }
                    }

                    // ── Block 4: 项目进展 ─────────────────────────────────
                    TodayProjectSnapshots(projects: projects, checks: habitChecks, reviews: reviews,
                                          layout: hSize == .regular ? .cards : .rows)

                    // Empty state (no pinned, no calendar)
                    if regularPinnedNotes.isEmpty && longTermNotes.isEmpty && calendarNotes.isEmpty
                        && todayHabits.isEmpty {
                        emptyState
                    }

                    GuideHint(topic: .today)
                        .padding(.top, 10)
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 32)
            }
            .readableContentWidth(820)
            .scrollContentBackground(.hidden)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { ThemeToggleButton() }
                ToolbarItem(placement: .principal) { navTitle }
            }
            .navigationDestination(for: UUID.self) { id in
                if let note = allNotes.first(where: { $0.id == id }) {
                    NoteDetailScreen(note: note) {
                        if !path.isEmpty { path.removeLast() }
                    }
                }
            }
            .navigationDestination(for: ProjectRoute.self) { ProjectDestination(route: $0) }
            .onAppear { weather.start() }
            .sheet(item: $reviewing) { ReviewSheet(project: $0) }
        }
    }

    // MARK: - Nav title

    private var navTitle: some View {
        VStack(spacing: 2) {
            Text(Date().formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(.primary)
            Text(L("TODAY", "今日"))
                .font(.system(size: 16, weight: .bold, design: .monospaced))
                .foregroundStyle(CyberPalette.neonCyan.opacity(0.85))
                .kerning(3)
        }
    }

    // MARK: - Pinned grid

    /// Shared 2-column card grid for both the 置顶 and 长期 buckets.
    /// Cards drag-to-reorder within their bucket; the drop renumbers
    /// `note.order` so the manual order persists + syncs.
    @ViewBuilder
    private func pinnedGrid(_ notes: [Note]) -> some View {
        ReorderableNoteGrid(
            notes,
            // Phone: the two columns it was designed around. iPad: as many
            // ~240pt cards as the (capped) width fits, so a wide screen
            // shows more tasks rather than two very wide ones.
            columns: hSize == .regular
                ? [GridItem(.adaptive(minimum: 240, maximum: 320), spacing: 10)]
                : [
                    GridItem(.flexible(), spacing: 10),
                    GridItem(.flexible(), spacing: 10)
                  ],
            spacing: 10,
            card: { n in
                Button { path.append(n.id) } label: {
                    TodayPinnedCard(note: n)
                }
                .buttonStyle(.plain)
                // Long-press = the same actions the Mac right-click
                // surfaces (Schedule, Mark done, Pin, Long-term, …).
                .noteContextMenu(for: n) { path.append(n.id) }
            },
            commit: { ordered, moved in
                for (i, n) in ordered.enumerated() { n.order = Double(i) }
                moved.touch()
                try? ctx.save()
            }
        )
    }

    // MARK: - Section header

    private func sectionHeader(icon: String, title: String, tint: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .black))
                .foregroundStyle(tint)
            Text(title.uppercased())
                .font(.system(size: 14, weight: .bold, design: .monospaced))
                .foregroundStyle(tint)
                .kerning(2)
            Rectangle()
                .fill(tint.opacity(0.18))
                .frame(height: 0.6)
        }
    }

    // MARK: - Empty state

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "sparkles")
                .font(.system(size: 42))
                .foregroundStyle(CyberPalette.neonCyan.opacity(0.45))
            Text(L("All clear", "今日清净"))
                .font(.system(size: 19, weight: .semibold, design: .rounded))
                .foregroundStyle(.primary.opacity(0.65))
            Text(L("Pin a task or give it a due date to see it here.",
                   "置顶任务或设定截止日期，就会出现在这里。"))
                .font(.system(size: 14))
                .foregroundStyle(.primary.opacity(0.45))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 40)
    }
}
