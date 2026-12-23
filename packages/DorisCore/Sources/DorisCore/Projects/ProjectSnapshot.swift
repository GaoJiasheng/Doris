import Foundation

/// What a project's card on 今日 shows: one headline number, one picture
/// and one line of what today still asks for.
///
/// The picture follows the project's main module — the first of to-dos,
/// habits, review, principles that has something in it — so a moving
/// project reads as a progress bar, a habit project as its last seven days,
/// a review project as its recent scores. The other modules only add a
/// short mark to the today line.
public struct ProjectSnapshot: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case todos, habits, review, principles }

    /// One stretch of the to-do bar: a section (or "" for to-dos in none).
    public struct Segment: Equatable, Sendable {
        public var name: String
        public var done: Int
        public var total: Int
    }

    /// A day in the seven-day strips.
    public enum DayMark: Equatable, Sendable {
        /// Every habit done.
        case full
        /// Some done.
        case partial
        /// Broken / didn't (keep, whenever).
        case missed
        /// Nothing.
        case empty
        /// Today, still open.
        case pending
    }

    public struct WeeklyHabit: Equatable, Sendable {
        public var title: String
        public var done: Int
        public var target: Int
    }

    /// The pieces of the today line, in display order.
    public enum TodayBit: Equatable, Sendable {
        case overdue(Int)
        case dueToday(Int)
        case unscheduled(Int)
        case next(String)
        /// Habits not done yet today (titles).
        case habitsLeft([String])
        /// A compact habit count for projects led by something else.
        case habitDots(done: Int, total: Int)
        case weekly(WeeklyHabit)
        /// Review time (nil = no reminder) and whether today's is written.
        case review(minute: Int?, done: Bool)
        case principle(String)
        /// Nothing in the project yet.
        case empty
        case allDone
    }

    public var id: UUID
    public var kind: Kind

    // To-dos
    public var todoDone = 0
    public var todoTotal = 0
    public var segments: [Segment] = []
    public var overdue = 0
    public var dueToday = 0
    public var unscheduled = 0
    public var next: String?

    // Habits
    /// Habits with an obligation every day (daily, keep). Weekly ones
    /// count per week (`weekly`); "whenever" ones never ask.
    public var habitCount = 0
    public var habitsDoneToday = 0
    public var habitsLeft: [String] = []
    /// Best running streak among the daily / keep habits.
    public var streak = 0
    /// The first weekly habit, for projects that only count per week.
    public var weekly: WeeklyHabit?
    /// The last seven days, oldest first; empty without habits.
    public var habitDays: [DayMark] = []

    // Review
    public var reviewEnabled = false
    public var reviewDoneToday = false
    public var reviewDueNow = false
    public var reviewMinute: Int?
    /// Whether the review has score questions (otherwise a day is just
    /// written or not).
    public var reviewHasScores = false
    /// Last seven days, oldest first: 0…1 (written without scores = 1),
    /// nil = not written.
    public var reviewDays: [Double?] = []
    /// The latest written review's score out of 10.
    public var latestScore: Double?
    public var reviewsWritten = 0

    // Principles
    public var principle: String?

    /// Something is due today and not done yet.
    public var needsAttention: Bool {
        overdue > 0 || dueToday > 0 || !habitsLeft.isEmpty || reviewDueNow
    }

    /// The project asks for something today and all of it is done.
    public var allDoneToday = false

    public var percent: Int {
        todoTotal == 0 ? 0 : Int((Double(todoDone) / Double(todoTotal) * 100).rounded())
    }

    /// The today line.
    public var todayBits: [TodayBit] {
        if allDoneToday { return [.allDone] }
        var bits: [TodayBit] = []
        let todoBits: [TodayBit] = (overdue > 0 ? [.overdue(overdue)] : []) + (dueToday > 0 ? [.dueToday(dueToday)] : [])
        let habitBit: TodayBit? = habitCount > 0 && habitsDoneToday < habitCount
            ? .habitDots(done: habitsDoneToday, total: habitCount) : nil
        let reviewBit: TodayBit? = reviewEnabled ? .review(minute: reviewMinute, done: reviewDoneToday) : nil

        switch kind {
        case .todos:
            bits += todoBits
            if let habitBit { bits.append(habitBit) }
            if let reviewBit { bits.append(reviewBit) }
            if todoBits.isEmpty && unscheduled > 0 { bits.append(.unscheduled(unscheduled)) }
            if let next { bits.append(.next(next)) }
        case .habits:
            if !habitsLeft.isEmpty { bits.append(.habitsLeft(habitsLeft)) }
            if let w = weekly, w.done < w.target { bits.append(.weekly(w)) }
            bits += todoBits
            if let reviewBit { bits.append(reviewBit) }
        case .review:
            if let reviewBit { bits.append(reviewBit) }
            bits += todoBits
            if let habitBit { bits.append(habitBit) }
            if let principle { bits.append(.principle(principle)) }
        case .principles:
            if let principle { bits.append(.principle(principle)) }
        }
        return bits.isEmpty ? [.empty] : bits
    }

    // MARK: - Building

    /// - Parameters:
    ///   - checks: live marks of this project's habits (others are ignored).
    ///   - reviews: live review entries of this project (others are ignored).
    public static func make(project: Folder, checks: [HabitCheck], reviews: [ReviewEntry],
                            now: Date = Date(), calendar: Calendar = .current) -> ProjectSnapshot {
        var s = ProjectSnapshot(id: project.id, kind: .todos)
        let startOfToday = calendar.startOfDay(for: now)
        let startOfTomorrow = calendar.date(byAdding: .day, value: 1, to: startOfToday) ?? now

        // To-dos.
        var todayAsks = false
        if project.todosEnabled {
            let todos = project.todos
            let sections = project.sections
            s.todoTotal = todos.count
            s.todoDone = todos.filter(\.done).count
            let open = todos.filter { !$0.done }
            s.overdue = open.filter { ($0.dueDate ?? .distantFuture) < startOfToday }.count
            s.dueToday = open.filter { d in d.dueDate.map { $0 >= startOfToday && $0 < startOfTomorrow } ?? false }.count
            s.unscheduled = open.filter { $0.dueDate == nil }.count
            todayAsks = todos.contains { n in
                guard let d = n.dueDate else { return false }
                return d < startOfTomorrow && (!n.done || d >= startOfToday)
            }

            func sectionIndex(_ n: Note) -> Int { sections.firstIndex(of: n.projectSection) ?? -1 }
            let nextUp = open.sorted { a, b in
                func rank(_ n: Note) -> Int {
                    guard let d = n.dueDate else { return 2 }
                    return d < startOfToday ? 0 : (d < startOfTomorrow ? 1 : 2)
                }
                let ra = rank(a), rb = rank(b)
                if ra != rb { return ra < rb }
                if ra < 2, let da = a.dueDate, let db = b.dueDate, da != db { return da < db }
                let sa = sectionIndex(a), sb = sectionIndex(b)
                if sa != sb { return sa < sb }
                return a.order != b.order ? a.order < b.order : a.createdAt < b.createdAt
            }.first
            s.next = nextUp.map { $0.title.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }

            if !sections.isEmpty {
                let known = Set(sections)
                let loose = todos.filter { !known.contains($0.projectSection) }
                var segs: [Segment] = []
                if !loose.isEmpty { segs.append(Segment(name: "", done: loose.filter(\.done).count, total: loose.count)) }
                for name in sections {
                    let items = todos.filter { $0.projectSection == name }
                    if !items.isEmpty { segs.append(Segment(name: name, done: items.filter(\.done).count, total: items.count)) }
                }
                if segs.count > 1 { s.segments = segs }
            }
        }

        // Habits.
        let habits = project.habitsEnabled ? project.habits.sorted {
            $0.order != $1.order ? $0.order < $1.order : $0.createdAt < $1.createdAt
        } : []
        if !habits.isEmpty {
            let byHabit = Dictionary(grouping: checks.filter { $0.voidedAt == nil }, by: \.habitID)
            let stats = habits.map { ($0, HabitStats.compute(habit: $0, checks: byHabit[$0.id] ?? [],
                                                            window: 7, now: now, calendar: calendar)) }
            let counted = stats.filter { [.daily, .keep].contains($0.0.cadence) }
            s.habitCount = counted.count
            s.habitsDoneToday = counted.filter { $0.1.satisfiedToday }.count
            s.habitsLeft = counted.filter { !$0.1.satisfiedToday }.map { $0.0.title }
            s.streak = stats.filter { [.daily, .keep].contains($0.0.cadence) }.map(\.1.streak).max() ?? 0
            if let w = stats.first(where: { $0.0.cadence == .weekly }) {
                s.weekly = WeeklyHabit(title: w.0.title, done: w.1.weekDone, target: max(1, w.0.weeklyTarget))
            }
            let base = counted.isEmpty ? stats : counted
            s.habitDays = (0..<7).map { i in
                let done = base.filter { $0.1.days[i] == .done }.count
                let missed = base.filter { $0.1.days[i] == .missed }.count
                if done == base.count { return .full }
                if done > 0 { return .partial }
                if i == 6 { return .pending }
                return missed > 0 ? .missed : .empty
            }
            if s.habitCount > 0 { todayAsks = true }
        }

        // Review.
        if project.reviewEnabled {
            s.reviewEnabled = true
            todayAsks = true
            let mine = reviews.filter { $0.projectID == project.id && $0.deletedAt == nil }
            var byDay: [String: ReviewEntry] = [:]
            for e in mine where (byDay[e.day]?.updatedAt ?? .distantPast) < e.updatedAt { byDay[e.day] = e }
            let todayKey = DayKey.of(now, calendar: calendar)
            s.reviewDoneToday = byDay[todayKey] != nil
            s.reviewMinute = project.reviewReminderMinute >= 0 ? project.reviewReminderMinute : nil
            let due = s.reviewMinute ?? 18 * 60
            let nowMinute = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
            s.reviewDueNow = !s.reviewDoneToday && nowMinute >= due

            let questions = project.reviewQuestions
            s.reviewHasScores = questions.contains { $0.kind == .score }
            func value(_ e: ReviewEntry) -> Double? {
                if e.skipped { return nil }
                guard let t = ReviewAnswers(json: e.answersJSON).scoreTotal(for: questions) else { return 1 }
                return t.max > 0 ? Double(t.total) / Double(t.max) : nil
            }
            s.reviewDays = DayKey.lastDays(7, endingAt: now, calendar: calendar).map { k in byDay[k].flatMap(value) }
            s.reviewsWritten = s.reviewDays.compactMap { $0 }.count
            if s.reviewHasScores {
                let latest = byDay.values.filter { !$0.skipped }.sorted { $0.day > $1.day }
                    .lazy.compactMap { e -> Double? in
                        guard let t = ReviewAnswers(json: e.answersJSON).scoreTotal(for: questions), t.max > 0 else { return nil }
                        return Double(t.total) / Double(t.max) * 10
                    }.first
                s.latestScore = latest
            }
        }

        // Principles.
        if project.principlesEnabled { s.principle = project.principle(on: now, calendar: calendar) }

        // Main module: the first that has something in it.
        if project.todosEnabled && s.todoTotal > 0 { s.kind = .todos }
        else if !habits.isEmpty { s.kind = .habits }
        else if project.reviewEnabled { s.kind = .review }
        else if s.principle != nil { s.kind = .principles }
        else { s.kind = .todos }

        let reviewLeft = s.reviewEnabled && !s.reviewDoneToday
        s.allDoneToday = todayAsks && s.overdue == 0 && s.dueToday == 0 && s.habitsLeft.isEmpty && !reviewLeft
        return s
    }

    /// Cards for Today: projects with something open today first, then the
    /// rest, each group in the projects' own order.
    public static func forToday(projects: [Folder], checks: [HabitCheck], reviews: [ReviewEntry],
                                now: Date = Date(), calendar: Calendar = .current) -> [ProjectSnapshot] {
        let live = projects.filter(\.isLiveProject).sorted {
            $0.position != $1.position ? $0.position < $1.position : $0.createdAt < $1.createdAt
        }
        let ids = Set(live.flatMap { $0.habits.map(\.id) })
        let myChecks = checks.filter { ids.contains($0.habitID) }
        let snaps = live.map { p in
            make(project: p, checks: myChecks, reviews: reviews, now: now, calendar: calendar)
        }
        return snaps.filter(\.needsAttention) + snaps.filter { !$0.needsAttention }
    }
}
