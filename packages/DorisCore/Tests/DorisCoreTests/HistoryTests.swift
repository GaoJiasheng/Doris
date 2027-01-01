import XCTest
import SwiftData
@testable import DorisCore

@MainActor
final class HistoryTests: XCTestCase {
    private var container: ModelContainer!
    private var ctx: ModelContext { container.mainContext }

    override func setUp() async throws {
        HistoryRecorder.install()
        container = try ModelContainerFactory.make(inMemory: true)
        ctx.autosaveEnabled = false
    }

    private func line(_ id: UUID) -> [HistoryItem] { HistoryStore.timeline(of: id, in: ctx).reversed() }
    private func ops(_ id: UUID) -> [HistoryOp] { line(id).map(\.op) }

    private func saved(_ title: String) throws -> Note {
        let n = Note(title: title)
        ctx.insert(n)
        try ctx.save()
        return n
    }

    /// A task as an older version left it: no events.
    private func legacy(_ title: String, _ set: (Note) -> Void) throws -> Note {
        let n = Note(title: title)
        set(n)
        ctx.insert(n)
        try ctx.save()
        // `archivedAt` is filled in by the recorder; put back what was set.
        let wanted = Note(title: title); set(wanted)
        for e in try ctx.fetch(FetchDescriptor<HistoryEvent>()) where e.subjectID == n.id { ctx.delete(e) }
        n.archivedAt = wanted.archivedAt
        n.updatedAt = wanted.updatedAt
        try ctx.save()
        for e in try ctx.fetch(FetchDescriptor<HistoryEvent>()) where e.subjectID == n.id { ctx.delete(e) }
        try ctx.save()
        return n
    }

    func testEveryOperationGetsALine() throws {
        let p = Folder.newProject(name: "搬家", colorHex: "#fff", position: 0)
        ctx.insert(p)
        let n = try saved("买箱子")
        n.dueDate = Date(); try ctx.save()
        n.folder = p; try ctx.save()
        n.done = true; try ctx.save()
        n.done = false; try ctx.save()
        n.archive(); try ctx.save()
        n.unarchive(); try ctx.save()
        n.trash(); try ctx.save()
        n.deleted = false; n.deletedAt = nil; try ctx.save()
        XCTAssertEqual(ops(n.id), [.created, .scheduled, .moved, .completed, .reopened, .archived, .unarchived, .trashed, .restored])
        let all = line(n.id)
        XCTAssertEqual(all[2].to, "搬家")
        XCTAssertTrue(all.allSatisfy { $0.actor == .user && !$0.device.isEmpty && !$0.estimated })
    }

    func testArchivingAlwaysNotesTheTime() throws {
        let a = try saved("a"); a.archive(); try ctx.save()
        XCTAssertNotNil(a.archivedAt)
        let first = a.archivedAt
        a.archive(); try ctx.save()
        XCTAssertEqual(a.archivedAt, first, "archiving again keeps the first time")
        // A caller that forgets the time.
        let b = try saved("b"); b.archived = true; try ctx.save()
        XCTAssertNotNil(b.archivedAt)
        b.archived = false; try ctx.save()
        XCTAssertNil(b.archivedAt)
    }

    func testTypingIsOneLine() throws {
        let n = try saved("买")
        n.title = "买牛"; try ctx.save()
        n.title = "买牛奶"; try ctx.save()
        XCTAssertEqual(ops(n.id), [.created], "still naming it")
        XCTAssertEqual(line(n.id).first?.title, "买牛奶")

        let old = try legacy("旧") { $0.updatedAt = Date(timeIntervalSinceNow: -9000) }
        // Not created in this process as far as naming goes: a fresh context.
        let other = ModelContext(container); other.autosaveEnabled = false
        let id = old.id
        let same = try XCTUnwrap(other.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.id == id })).first)
        for t in ["旧标", "旧标题", "新标题"] { same.title = t; try other.save() }
        let renames = HistoryStore.timeline(of: id, in: other).filter { $0.op == .renamed }
        XCTAssertEqual(renames.count, 1)
        XCTAssertEqual(renames.first?.from, "旧")
        XCTAssertEqual(renames.first?.to, "新标题")
    }

    func testChecklistTicksAreToldFromEdits() throws {
        let n = Note(title: "t", bodyMarkdown: "- [ ] a\n- [ ] b"); ctx.insert(n); try ctx.save()
        n.bodyMarkdown = "- [x] a\n- [ ] b"; try ctx.save()
        XCTAssertEqual(ops(n.id), [.created, .itemDone])
        XCTAssertEqual(line(n.id).last?.to, "a")
        n.bodyMarkdown = "- [x] a\n- [ ] b\n- [ ] c"; try ctx.save()
        XCTAssertEqual(ops(n.id), [.created, .itemDone, .edited])
    }

    func testOldTasksReadTheirStampsAndKeepThemWhenCleared() throws {
        let done = Date(timeIntervalSinceNow: -86_400 * 20), edited = Date(timeIntervalSinceNow: -86_400 * 10)
        let n = try legacy("old") {
            $0.done = true; $0.completedAt = done; $0.archived = true; $0.archivedAt = nil; $0.updatedAt = edited
        }
        XCTAssertEqual(Set(ops(n.id)), [.created, .completed, .archived])
        let archived = try XCTUnwrap(line(n.id).first { $0.op == .archived })
        XCTAssertTrue(archived.estimated)
        XCTAssertEqual(archived.at.timeIntervalSince(edited), 0, accuracy: 1)
        XCTAssertEqual(archived.actor, .unknown)

        // Reading writes nothing, so devices can't each add a copy.
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<HistoryEvent>()), 0)

        n.unarchive(); n.done = false; try ctx.save()
        let after = line(n.id)
        XCTAssertEqual(after.filter { $0.op == .completed }.map(\.at), [done])
        XCTAssertEqual(after.filter { $0.op == .archived }.count, 1)
        XCTAssertTrue(after.contains { $0.op == .reopened } && after.contains { $0.op == .unarchived })
    }

    func testEditingAnOldArchivedTaskKeepsItsEstimate() throws {
        let edited = Date(timeIntervalSinceNow: -86_400 * 10)
        let n = try legacy("old") { $0.archived = true; $0.updatedAt = edited }
        n.pinned = true; n.touch(); try ctx.save()
        let archived = line(n.id).filter { $0.op == .archived }
        XCTAssertEqual(archived.count, 1)
        XCTAssertEqual(archived[0].at.timeIntervalSince(edited), 0, accuracy: 1)
    }

    func testHistoryOutlivesTheTask() throws {
        let n = try saved("gone"); let id = n.id
        n.trash(); try ctx.save()
        HistoryRecorder.$actor.withValue(.system) { ctx.delete(n); try? ctx.save() }
        XCTAssertEqual(ops(id), [.created, .trashed, .purged])
        XCTAssertEqual(line(id).last?.title, "gone")
        XCTAssertEqual(line(id).last?.actor, .system)
        // A blank row that's closed again is not a deletion.
        let blank = try saved(""); let blankID = blank.id
        ctx.delete(blank); try ctx.save()
        XCTAssertEqual(ops(blankID), [])
    }

    func testProjects() throws {
        let p = Folder.newProject(name: "健身", colorHex: "#fff", position: 0)
        ctx.insert(p); try ctx.save()
        p.sections = ["A"]; try ctx.save()
        p.archiveProject(); try ctx.save()
        p.unarchiveProject(among: [p]); try ctx.save()
        XCTAssertEqual(ops(p.id), [.created, .settings, .archived, .unarchived])
    }

    func testAgentsAreNamed() throws {
        let runner = AgentToolRunner(context: ctx, allowWrites: { true })
        let n = try saved("mine")
        n.pinned = true   // the user's, not saved yet
        let bad = runner.run(tool: "update_task", arguments: #"{"id":"\#(n.id)","title":"half","due":"soon"}"#, client: "Codex")
        XCTAssertTrue(bad.result.isError)
        XCTAssertEqual(n.title, "mine", "a failed call changes nothing")
        XCTAssertTrue(n.pinned)
        let ok = runner.run(tool: "archive_task", arguments: #"{"id":"\#(n.id)"}"#, client: "Codex")
        XCTAssertFalse(ok.result.isError)
        let all = line(n.id)
        XCTAssertEqual(all.map(\.op), [.created, .pinned, .archived])
        XCTAssertEqual(all.map(\.actor), [.user, .user, .agent("Codex")])

        let list = runner.run(tool: "list_tasks", arguments: #"{"view":"archived"}"#).result.text
        XCTAssertTrue(list.contains("\"mine\"") && list.contains("\"archived\":\"20"), list)
        let history = runner.run(tool: "get_history", arguments: #"{"action":"archived","since":"today","query":"mine"}"#).result
        XCTAssertFalse(history.isError)
        XCTAssertTrue(history.text.contains("\"by\":\"Codex\"") && history.text.contains("\"total\":1"), history.text)
        XCTAssertTrue(runner.run(tool: "get_history", arguments: #"{"action":"eaten"}"#).result.isError)
    }

    func testGroups() throws {
        let p = Folder.newProject(name: "P", colorHex: nil, position: 0)
        ctx.insert(p)
        let a = Note(title: "a", folder: p), h = Note(title: "h", folder: p)
        h.itemKind = .habit
        ctx.insert(a); ctx.insert(h)
        XCTAssertTrue(p.addGroup(" 分组 A "))
        XCTAssertFalse(p.addGroup("分组 a"), "taken, whatever the case")
        try ctx.save()
        func names(_ items: [Note]) -> [String] { p.itemGroups(items, siblings: items).map(\.name) }
        XCTAssertEqual(names([a]), ["", "分组 A"], "a new group shows before anything is in it")
        XCTAssertEqual(names([h]), ["", "分组 A"])
        a.projectSection = "分组 A"; try ctx.save()
        XCTAssertEqual(names([a]), ["分组 A"])
        XCTAssertEqual(names([h]), [""], "the to-dos' group stays out of the habits")
        XCTAssertEqual(p.itemGroups([], siblings: [a]).map(\.name), ["分组 A"], "all done: the group stays")
        p.addGroup("B")
        XCTAssertFalse(p.renameGroup("分组 A", to: "b"), "renaming never merges two groups")
        XCTAssertTrue(p.renameGroup("分组 A", to: "C")); try ctx.save()
        XCTAssertEqual(a.projectSection, "C")
        p.moveGroup("C", by: 1)
        XCTAssertEqual(p.sections, ["B", "C"])
        p.deleteGroup("C"); try ctx.save()
        XCTAssertEqual(a.projectSection, "")
        // One line for the move into the group; the group's own changes are the project's.
        XCTAssertEqual(ops(a.id), [.created, .moved])
    }

    func testFilter() throws {
        let n = try saved("写周报"); n.archive(); try ctx.save()
        _ = try saved("买菜")
        let all = HistoryStore.all(in: ctx)
        XCTAssertEqual(HistoryTimeline.filter(all, text: "周报").count, 2)
        XCTAssertEqual(HistoryTimeline.filter(all, since: Date(timeIntervalSinceNow: 60)).count, 0)
    }
}
