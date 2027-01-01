import Foundation
import SwiftData

/// A line of history as shown: a stored `HistoryEvent`, or one read from
/// the times tasks, habit marks and reviews carry themselves.
public struct HistoryItem: Identifiable, Equatable, Sendable {
    public var id: String
    public var subjectID: UUID
    public var subject: HistorySubject
    public var op: HistoryOp
    public var at: Date
    public var title: String
    public var from: String = ""
    public var to: String = ""
    public var actor: HistoryActor = .unknown
    public var device: String = ""
    public var estimated: Bool = false

    init(subjectID: UUID, subject: HistorySubject, op: HistoryOp, at: Date, title: String,
         from: String = "", to: String = "", estimated: Bool = false) {
        self.id = "\(subjectID.uuidString)-\(op.rawValue)-\(at.timeIntervalSince1970)"
        self.subjectID = subjectID
        self.subject = subject
        self.op = op
        self.at = at
        self.title = title
        self.from = from
        self.to = to
        self.estimated = estimated
    }

    /// nil for an operation this version doesn't know.
    public init?(_ e: HistoryEvent) {
        guard let op = HistoryOp(rawValue: e.op) else { return nil }
        self.init(subjectID: e.subjectID, subject: HistorySubject(rawValue: e.subjectKind) ?? .task,
                  op: op, at: e.at, title: e.title, from: e.oldValue, to: e.newValue, estimated: e.estimated)
        id = e.id.uuidString
        actor = HistoryActor(HistoryActor.Kind(rawValue: e.actorKind) ?? .unknown, name: e.actorName)
        device = e.deviceName
    }
}

/// Puts stored events and the times from before history into one timeline.
///
/// Older tasks get no events written for them: what can be known is on the
/// task already, and reading it here means several devices can't each write
/// their own copy. `HistoryRecorder` saves such a time as an event only
/// when it's about to be cleared.
public enum HistoryTimeline {
    struct Stamp: Equatable {
        var op: HistoryOp
        var at: Date
        var estimated = false
    }

    /// Stamps and events of the same operation this close are the same one.
    static let sameMoment: TimeInterval = 2

    static func stamps(_ n: HistoryRecorder.Snapshot) -> [Stamp] {
        // `created` isn't here: it can't be cleared, only lost with the task.
        var out: [Stamp] = []
        if n.done, let at = n.completedAt { out.append(Stamp(op: .completed, at: at)) }
        if n.archived {
            // Archiving from the iPhone or the Mac's editor didn't note the
            // time before 1.16; the last change is the closest there is.
            out.append(n.archivedAt.map { Stamp(op: .archived, at: $0) }
                ?? Stamp(op: .archived, at: n.updatedAt, estimated: true))
        }
        if let at = n.deletedAt { out.append(Stamp(op: .trashed, at: at)) }
        return out
    }

    /// Whether the stored items already tell about `s`.
    static func covered(_ s: Stamp, by items: [HistoryItem]) -> Bool {
        if items.contains(where: { $0.op == s.op && abs($0.at.timeIntervalSince(s.at)) < sameMoment }) { return true }
        // A guess, or a backdated trash stamp, adds nothing once the real
        // event is there.
        let undo: HistoryOp
        switch s.op {
        case .created: return items.contains { $0.op == .created }
        case .trashed: undo = .restored
        case .archived where s.estimated: undo = .unarchived
        default: return false
        }
        return items.filter { $0.op == s.op || $0.op == undo }.max { $0.at < $1.at }?.op == s.op
    }

    /// Everything, newest first.
    public static func items(events: [HistoryEvent], notes: [Note], projects: [Folder],
                             checks: [HabitCheck] = [], reviews: [ReviewEntry] = []) -> [HistoryItem] {
        let stored = tidy(events.compactMap(HistoryItem.init))
        let bySubject = Dictionary(grouping: stored, by: \.subjectID)
        var out = stored
        var titles: [UUID: String] = [:]

        for n in notes {
            let state = HistoryRecorder.Snapshot(n)
            titles[n.id] = n.title
            for s in [Stamp(op: .created, at: n.createdAt)] + stamps(state)
            where !covered(s, by: bySubject[n.id] ?? []) {
                out.append(HistoryItem(subjectID: n.id, subject: state.subject, op: s.op, at: s.at,
                                       title: n.title, estimated: s.estimated))
            }
        }
        for p in projects where p.isProject {
            titles[p.id] = p.name
            var all = [Stamp(op: .created, at: p.createdAt)]
            if let at = p.archivedAt { all.append(Stamp(op: .archived, at: at)) }
            if let at = p.deletedAt { all.append(Stamp(op: .trashed, at: at)) }
            for s in all where !covered(s, by: bySubject[p.id] ?? []) {
                out.append(HistoryItem(subjectID: p.id, subject: .project, op: s.op, at: s.at, title: p.name))
            }
        }
        // Titles of what's gone: the last one its history knows.
        for (id, list) in bySubject where titles[id]?.isEmpty ?? true {
            titles[id] = list.filter { !$0.title.isEmpty }.max { $0.at < $1.at }?.title
        }
        for c in checks {
            let title = titles[c.habitID] ?? ""
            out.append(HistoryItem(subjectID: c.habitID, subject: .habit, op: c.delta > 0 ? .habitDone : .habitMissed,
                                   at: c.createdAt, title: title, to: c.memo))
            if let at = c.voidedAt {
                out.append(HistoryItem(subjectID: c.habitID, subject: .habit, op: .habitUndone, at: at, title: title))
            }
        }
        for r in reviews where r.deletedAt == nil {
            out.append(HistoryItem(subjectID: r.projectID, subject: .project, op: r.skipped ? .reviewSkipped : .reviewed,
                                   at: r.createdAt, title: titles[r.projectID] ?? "", to: r.day))
        }
        for i in out.indices where out[i].title.isEmpty { out[i].title = titles[out[i].subjectID] ?? "" }
        // Rows opened and left blank have no name anywhere and no task.
        let alive = Set(notes.map(\.id)).union(projects.map(\.id))
        out.removeAll { $0.title.isEmpty && !alive.contains($0.subjectID) }
        return out.sorted { $0.at != $1.at ? $0.at > $1.at : $0.id > $1.id }
    }

    /// Every device purges the trash on its own, and two can do the same
    /// thing before they've synced: show it once.
    private static func tidy(_ items: [HistoryItem]) -> [HistoryItem] {
        var seen: [String: Date] = [:]
        var out: [HistoryItem] = []
        for i in items.sorted(by: { $0.at < $1.at }) {
            let once = i.op == .purged || i.op == .created
            let key = "\(i.subjectID)|\(i.op.rawValue)|\(once ? "" : i.from + "|" + i.to)"
            if let last = seen[key], once || i.at.timeIntervalSince(last) < sameMoment { continue }
            seen[key] = i.at
            out.append(i)
        }
        return out
    }

    /// The lines matching every word of `text` (in the title or the values)
    /// within the time range.
    public static func filter(_ items: [HistoryItem], text: String = "", since: Date? = nil,
                              until: Date? = nil) -> [HistoryItem] {
        let words = Self.words(text)
        return items.filter { i in
            if let since, i.at < since { return false }
            if let until, i.at >= until { return false }
            return words.allSatisfy { w in
                [i.title, i.from, i.to].contains { $0.localizedCaseInsensitiveContains(w) }
            }
        }
    }

    public static func words(_ text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).map(String.init)
    }
}

/// Reads timelines from the store.
public enum HistoryStore {
    /// One subject's history, newest first — also when the task is gone.
    public static func timeline(of id: UUID, in context: ModelContext) -> [HistoryItem] {
        HistoryTimeline.items(
            events: fetch(#Predicate<HistoryEvent> { $0.subjectID == id }, context),
            notes: fetch(#Predicate<Note> { $0.id == id }, context),
            projects: fetch(#Predicate<Folder> { $0.id == id }, context),
            checks: fetch(#Predicate<HabitCheck> { $0.habitID == id }, context),
            reviews: fetch(#Predicate<ReviewEntry> { $0.projectID == id }, context))
    }

    /// Everything, newest first.
    public static func all(in context: ModelContext) -> [HistoryItem] {
        HistoryTimeline.items(
            events: fetch(#Predicate<HistoryEvent> { _ in true }, context),
            notes: fetch(#Predicate<Note> { _ in true }, context),
            projects: fetch(#Predicate<Folder> { $0.isProject }, context),
            checks: fetch(#Predicate<HabitCheck> { _ in true }, context),
            reviews: fetch(#Predicate<ReviewEntry> { _ in true }, context))
    }

    private static func fetch<T: PersistentModel>(_ predicate: Predicate<T>, _ context: ModelContext) -> [T] {
        (try? context.fetch(FetchDescriptor<T>(predicate: predicate))) ?? []
    }
}
