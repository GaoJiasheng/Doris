import Foundation
import SwiftData

// MARK: - Day keys

/// "yyyy-MM-dd" in the local calendar — the key habit marks and reviews use.
public enum DayKey {
    public static func of(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    public static func date(_ key: String, calendar: Calendar = .current) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    /// The keys of the `count` days ending with `date`, oldest first.
    public static func lastDays(_ count: Int, endingAt date: Date = Date(),
                                calendar: Calendar = .current) -> [String] {
        let start = calendar.startOfDay(for: date)
        return (0..<count).reversed().compactMap { back in
            calendar.date(byAdding: .day, value: -back, to: start).map { of($0, calendar: calendar) }
        }
    }
}

// MARK: - Items

public enum ProjectItemKind: String, Sendable {
    case todo = ""
    case habit
}

public enum HabitCadence: String, CaseIterable, Sendable {
    /// Check it every day.
    case daily
    /// N times a week (`weeklyTarget`).
    case weekly
    /// Only when the situation comes up: did it / didn't.
    case whenever
    /// Held every day by default; a mark is a break.
    case keep

    public var label: String {
        switch self {
        case .daily:    return "每天"
        case .weekly:   return "每周"
        case .whenever: return "遇到时"
        case .keep:     return "守住"
        }
    }

    public var hint: String {
        switch self {
        case .daily:    return "每天点一下"
        case .weekly:   return "一周凑够次数就行"
        case .whenever: return "遇到了才记做到没做到"
        case .keep:     return "默认守住，破了才记一笔"
        }
    }
}

extension Note {
    public var itemKind: ProjectItemKind {
        get { ProjectItemKind(rawValue: itemKindRaw) ?? .todo }
        set { itemKindRaw = newValue.rawValue }
    }

    public var isHabit: Bool { itemKindRaw == ProjectItemKind.habit.rawValue }

    public var cadence: HabitCadence {
        get { HabitCadence(rawValue: cadenceRaw) ?? .daily }
        set { cadenceRaw = newValue.rawValue }
    }

    /// The project this note belongs to (nil for plain folders / none).
    public var project: Folder? {
        guard let f = folder, f.isProject else { return nil }
        return f
    }

    /// Whether the note belongs in the ordinary to-do surfaces (待办 list,
    /// Today, widgets, notch, calendar, agents). Habits never do; a
    /// project's to-do only once it has a date — until then it lives in
    /// its project. Everything from before 1.15.0 is listed.
    public var isListedAsTask: Bool {
        if isHabit { return false }
        if let p = project {
            if p.deletedAt != nil { return false }
            return dueDate != nil
        }
        return true
    }
}

extension Sequence where Element == Note {
    /// `isListedAsTask` applied — the filter every to-do surface uses.
    public func listedAsTasks() -> [Note] { filter(\.isListedAsTask) }
}

// MARK: - Projects

public struct ReviewQuestion: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable { case check, score }
    public var id: UUID
    public var kind: Kind
    public var title: String

    public init(id: UUID = UUID(), kind: Kind, title: String) {
        self.id = id
        self.kind = kind
        self.title = title
    }
}

extension Folder {
    /// Live projects: not archived, not deleted.
    public var isLiveProject: Bool { isProject && archivedAt == nil && deletedAt == nil }

    public var principles: [String] {
        get { Self.lines(principlesText) }
        set { principlesText = newValue.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }.joined(separator: "\n") }
    }

    public var sections: [String] {
        get { Self.lines(sectionsText) }
        set { sectionsText = newValue.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }.joined(separator: "\n") }
    }

    public var reviewQuestions: [ReviewQuestion] {
        get {
            guard let data = reviewQuestionsJSON.data(using: .utf8),
                  let qs = try? JSONDecoder().decode([ReviewQuestion].self, from: data) else { return [] }
            return qs
        }
        set {
            let data = (try? JSONEncoder().encode(newValue)) ?? Data("[]".utf8)
            reviewQuestionsJSON = String(decoding: data, as: UTF8.self)
        }
    }

    /// The principle shown on `date`: rotates one a day, stable within a day.
    public func principle(on date: Date = Date(), calendar: Calendar = .current) -> String? {
        let list = principles
        guard !list.isEmpty else { return nil }
        let day = calendar.ordinality(of: .day, in: .era, for: date) ?? 0
        return list[day % list.count]
    }

    /// Number of modules switched on.
    public var enabledModuleCount: Int {
        [todosEnabled, habitsEnabled, reviewEnabled, principlesEnabled].filter { $0 }.count
    }

    /// Live (not trashed / archived) notes of this project.
    public var liveItems: [Note] {
        (notes ?? []).filter { !$0.isTrashed && !$0.archived }
    }

    public var todos: [Note] { liveItems.filter { !$0.isHabit } }
    public var habits: [Note] { liveItems.filter(\.isHabit) }

    /// Turns a folder into a fresh project with only to-dos on.
    public static func newProject(name: String, colorHex: String?, position: Int) -> Folder {
        let f = Folder(name: name, colorHex: colorHex, position: position)
        f.isProject = true
        f.todosEnabled = true
        return f
    }

    /// Default questions when review is first switched on.
    public static let defaultReviewQuestions: [ReviewQuestion] = [
        ReviewQuestion(kind: .score, title: "今天整体感觉"),
    ]

    /// Archive a project: it leaves the lists; its dated to-dos stay in 待办.
    public func archiveProject() {
        archivedAt = Date()
        updatedAt = Date()
    }

    /// Back from the archive, at the end of the project list.
    public func unarchiveProject(among all: [Folder]) {
        archivedAt = nil
        position = (all.filter { $0.isLiveProject && $0.id != id }.map(\.position).max() ?? -1) + 1
        updatedAt = Date()
    }

    /// Delete a project: it and every item in it go to the trash.
    public func trashProject() {
        let now = Date()
        for n in notes ?? [] where !n.isTrashed {
            n.deleted = true
            n.deletedAt = now
            n.touch()
        }
        deletedAt = now
        updatedAt = now
    }

    /// Undo `trashProject`: the project and what went with it. Items that
    /// were in the trash before it stay there.
    public func untrashProject() {
        let at = deletedAt
        for n in notes ?? [] where n.isTrashed && n.deletedAt == at { n.untrash() }
        deletedAt = nil
        updatedAt = Date()
    }

    private static func lines(_ text: String) -> [String] {
        text.split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}

/// The project palette (matches Doris's neon accents).
public enum ProjectPalette {
    public static let colors: [String] = ["#B4A0FF", "#00D9FF", "#FF4DBF", "#FFB36B", "#7CF29A", "#FFE066"]
}

// MARK: - Habit stats

/// What a habit looks like on one day.
public enum HabitDayState: Equatable, Sendable {
    /// Did it (daily/weekly/whenever +1), or held (keep, no break).
    case done
    /// Didn't (whenever -1) or broke it (keep -1).
    case missed
    /// Nothing marked / not applicable that day.
    case empty
}

/// Everything the UI shows about one habit, computed from its marks.
public struct HabitStats: Equatable, Sendable {
    public var today: HabitDayState
    /// Oldest first; `days.count` == the requested window.
    public var days: [HabitDayState]
    /// Daily: consecutive days done ending today (or yesterday if today is
    /// still open). Keep: days since the last break (or since creation).
    /// Weekly / whenever: 0.
    public var streak: Int
    public var longest: Int
    /// Weekly: marks this week (Mon–Sun). Whenever: done this week.
    public var weekDone: Int
    /// Whenever: missed this week.
    public var weekMissed: Int
    /// Whether today's "today's habits" count treats it as finished.
    public var satisfiedToday: Bool

    public static func compute(habit: Note, checks: [HabitCheck], window: Int = 7,
                               now: Date = Date(), calendar: Calendar = .current) -> HabitStats {
        let live = checks.filter { $0.voidedAt == nil && $0.habitID == habit.id }
        var plus: [String: Int] = [:], minus: [String: Int] = [:]
        for c in live {
            if c.delta > 0 { plus[c.day, default: 0] += 1 } else { minus[c.day, default: 0] += 1 }
        }
        let todayKey = DayKey.of(now, calendar: calendar)
        let createdKey = DayKey.of(habit.createdAt, calendar: calendar)
        let cadence = habit.cadence

        func state(_ key: String) -> HabitDayState {
            switch cadence {
            case .keep:
                if minus[key] != nil { return .missed }
                return key >= createdKey && key <= todayKey ? .done : .empty
            case .whenever:
                if minus[key] != nil && plus[key] == nil { return .missed }
                return plus[key] != nil ? .done : .empty
            case .daily, .weekly:
                return plus[key] != nil ? .done : .empty
            }
        }

        let keys = DayKey.lastDays(window, endingAt: now, calendar: calendar)
        let days = keys.map(state)

        // Week (Monday start) counts.
        var weekCal = calendar
        weekCal.firstWeekday = 2
        let weekStart = weekCal.dateInterval(of: .weekOfYear, for: now)?.start ?? now
        let weekStartKey = DayKey.of(weekStart, calendar: calendar)
        var weekDone = 0, weekMissed = 0
        for (k, v) in plus where k >= weekStartKey && k <= todayKey { weekDone += v }
        for (k, v) in minus where k >= weekStartKey && k <= todayKey { weekMissed += v }
        if cadence == .daily { weekDone = plus.keys.filter { $0 >= weekStartKey && $0 <= todayKey }.count }

        // Streaks.
        var streak = 0, longest = 0
        switch cadence {
        case .daily:
            var day = calendar.startOfDay(for: now)
            if plus[todayKey] == nil, let y = calendar.date(byAdding: .day, value: -1, to: day) { day = y }
            while plus[DayKey.of(day, calendar: calendar)] != nil {
                streak += 1
                guard let prev = calendar.date(byAdding: .day, value: -1, to: day) else { break }
                day = prev
            }
            let doneDays = plus.keys.compactMap { DayKey.date($0, calendar: calendar) }.sorted()
            var run = 0
            var last: Date?
            for d in doneDays {
                if let l = last, calendar.dateComponents([.day], from: l, to: d).day == 1 { run += 1 } else { run = 1 }
                longest = max(longest, run)
                last = d
            }
        case .keep:
            let breaks = minus.keys.filter { $0 <= todayKey }.sorted()
            let from = breaks.last.flatMap { DayKey.date($0, calendar: calendar) }
                .flatMap { calendar.date(byAdding: .day, value: 1, to: $0) }
                ?? calendar.startOfDay(for: habit.createdAt)
            streak = max(0, (calendar.dateComponents([.day], from: from, to: calendar.startOfDay(for: now)).day ?? 0) + 1)
            if minus[todayKey] != nil { streak = 0 }
            // Longest: gaps between breaks.
            var prev = calendar.startOfDay(for: habit.createdAt)
            for b in breaks.compactMap({ DayKey.date($0, calendar: calendar) }) {
                longest = max(longest, calendar.dateComponents([.day], from: prev, to: b).day ?? 0)
                prev = calendar.date(byAdding: .day, value: 1, to: b) ?? b
            }
            longest = max(longest, streak)
        case .weekly, .whenever:
            break
        }

        let today = state(todayKey)
        let satisfied: Bool
        switch cadence {
        case .daily:    satisfied = today == .done
        case .weekly:   satisfied = weekDone >= max(1, habit.weeklyTarget) || today == .done
        case .whenever: satisfied = true
        case .keep:     satisfied = today == .done
        }
        return HabitStats(today: today, days: days, streak: streak, longest: longest,
                          weekDone: weekDone, weekMissed: weekMissed, satisfiedToday: satisfied)
    }

    /// Short status line ("连续 7 天", "本周 1/3", "第 5 天" …).
    public func summary(for habit: Note) -> String {
        switch habit.cadence {
        case .daily:    return streak > 0 ? "连续 \(streak) 天" : (today == .done ? "今天做到了" : "今天还没")
        case .weekly:   return "本周 \(weekDone)/\(max(1, habit.weeklyTarget))"
        case .whenever:
            if weekDone + weekMissed == 0 { return "本周没遇到" }
            return "本周 做到 \(weekDone) · 没做到 \(weekMissed)"
        case .keep:     return today == .missed ? "今天破了" : "第 \(streak) 天"
        }
    }
}

// MARK: - Habit marking

@MainActor
public enum HabitStore {
    public static func checks(for habitIDs: Set<UUID>, in context: ModelContext) -> [HabitCheck] {
        let all = (try? context.fetch(FetchDescriptor<HabitCheck>(
            predicate: #Predicate { $0.voidedAt == nil }))) ?? []
        return all.filter { habitIDs.contains($0.habitID) }
    }

    /// Daily / weekly: toggle today's +1. Returns the new state (true = marked).
    @discardableResult
    public static func toggleToday(_ habit: Note, in context: ModelContext, now: Date = Date()) -> Bool {
        let key = DayKey.of(now)
        let existing = checks(for: [habit.id], in: context).filter { $0.day == key && $0.delta > 0 }
        if existing.isEmpty {
            context.insert(HabitCheck(habitID: habit.id, day: key, delta: 1))
            try? context.save()
            return true
        }
        for c in existing { c.voidedAt = now }
        try? context.save()
        return false
    }

    /// Whenever (+1 / -1), weekly (+1, several a day allowed), keep (-1 break).
    public static func mark(_ habit: Note, delta: Int, memo: String = "",
                            in context: ModelContext, now: Date = Date()) {
        context.insert(HabitCheck(habitID: habit.id, day: DayKey.of(now), delta: delta, memo: memo))
        try? context.save()
    }

    /// Undo a single mark.
    public static func void(_ check: HabitCheck, in context: ModelContext) {
        check.voidedAt = Date()
        try? context.save()
    }

    /// The tap on a habit's ring in "today's habits" — does the obvious
    /// thing per cadence: daily/weekly toggle today's mark; keep toggles a
    /// break today; whenever marks "did it" (or undoes today's last mark).
    public static func primaryTap(_ habit: Note, in context: ModelContext, now: Date = Date()) {
        let key = DayKey.of(now)
        switch habit.cadence {
        case .daily, .weekly:
            toggleToday(habit, in: context, now: now)
        case .keep:
            let breaks = checks(for: [habit.id], in: context).filter { $0.day == key && $0.delta < 0 }
            if breaks.isEmpty { mark(habit, delta: -1, in: context, now: now) }
            else { for c in breaks { c.voidedAt = now }; try? context.save() }
        case .whenever:
            let today = checks(for: [habit.id], in: context).filter { $0.day == key }
                .sorted { $0.createdAt < $1.createdAt }
            if let last = today.last { void(last, in: context) }
            else { mark(habit, delta: 1, in: context, now: now) }
        }
    }
}

// MARK: - Reviews

public struct ReviewAnswers: Equatable {
    public var values: [UUID: Int]

    public init(values: [UUID: Int] = [:]) { self.values = values }

    public init(json: String) {
        guard let data = json.data(using: .utf8),
              let raw = try? JSONDecoder().decode([String: Int].self, from: data) else {
            values = [:]; return
        }
        var v: [UUID: Int] = [:]
        for (k, n) in raw { if let id = UUID(uuidString: k) { v[id] = n } }
        values = v
    }

    public var json: String {
        let raw = Dictionary(uniqueKeysWithValues: values.map { ($0.key.uuidString, $0.value) })
        let data = (try? JSONEncoder().encode(raw)) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    /// Sum of the score answers and the maximum possible (5 per score question).
    public func scoreTotal(for questions: [ReviewQuestion]) -> (total: Int, max: Int)? {
        let scores = questions.filter { $0.kind == .score }
        guard !scores.isEmpty else { return nil }
        let total = scores.reduce(0) { $0 + (values[$1.id] ?? 0) }
        return (total, scores.count * 5)
    }
}

@MainActor
public enum ReviewStore {
    /// The project's entry for a day (latest if two devices both wrote one).
    public static func entry(project: UUID, day: String, in context: ModelContext) -> ReviewEntry? {
        let all = (try? context.fetch(FetchDescriptor<ReviewEntry>(
            predicate: #Predicate { $0.projectID == project && $0.day == day && $0.deletedAt == nil }))) ?? []
        return all.max { $0.updatedAt < $1.updatedAt }
    }

    public static func entries(project: UUID, in context: ModelContext) -> [ReviewEntry] {
        let all = (try? context.fetch(FetchDescriptor<ReviewEntry>(
            predicate: #Predicate { $0.projectID == project && $0.deletedAt == nil }))) ?? []
        // Latest per day, newest day first.
        var byDay: [String: ReviewEntry] = [:]
        for e in all where (byDay[e.day]?.updatedAt ?? .distantPast) < e.updatedAt { byDay[e.day] = e }
        return byDay.values.sorted { $0.day > $1.day }
    }

    /// Fetch-or-create today's entry and write it.
    public static func save(project: Folder, day: String, answers: ReviewAnswers, text: String,
                            skipped: Bool = false, in context: ModelContext) {
        let e = entry(project: project.id, day: day, in: context) ?? {
            let n = ReviewEntry(projectID: project.id, day: day)
            context.insert(n)
            return n
        }()
        e.answersJSON = answers.json
        e.text = text
        e.skipped = skipped
        e.updatedAt = Date()
        try? context.save()
    }

    /// Whether today's review still needs doing (enabled, not saved or skipped).
    public static func isPending(_ project: Folder, now: Date = Date(), in context: ModelContext) -> Bool {
        guard project.isLiveProject, project.reviewEnabled else { return false }
        return entry(project: project.id, day: DayKey.of(now), in: context) == nil
    }
}
