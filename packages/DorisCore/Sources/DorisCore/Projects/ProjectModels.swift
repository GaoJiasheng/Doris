import Foundation
import SwiftData

/// One mark on a habit for one day: "did it" (+1) or "didn't / broke it"
/// (-1). Daily and weekly habits only write +1; 遇到时 habits write either;
/// 守住 habits only write -1 (a break).
///
/// Points at its habit by id rather than by relationship, so the Note
/// record type doesn't change shape. Never hard-deleted: undoing a mark
/// sets `voidedAt`, which syncs, where a CloudKit delete can race and
/// bring the row back. Two devices can mark the same day; readers treat
/// marks as a set per day (see `HabitStats`), so duplicates don't count
/// twice for daily habits.
///
/// CloudKit-backed SwiftData: every attribute optional or defaulted.
@Model
public final class HabitCheck {
    public var id: UUID = UUID()
    public var habitID: UUID = UUID()
    /// "yyyy-MM-dd" in the local calendar of the device that marked it.
    public var day: String = ""
    public var delta: Int = 1
    /// Optional one-liner ("what happened").
    public var memo: String = ""
    public var createdAt: Date = Date()
    public var voidedAt: Date?

    public init(habitID: UUID, day: String, delta: Int, memo: String = "") {
        self.id = UUID()
        self.habitID = habitID
        self.day = day
        self.delta = delta
        self.memo = memo
        self.createdAt = Date()
    }
}

/// A project's review for one day: answers to its questions plus free
/// text. One per (project, day); if two devices each create one, readers
/// take the latest `updatedAt` (see `ReviewStore`).
@Model
public final class ReviewEntry {
    public var id: UUID = UUID()
    public var projectID: UUID = UUID()
    public var day: String = ""
    /// JSON object: question id → answer (check: 1 yes / 0 no; score 1…5).
    public var answersJSON: String = ""
    public var text: String = ""
    /// The user tapped 今天跳过.
    public var skipped: Bool = false
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()
    public var deletedAt: Date?

    public init(projectID: UUID, day: String) {
        self.id = UUID()
        self.projectID = projectID
        self.day = day
        let now = Date()
        self.createdAt = now
        self.updatedAt = now
    }
}
