import XCTest
import SwiftData
@testable import DorisCore

/// The Active to-do list's three sections (置顶 / 长期 / 日常): how a note's
/// flags map to one, the sort, and what drag and Return do to the flags.
@MainActor
final class TodoGroupTests: XCTestCase {
    private var container: ModelContainer!
    private var ctx: ModelContext { container.mainContext }

    override func setUp() async throws {
        container = try ModelContainerFactory.make(useCloudKit: false, inMemory: true)
    }

    private func note(_ title: String, _ group: TodoGroup = .daily,
                      done: Bool = false, order: Double = 0) -> Note {
        let n = Note(title: title)
        n.todoGroup = group
        n.done = done
        n.order = order
        ctx.insert(n)
        return n
    }

    private func titles(_ notes: [Note]) -> [String] { notes.map(\.title) }

    func testGroupReadsAndWritesBothFlags() {
        let n = note("a")
        XCTAssertEqual(n.todoGroup, .daily)
        n.todoGroup = .longTerm
        XCTAssertTrue(n.pinned); XCTAssertTrue(n.longTerm)
        n.todoGroup = .pinned
        XCTAssertTrue(n.pinned); XCTAssertFalse(n.longTerm)
        n.todoGroup = .longTerm
        n.todoGroup = .daily
        XCTAssertFalse(n.pinned); XCTAssertFalse(n.longTerm, "no dangling long-term flag")
        // A legacy row with longTerm but not pinned is 日常.
        n.longTerm = true
        XCTAssertEqual(n.todoGroup, .daily)
    }

    func testToggleSwitchesKindOrFallsBackToDaily() {
        let n = note("a")
        n.toggleTodoGroup(.pinned)
        XCTAssertEqual(n.todoGroup, .pinned)
        n.toggleTodoGroup(.longTerm)
        XCTAssertEqual(n.todoGroup, .longTerm, "长期 on a pinned task switches kind")
        n.toggleTodoGroup(.pinned)
        XCTAssertEqual(n.todoGroup, .pinned, "置顶 on a long-term task switches kind")
        XCTAssertFalse(n.longTerm)
        n.toggleTodoGroup(.pinned)
        XCTAssertEqual(n.todoGroup, .daily)
        n.toggleTodoGroup(.longTerm)
        n.toggleTodoGroup(.longTerm)
        XCTAssertEqual(n.todoGroup, .daily)
        XCTAssertFalse(n.pinned); XCTAssertFalse(n.longTerm, "no dangling long-term flag")
        // Pinning a task that was un-long-termed doesn't bring 长期 back.
        n.toggleTodoGroup(.pinned)
        XCTAssertEqual(n.todoGroup, .pinned)
    }

    func testSortsBySectionThenDoneThenOrder() {
        let all = [
            note("d-done", .daily, done: true, order: 0),
            note("d2", .daily, order: 2),
            note("d1", .daily, order: 1),
            note("l-done", .longTerm, done: true, order: 0),
            note("l1", .longTerm, order: 5),
            note("p1", .pinned, order: 9),
        ]
        let sorted = TodoListLayout.sorted(all)
        XCTAssertEqual(titles(sorted), ["p1", "l1", "l-done", "d1", "d2", "d-done"])

        let sections = TodoListLayout.sections(of: sorted)
        XCTAssertEqual(sections.map(\.group), [.pinned, .longTerm, .daily])
        XCTAssertEqual(sections.map(\.openCount), [1, 1, 2])
        XCTAssertTrue(TodoListLayout.showsHeaders(sections))
    }

    func testDailyOnlyHasNoHeadersAndIgnoresCollapse() {
        let sorted = TodoListLayout.sorted([note("a", order: 0), note("b", order: 1)])
        let sections = TodoListLayout.sections(of: sorted)
        XCTAssertFalse(TodoListLayout.showsHeaders(sections))
        XCTAssertEqual(titles(TodoListLayout.visibleRows(sections, collapsed: [.daily])), ["a", "b"])
    }

    func testCollapsedSectionsAreSkipped() {
        let sorted = TodoListLayout.sorted([
            note("p", .pinned), note("l", .longTerm), note("d", .daily),
        ])
        let sections = TodoListLayout.sections(of: sorted)
        XCTAssertEqual(titles(TodoListLayout.visibleRows(sections, collapsed: [.longTerm])), ["p", "d"])
    }

    func testDragBeforeRowOfAnotherSectionTakesItsKind() {
        let p = note("p", .pinned, order: 0)
        let l = note("l", .longTerm, order: 1)
        let d1 = note("d1", .daily, order: 2)
        let d2 = note("d2", .daily, order: 3)
        let sorted = TodoListLayout.sorted([p, l, d1, d2])

        XCTAssertTrue(TodoListLayout.move(d2, before: p, in: sorted))
        XCTAssertEqual(d2.todoGroup, .pinned)
        XCTAssertEqual(titles(TodoListLayout.sorted([p, l, d1, d2])), ["d2", "p", "l", "d1"])

        // And back down: a long-term row dropped above a 日常 row becomes 日常.
        TodoListLayout.move(l, before: d1, in: TodoListLayout.sorted([p, l, d1, d2]))
        XCTAssertEqual(l.todoGroup, .daily)
        XCTAssertFalse(l.longTerm)
        XCTAssertEqual(titles(TodoListLayout.sorted([p, l, d1, d2])), ["d2", "p", "l", "d1"])
    }

    func testDragOntoHeaderGoesFirstInThatSection() {
        let p = note("p", .pinned, order: 0)
        let l1 = note("l1", .longTerm, order: 1)
        let l2 = note("l2", .longTerm, order: 2)
        let d = note("d", .daily, order: 3)
        TodoListLayout.move(d, toTopOf: .longTerm, in: TodoListLayout.sorted([p, l1, l2, d]))
        XCTAssertEqual(d.todoGroup, .longTerm)
        XCTAssertEqual(titles(TodoListLayout.sorted([p, l1, l2, d])), ["p", "d", "l1", "l2"])

        // Into a section with nothing in it yet.
        TodoListLayout.move(p, toTopOf: .daily, in: TodoListLayout.sorted([p, l1, l2, d]))
        XCTAssertEqual(titles(TodoListLayout.sorted([p, l1, l2, d])), ["d", "l1", "l2", "p"])
    }

    func testDropOnItselfOrUnknownChangesNothing() {
        let a = note("a", .pinned, order: 7)
        let stranger = note("x")
        XCTAssertFalse(TodoListLayout.move(a, before: a, in: [a]))
        XCTAssertFalse(TodoListLayout.move(stranger, before: a, in: [a]))
        XCTAssertEqual(a.order, 7)
        XCTAssertEqual(stranger.todoGroup, .daily)
    }

    func testNewTaskFollowsTheRowItWasCreatedFrom() {
        let p1 = note("p1", .pinned, order: 0)
        let p2 = note("p2", .pinned, order: 1)
        let l = note("l", .longTerm, order: 2)
        let d = note("d", .daily, order: 3)

        let afterP1 = note("new-p")
        TodoListLayout.insert(afterP1, after: p1, in: TodoListLayout.sorted([p1, p2, l, d]))
        XCTAssertEqual(afterP1.todoGroup, .pinned)

        let afterL = note("new-l")
        TodoListLayout.insert(afterL, after: l, in: TodoListLayout.sorted([p1, p2, l, d, afterP1]))
        XCTAssertEqual(afterL.todoGroup, .longTerm)

        let atEnd = note("new-d", .pinned)
        TodoListLayout.insert(atEnd, after: nil, in: TodoListLayout.sorted([p1, p2, l, d, afterP1, afterL]))
        XCTAssertEqual(atEnd.todoGroup, .daily)

        XCTAssertEqual(titles(TodoListLayout.sorted([p1, p2, l, d, afterP1, afterL, atEnd])),
                       ["p1", "new-p", "p2", "l", "new-l", "d", "new-d"])
    }

    func testCollapsedSetRoundTrips() {
        XCTAssertEqual(TodoGroup.decodeSet(""), [])
        XCTAssertEqual(TodoGroup.decodeSet(TodoGroup.encodeSet([.daily, .pinned])), [.pinned, .daily])
        XCTAssertEqual(TodoGroup.encodeSet([.daily, .pinned]), "pinned,daily")
        XCTAssertEqual(TodoGroup.decodeSet("longTerm,bogus"), [.longTerm])
    }
}
