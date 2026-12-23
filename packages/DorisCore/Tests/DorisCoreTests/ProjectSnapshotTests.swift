import XCTest
import SwiftData
@testable import DorisCore

/// The project cards on 今日: which module leads, the numbers, the today line.
@MainActor
final class ProjectSnapshotTests: XCTestCase {
    private var container: ModelContainer!
    private var ctx: ModelContext { container.mainContext }
    private let cal = Calendar.current

    override func setUp() async throws {
        container = try ModelContainerFactory.make(useCloudKit: false, inMemory: true)
    }

    /// Noon today, so "earlier today" and "later today" both exist.
    private var noon: Date { cal.date(bySettingHour: 12, minute: 0, second: 0, of: Date())! }
    private func days(_ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: noon)! }

    private func project(_ name: String, todos: Bool = true, habits: Bool = false,
                         review: Bool = false, principles: Bool = false) -> Folder {
        let p = Folder.newProject(name: name, colorHex: nil, position: 0)
        p.todosEnabled = todos
        p.habitsEnabled = habits
        p.reviewEnabled = review
        p.principlesEnabled = principles
        ctx.insert(p)
        return p
    }

    @discardableResult
    private func todo(_ title: String, in p: Folder, due: Date? = nil, done: Bool = false,
                      section: String = "", order: Double = 0) -> Note {
        let n = Note(title: title, dueDate: due, folder: p)
        n.done = done
        n.projectSection = section
        n.order = order
        ctx.insert(n)
        return n
    }

    private func habit(_ title: String, in p: Folder, cadence: HabitCadence = .daily) -> Note {
        let h = Note(title: title, folder: p)
        h.itemKind = .habit
        h.cadence = cadence
        h.createdAt = days(-30)
        ctx.insert(h)
        return h
    }

    func testTodoProjectNumbersSectionsAndNextStep() {
        let p = project("搬家")
        p.sections = ["打包", "手续"]
        todo("旧箱子", in: p, done: true, section: "打包")
        todo("买胶带", in: p, section: "打包", order: 2)
        todo("约搬家公司", in: p, section: "手续", order: 1)
        todo("宽带迁移", in: p, due: days(0), section: "手续")
        todo("退押金", in: p, due: days(-2), section: "手续")
        todo("散件", in: p)

        let s = ProjectSnapshot.make(project: p, checks: [], reviews: [], now: noon)
        XCTAssertEqual(s.kind, .todos)
        XCTAssertEqual(s.todoDone, 1)
        XCTAssertEqual(s.todoTotal, 6)
        XCTAssertEqual(s.percent, 17)
        XCTAssertEqual(s.overdue, 1)
        XCTAssertEqual(s.dueToday, 1)
        XCTAssertEqual(s.unscheduled, 3)
        XCTAssertEqual(s.next, "退押金", "overdue comes first")
        XCTAssertEqual(s.segments.map(\.name), ["", "打包", "手续"])
        XCTAssertEqual(s.segments.map(\.total), [1, 2, 3])
        XCTAssertTrue(s.needsAttention)
        XCTAssertEqual(s.todayBits.first, .overdue(1))
        XCTAssertEqual(s.todayBits.last, .next("退押金"))
    }

    func testNextStepFollowsSectionOrderWithoutDates() {
        let p = project("P")
        p.sections = ["一", "二"]
        todo("二的事", in: p, section: "二", order: 0)
        todo("一的事", in: p, section: "一", order: 5)
        let s = ProjectSnapshot.make(project: p, checks: [], reviews: [], now: noon)
        XCTAssertEqual(s.next, "一的事")
        XCTAssertFalse(s.needsAttention)
        XCTAssertFalse(s.allDoneToday, "nothing asked today — not 'all done'")
        XCTAssertEqual(s.todayBits, [.unscheduled(2), .next("一的事")])
    }

    func testHabitProjectLeadsWithStreakAndStrip() {
        let p = project("健身", todos: true, habits: true)
        let run = habit("跑步", in: p)
        let stretch = habit("拉伸", in: p)
        var checks: [HabitCheck] = []
        for d in -3...0 { checks.append(HabitCheck(habitID: run.id, day: DayKey.of(days(d)), delta: 1)) }
        checks.append(HabitCheck(habitID: stretch.id, day: DayKey.of(days(-1)), delta: 1))

        let s = ProjectSnapshot.make(project: p, checks: checks, reviews: [], now: noon)
        XCTAssertEqual(s.kind, .habits, "to-dos on but empty → habits lead")
        XCTAssertEqual(s.streak, 4)
        XCTAssertEqual(s.habitCount, 2)
        XCTAssertEqual(s.habitsDoneToday, 1)
        XCTAssertEqual(s.habitsLeft, ["拉伸"])
        XCTAssertEqual(s.habitDays.count, 7)
        XCTAssertEqual(s.habitDays[5], .full, "yesterday both done")
        XCTAssertEqual(s.habitDays[6], .partial, "today one of two")
        XCTAssertEqual(s.habitDays[0], .empty)
        XCTAssertEqual(s.todayBits.first, .habitsLeft(["拉伸"]))

        checks.append(HabitCheck(habitID: stretch.id, day: DayKey.of(noon), delta: 1))
        let done = ProjectSnapshot.make(project: p, checks: checks, reviews: [], now: noon)
        XCTAssertTrue(done.allDoneToday)
        XCTAssertEqual(done.todayBits, [.allDone])
        XCTAssertFalse(done.needsAttention)
    }

    func testWeeklyHabitDoesNotNagToday() {
        let p = project("读书", todos: false, habits: true)
        let w = habit("读完一章", in: p, cadence: .weekly)
        w.weeklyTarget = 3
        let checks = [HabitCheck(habitID: w.id, day: DayKey.of(noon), delta: 1)]
        let s = ProjectSnapshot.make(project: p, checks: checks, reviews: [], now: noon)
        XCTAssertEqual(s.kind, .habits)
        XCTAssertEqual(s.habitCount, 0)
        XCTAssertEqual(s.weekly?.target, 3)
        XCTAssertFalse(s.needsAttention)
        XCTAssertEqual(s.habitDays[6], .full, "only weekly habits: a marked day is full")
    }

    func testReviewProjectScoresAndDueTime() {
        let p = project("情绪", todos: false, review: true, principles: true)
        p.reviewQuestions = [ReviewQuestion(kind: .score, title: "平静"), ReviewQuestion(kind: .check, title: "运动")]
        p.reviewReminderMinute = 21 * 60 + 30
        p.principles = ["先停三秒"]
        let score = p.reviewQuestions[0].id
        var reviews: [ReviewEntry] = []
        for (d, v) in [(-1, 4), (-3, 2)] {
            let e = ReviewEntry(projectID: p.id, day: DayKey.of(days(d)))
            e.answersJSON = ReviewAnswers(values: [score: v]).json
            reviews.append(e)
        }
        let skipped = ReviewEntry(projectID: p.id, day: DayKey.of(days(-2)))
        skipped.skipped = true
        reviews.append(skipped)

        let s = ProjectSnapshot.make(project: p, checks: [], reviews: reviews, now: noon)
        XCTAssertEqual(s.kind, .review)
        XCTAssertTrue(s.reviewHasScores)
        XCTAssertEqual(s.latestScore ?? 0, 8, accuracy: 0.001)
        XCTAssertEqual(s.reviewsWritten, 2)
        XCTAssertEqual(s.reviewDays[5] ?? 0, 0.8, accuracy: 0.001)
        XCTAssertNil(s.reviewDays[4], "a skipped day is a gap")
        XCTAssertFalse(s.reviewDueNow, "21:30 hasn't come yet at noon")
        XCTAssertFalse(s.allDoneToday)
        XCTAssertEqual(s.todayBits, [.review(minute: 21 * 60 + 30, done: false), .principle("先停三秒")])

        let late = cal.date(bySettingHour: 22, minute: 0, second: 0, of: noon)!
        XCTAssertTrue(ProjectSnapshot.make(project: p, checks: [], reviews: reviews, now: late).needsAttention)
    }

    func testPrinciplesOnlyAndEmptyProjects() {
        let quote = project("原则", todos: false, principles: true)
        quote.principles = ["慢就是快"]
        let s = ProjectSnapshot.make(project: quote, checks: [], reviews: [], now: noon)
        XCTAssertEqual(s.kind, .principles)
        XCTAssertEqual(s.todayBits, [.principle("慢就是快")])

        let empty = project("新项目")
        let e = ProjectSnapshot.make(project: empty, checks: [], reviews: [], now: noon)
        XCTAssertEqual(e.kind, .todos)
        XCTAssertEqual(e.todayBits, [.empty])
    }

    func testTodayOrderPutsOpenProjectsFirstAndSkipsArchived() {
        let calm = project("calm"); calm.position = 0
        todo("someday", in: calm)
        let busy = project("busy"); busy.position = 1
        todo("today", in: busy, due: days(0))
        let gone = project("gone"); gone.position = 2
        gone.archiveProject()

        let snaps = ProjectSnapshot.forToday(projects: [calm, busy, gone], checks: [], reviews: [], now: noon)
        XCTAssertEqual(snaps.map(\.id), [busy.id, calm.id])
    }

    func testCompletedTodayCountsAsDoneForToday() {
        let p = project("P")
        todo("finished", in: p, due: days(0), done: true)
        todo("later", in: p, due: days(3))
        let s = ProjectSnapshot.make(project: p, checks: [], reviews: [], now: noon)
        XCTAssertTrue(s.allDoneToday)
        XCTAssertEqual(s.todayBits, [.allDone])
    }
}
