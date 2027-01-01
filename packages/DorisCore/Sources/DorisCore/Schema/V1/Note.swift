import Foundation
import DorisIPC
import SwiftData

@Model
public final class Note {
    public var id: UUID = UUID()
    public var title: String = ""
    public var bodyMarkdown: String = ""
    public var isChecklist: Bool = false
    public var pinned: Bool = false
    /// Sub-flag of `pinned`: when a pinned note also has `longTerm`,
    /// it lives in the "长期 / Long-term" bucket of the Today pinned
    /// area instead of the regular "置顶 / Pinned" bucket. Both are
    /// pinned (so every existing `pinned` filter / "pinned first" sort
    /// still applies); this only splits how they're grouped + labeled.
    /// A non-pinned note is never long-term.
    public var longTerm: Bool = false
    public var archived: Bool = false
    /// Top-level "task done" state. Each Note IS a TODO item — the
    /// list view shows a checkbox per row; tick it to mark this whole
    /// note complete. Independent of any in-body checklist items
    /// (those live in `bodyMarkdown` as `- [x]` markers).
    public var done: Bool = false
    /// Timestamp when `done` flipped from false → true. Cleared back to
    /// `nil` when `done` flips back to false. Used by the future
    /// "archive yesterday's completed tasks" automation.
    public var completedAt: Date?
    /// Timestamp when `archived` flipped from false → true. Cleared
    /// back to `nil` on un-archive. Lets the archived view sort by
    /// "most recently archived first" (more useful than `updatedAt`
    /// for digging through old tasks).
    public var archivedAt: Date?
    /// Legacy soft-delete flag. **Don't read it — use `isTrashed`, or
    /// `deletedAt != nil` in a predicate.** The name collides with
    /// `NSManagedObject.isDeleted` (KVC key `deleted`). Read in Swift it
    /// is that — `false` as soon as the note is saved or fetched — and
    /// CloudKit mirroring always uploads `false`: a trashed note came back
    /// after the next save and never left the other devices. Only a
    /// `#Predicate` sees the stored value. Still written alongside
    /// `deletedAt` for older clients.
    public var deleted: Bool = false
    /// When the note went into the trash; nil when it isn't there. This is
    /// the trash state (it syncs; see `deleted`). Set on trash, cleared on
    /// restore. Also sorts the Trash view newest-first.
    public var deletedAt: Date?
    /// Manual sort key for drag-and-drop reordering. Lower value =
    /// higher in the list within the same pinned/done group. Default 0
    /// for legacy rows (they fall back to `createdAt` ordering via the
    /// secondary sort). Stored as Double so we can sandwich a new
    /// note between two existing rows by averaging their orders
    /// without renumbering everything.
    public var order: Double = 0
    public var colorHex: String?
    /// Due date for calendar/Today view. nil = no due date.
    /// Added in SchemaV2; existing notes get nil via lightweight migration.
    public var dueDate: Date?
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()

    /// The project this note belongs to, when `folder?.isProject`.
    public var folder: Folder?
    /// "" = a one-off to-do (every note before 1.15.0); "habit" = a habit,
    /// checked per day and never done. See `ProjectLogic`.
    public var itemKindRaw: String = ""
    /// For habits: daily | weekly | whenever | keep.
    public var cadenceRaw: String = ""
    /// For weekly habits: how many times a week.
    public var weeklyTarget: Int = 1
    /// Group name inside the project ("" = none).
    public var projectSection: String = ""
    public var tags: [Tag]? = []
    public var promotedFrom: Message?

    @Relationship(deleteRule: .cascade, inverse: \ChecklistItem.note)
    public var checklistItems: [ChecklistItem]? = []

    @Relationship(deleteRule: .cascade, inverse: \Attachment.note)
    public var attachments: [Attachment]? = []

    public init(
        id: UUID = UUID(),
        title: String = "",
        bodyMarkdown: String = "",
        isChecklist: Bool = false,
        pinned: Bool = false,
        archived: Bool = false,
        colorHex: String? = nil,
        dueDate: Date? = nil,
        folder: Folder? = nil
    ) {
        self.id = id
        self.title = title
        self.bodyMarkdown = bodyMarkdown
        self.isChecklist = isChecklist
        self.pinned = pinned
        self.archived = archived
        self.colorHex = colorHex
        self.dueDate = dueDate
        self.folder = folder
        let now = Date()
        self.createdAt = now
        self.updatedAt = now
    }

    // MARK: - Helpers

    /// In the trash (see `deletedAt`).
    public var isTrashed: Bool { deletedAt != nil }

    /// Stamps `updatedAt` to now. Use this instead of setting `updatedAt`
    /// directly — single chokepoint for all "note was modified" signals,
    /// important for CloudKit merge-conflict disambiguation.
    public func touch() {
        updatedAt = Date()
    }

    /// Archive: take the note off the active lists and keep it, indefinitely.
    /// Stamps updatedAt so the flag syncs. Not a delete — for that, move
    /// it to the trash (`deletedAt`; SyncTimer purges it after 30 days).
    public func archive() {
        let now = Date()
        if !archived || archivedAt == nil { archivedAt = now }
        archived = true
        updatedAt = now
    }

    /// Back from the archive to the active lists.
    public func unarchive() {
        archived = false
        archivedAt = nil
        touch()
    }

    /// Back out of the trash, to where it was.
    public func untrash() {
        deleted = false
        deletedAt = nil
        touch()
    }

    /// Move to the trash. Writes the legacy flag too (see `deleted`).
    public func trash() {
        let now = Date()
        deleted = true
        deletedAt = now
        updatedAt = now
    }

    /// Single source of truth for checklist progress, derived live from
    /// `bodyMarkdown`. The `checklistItems` relationship above is legacy
    /// and is not written by any current editor — the editor stores task
    /// state inline as `- [ ]` / `- [x]` lines in the markdown body
    /// (see `DorisUI.ChecklistEditorView`). Returns nil when the note
    /// isn't a checklist or has no checkbox lines.
    public var checklistProgress: (done: Int, total: Int)? {
        guard isChecklist else { return nil }
        var done = 0
        var total = 0
        for raw in bodyMarkdown.components(separatedBy: "\n") {
            if raw.hasPrefix("- [ ]") {
                total += 1
            } else if raw.hasPrefix("- [x]") || raw.hasPrefix("- [X]") {
                total += 1
                done += 1
            }
        }
        return total > 0 ? (done, total) : nil
    }

    /// Whether the task is done — the one flag every surface keys its
    /// completed look and "hide past-done" filters off.
    ///
    /// Sub-items and the task are separate states. Ticking the last item is
    /// an *action* that also marks the task done (the checklist editor, the
    /// focus timer and agents all do it), but the task's state is `done`
    /// alone. This used to also count "every item ticked" as done, which made
    /// a fully-ticked checklist impossible to reopen: the Done toggle went
    /// off while every card kept showing it completed.
    public var isCompleted: Bool { done }

    /// True when the note has a due date that's strictly before today
    /// (start-of-day in the user's calendar) AND it isn't completed.
    /// "Overdue" = "should have been done by now but isn't". Drives
    /// the calendar's red overdue section.
    public func isOverdue(now: Date = Date(),
                          calendar: Calendar = .current) -> Bool {
        guard let due = dueDate else { return false }
        let today = calendar.startOfDay(for: now)
        let dueDay = calendar.startOfDay(for: due)
        return dueDay < today && !isCompleted
    }

    /// True when the note's due date is strictly before today AND it's
    /// already completed. These are the rows the calendar views hide
    /// by default — past, settled, no-longer-actionable.
    public func isPastAndCompleted(now: Date = Date(),
                                   calendar: Calendar = .current) -> Bool {
        guard let due = dueDate else { return false }
        let today = calendar.startOfDay(for: now)
        let dueDay = calendar.startOfDay(for: due)
        return dueDay < today && isCompleted
    }

    /// True when the due date falls on today, completed or not. The "今日"
    /// glance surfaces (macOS desktop card, iOS widget) drop the date label
    /// on these rows — the card's title already says which day it is.
    public func isDueToday(now: Date = Date(),
                           calendar: Calendar = .current) -> Bool {
        guard let due = dueDate else { return false }
        return calendar.isDate(due, inSameDayAs: now)
    }

    /// True when the due date is on a day after today. The "今日" glance
    /// surfaces fold these under a collapsed "之后" row rather than listing
    /// next week beside what is due now.
    public func isDueAfterToday(now: Date = Date(),
                                calendar: Calendar = .current) -> Bool {
        guard let due = dueDate else { return false }
        return calendar.startOfDay(for: due) > calendar.startOfDay(for: now)
    }
}
