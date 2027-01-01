import Foundation
import SwiftData

/// What was done to a to-do, habit or project.
public enum HistoryOp: String, CaseIterable, Sendable {
    case created, renamed, edited, scheduled, completed, reopened
    case itemDone, itemReopened
    case archived, unarchived, moved, pinned, settings
    case trashed, restored
    /// 清空回收站: gone from the trash at the next purge.
    case emptied
    /// Permanently deleted — only its history is left.
    case purged
    // Never stored: read from `HabitCheck` / `ReviewEntry`, which keep
    // their own times.
    case habitDone, habitMissed, habitUndone, reviewed, reviewSkipped
}

public enum HistorySubject: String, Sendable { case task, habit, project }

/// One operation, kept for good — also after the task itself is gone.
///
/// Written by `HistoryRecorder` as part of the save that makes the change,
/// so there is no change without its line and no line without its change.
/// Append-only, with one exception: a run of typing stays one line whose
/// time and new value move along with it (see `HistoryRecorder`).
///
/// Points at its subject by id, like `HabitCheck`, so no existing record
/// type changes shape. CloudKit-backed: every attribute is defaulted.
@Model
public final class HistoryEvent {
    public var id: UUID = UUID()
    public var subjectID: UUID = UUID()
    /// `HistorySubject`.
    public var subjectKind: String = ""
    /// `HistoryOp`.
    public var op: String = ""
    public var at: Date = Date()
    /// The subject's title at the time.
    public var title: String = ""
    /// What changed, when the operation has a before / after: titles, day
    /// keys ("2027-01-01"), "project / section", a checklist item's text.
    public var oldValue: String = ""
    public var newValue: String = ""
    /// `HistoryActor.Kind`.
    public var actorKind: String = ""
    /// The agent's name.
    public var actorName: String = ""
    public var deviceName: String = ""
    /// The time is a best guess (the original was never written down).
    public var estimated: Bool = false

    public init(subjectID: UUID, subject: HistorySubject, op: HistoryOp, at: Date, title: String,
                from: String = "", to: String = "", actor: HistoryActor, deviceName: String,
                estimated: Bool = false) {
        self.id = UUID()
        self.subjectID = subjectID
        self.subjectKind = subject.rawValue
        self.op = op.rawValue
        self.at = at
        self.title = title
        self.oldValue = from
        self.newValue = to
        self.actorKind = actor.kind.rawValue
        self.actorName = actor.name
        self.deviceName = deviceName
        self.estimated = estimated
    }
}

/// Who did it.
public struct HistoryActor: Equatable, Sendable {
    public enum Kind: String, Sendable {
        case user
        case agent
        /// Doris itself: the 30-day trash purge, repairs.
        case system
        /// Nobody was noted: the line comes from a time stored on the task
        /// (from before history, or from a device on an older version).
        case unknown = ""
    }
    public var kind: Kind
    public var name: String

    public init(_ kind: Kind, name: String = "") { self.kind = kind; self.name = name }

    public static let user = HistoryActor(.user)
    public static let system = HistoryActor(.system)
    public static let unknown = HistoryActor(.unknown)
    public static func agent(_ name: String) -> HistoryActor { HistoryActor(.agent, name: name) }
}
