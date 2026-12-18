import XCTest
import SwiftData
@testable import DorisCore

/// Projects: which notes reach the to-do lists, habit stats per cadence,
/// review storage.
@MainActor
final class ProjectTests: XCTestCase {
    private var container: ModelContainer!
    private var ctx: ModelContext { container.mainContext }
    private let cal = Calendar.current

    override func setUp() async throws {
        container = try ModelContainerFactory.make(useCloudKit: false, inMemory: true)
    }

    private func day(_ offset: Int, from now: Date) -> String {
        DayKey.of(cal.date(byAdding: .day, value: offset, to: now)!)
    }

    func testListingRules() {
        let p = Folder.newProject(name: "P", colorHex: nil, position: 0)
        ctx.insert(p)
        let plain = Note(title: "plain"); ctx.insert(plain)
        let undated = Note(title: "undated", folder: p); ctx.insert(undated)
        let dated = Note(title: "dated", dueDate: Date(), folder: p); ctx.insert(dated)
        let habit = Note(title: "habit", folder: p); habit.itemKind = .habit; ctx.insert(habit)
        let legacyFolder = Folder(name: "cli"); ctx.insert(legacyFolder)
        let inFolder = Note(title: "in folder", folder: legacyFolder); ctx.insert(inFolder)

        XCTAssertEqual(Set([plain, undated, dated, habit, inFolder].listedAsTasks().map(\.title)),
                       ["plain", "dated", "in folder"])
        p.trashProject()
        XCTAssertFalse(dated.isListedAsTask, "a deleted project's items leave the lists")
        XCTAssertTrue(dated.isTrashed)
    }

    func testDailyStreak() {
        let now = Date()
        let h = Note(title: "h"); h.itemKind = .habit; h.cadence = .daily
        h.createdAt = cal.date(byAdding: .day, value: -20, to: now)!
        ctx.insert(h)
        // Done 3 days running up to yesterday, today still open.
        let checks = [-1, -2, -3, -6].map { HabitCheck(habitID: h.id, day: day($0, from: now), delta: 1) }
        var s = HabitStats.compute(habit: h, checks: checks, now: now)
        XCTAssertEqual(s.streak, 3)
        XCTAssertEqual(s.today, .empty)
        XCTAssertFalse(s.satisfiedToday)
        s = HabitStats.compute(habit: h, checks: checks + [HabitCheck(habitID: h.id, day: day(0, from: now), delta: 1)], now: now)
        XCTAssertEqual(s.streak, 4)
        XCTAssertEqual(s.longest, 4)
        XCTAssertTrue(s.satisfiedToday)
        // A voided mark doesn't count.
        let v = HabitCheck(habitID: h.id, day: day(0, from: now), delta: 1); v.voidedAt = now
        XCTAssertEqual(HabitStats.compute(habit: h, checks: checks + [v], now: now).streak, 3)
    }

    func testKeepStreakResetsOnBreak() {
        let now = Date()
        let h = Note(title: "keep"); h.itemKind = .habit; h.cadence = .keep
        h.createdAt = cal.date(byAdding: .day, value: -9, to: now)!
        ctx.insert(h)
        XCTAssertEqual(HabitStats.compute(habit: h, checks: [], now: now).streak, 10)
        let brk = HabitCheck(habitID: h.id, day: day(-4, from: now), delta: -1)
        let s = HabitStats.compute(habit: h, checks: [brk], now: now)
        XCTAssertEqual(s.streak, 4, "days after the break, today included")
        XCTAssertEqual(s.longest, 5)
        let today = HabitCheck(habitID: h.id, day: day(0, from: now), delta: -1)
        XCTAssertEqual(HabitStats.compute(habit: h, checks: [brk, today], now: now).streak, 0)
    }

    func testToggleTodayAndReview() {
        let p = Folder.newProject(name: "P", colorHex: nil, position: 0)
        p.reviewEnabled = true
        p.reviewQuestions = [ReviewQuestion(kind: .score, title: "a"), ReviewQuestion(kind: .check, title: "b")]
        ctx.insert(p)
        let h = Note(title: "h", folder: p); h.itemKind = .habit; ctx.insert(h)
        XCTAssertTrue(HabitStore.toggleToday(h, in: ctx))
        XCTAssertEqual(HabitStats.compute(habit: h, checks: HabitStore.checks(for: [h.id], in: ctx)).today, .done)
        XCTAssertFalse(HabitStore.toggleToday(h, in: ctx))
        XCTAssertEqual(HabitStats.compute(habit: h, checks: HabitStore.checks(for: [h.id], in: ctx)).today, .empty)

        XCTAssertTrue(ReviewStore.isPending(p, in: ctx))
        let q = p.reviewQuestions
        ReviewStore.save(project: p, day: DayKey.of(Date()), answers: ReviewAnswers(values: [q[0].id: 4, q[1].id: 1]),
                         text: "ok", in: ctx)
        XCTAssertFalse(ReviewStore.isPending(p, in: ctx))
        let e = ReviewStore.entry(project: p.id, day: DayKey.of(Date()), in: ctx)!
        let a = ReviewAnswers(json: e.answersJSON)
        XCTAssertEqual(a.scoreTotal(for: q)?.total, 4)
        XCTAssertEqual(a.scoreTotal(for: q)?.max, 5)
    }

    func testPrincipleRotates() {
        let p = Folder.newProject(name: "P", colorHex: nil, position: 0)
        p.principles = ["a", " b ", "", "c"]
        XCTAssertEqual(p.principles, ["a", "b", "c"])
        let d = Date()
        let next = cal.date(byAdding: .day, value: 1, to: d)!
        XCTAssertNotEqual(p.principle(on: d), p.principle(on: next))
    }
}
