import XCTest
import SwiftData
@testable import DorisCore

/// The sync cycle's purge empties the trash and nothing else. It used to
/// also hard-delete archived notes 30 days after their last edit, which
/// silently wiped users' archives.
@MainActor
final class TrashPurgeTests: XCTestCase {
    private let day: TimeInterval = 86_400

    /// Defaults of its own, so the one-time trash repair's "done" flag
    /// never depends on what earlier runs left on this machine.
    private func defaults(repairDone: Bool) -> UserDefaults {
        let d = UserDefaults(suiteName: "TrashPurgeTests-\(UUID().uuidString)")!
        d.set(repairDone, forKey: TrashRepair.doneKey)
        return d
    }

    func testPurgesOnlyTrashPastRetention() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let ctx = container.mainContext
        let now = Date()
        func note(_ title: String, archived: Bool = false, trashedDaysAgo: Double? = nil, age days: Double) -> Note {
            let n = Note(title: title)
            n.archived = archived
            n.updatedAt = now.addingTimeInterval(-days * day)
            if let t = trashedDaysAgo {
                n.deleted = true
                n.deletedAt = now.addingTimeInterval(-t * day)
            }
            ctx.insert(n)
            return n
        }
        _ = note("archived a year ago", archived: true, age: 365)
        _ = note("archived yesterday", archived: true, age: 1)
        _ = note("active, untouched for months", age: 120)
        _ = note("trashed 31 days ago", trashedDaysAgo: 31, age: 31)
        _ = note("archived, then trashed 40 days ago", archived: true, trashedDaysAgo: 40, age: 40)
        _ = note("trashed 2 days ago", trashedDaysAgo: 2, age: 2)
        _ = note("trashed an hour ago", trashedDaysAgo: 1.0 / 24, age: 1.0 / 24)
        try ctx.save()

        SyncTimer.purgeTombstones(context: ctx, now: now, defaults: defaults(repairDone: true))

        let left = Set(try ctx.fetch(FetchDescriptor<Note>()).map(\.title))
        XCTAssertEqual(left, ["archived a year ago", "archived yesterday", "active, untouched for months",
                              "trashed 2 days ago", "trashed an hour ago"])
    }

    /// The first purge after the update must not delete what the old trash
    /// bug left behind: the repair runs first and gives it a fresh window.
    func testFirstPurgeRepairsBeforeDeleting() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let ctx = container.mainContext
        let now = Date()
        let long = now.addingTimeInterval(-200 * day)

        let untouched = Note(title: "trashed long ago, came back, untouched")
        untouched.deletedAt = long
        untouched.updatedAt = long
        let used = Note(title: "trashed long ago, came back, edited since")
        used.deletedAt = long
        used.updatedAt = long.addingTimeInterval(50 * day)
        let flagOnly = Note(title: "old flag, no stamp")
        flagOnly.deleted = true
        flagOnly.updatedAt = long
        [untouched, used, flagOnly].forEach(ctx.insert)
        try ctx.save()

        let d = defaults(repairDone: false)
        SyncTimer.purgeTombstones(context: ctx, now: now, defaults: d)

        XCTAssertEqual(try ctx.fetch(FetchDescriptor<Note>()).count, 3, "nothing is deleted by the first purge")
        XCTAssertTrue(untouched.isTrashed)
        XCTAssertEqual(untouched.deletedAt, now)
        XCTAssertFalse(used.isTrashed, "a note used since stays out of the trash")
        XCTAssertTrue(flagOnly.isTrashed)

        // 31 days on, the two still in the trash go; the one in use stays.
        SyncTimer.purgeTombstones(context: ctx, now: now.addingTimeInterval(31 * day), defaults: d)
        XCTAssertEqual(try ctx.fetch(FetchDescriptor<Note>()).map(\.title), ["trashed long ago, came back, edited since"])
    }
}
