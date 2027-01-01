import Foundation
import SwiftData
import DorisIPC

/// Writes a `HistoryEvent` for every change to a to-do, habit or project.
///
/// It hooks SwiftData's will-save notification and compares each changed
/// object with what the store still holds, instead of relying on the many
/// buttons, menus, editors, timers and agent tools to remember to log. The
/// events go into the same save. Changes arriving from iCloud don't pass
/// through a `ModelContext` save, so another device's work isn't logged a
/// second time here.
public enum HistoryRecorder {
    /// Who is making the changes in this scope. Saves are synchronous, so
    /// wrap the change *and its save*.
    @TaskLocal public static var actor: HistoryActor = .user

    /// Edits to the same field closer together than this are one line.
    static let typingWindow: TimeInterval = 5 * 60
    /// A new task's title is often saved half-typed. Until it has rested
    /// this long, typing goes on naming the task instead of renaming it.
    static let namingWindow: TimeInterval = 60

    private final class State: @unchecked Sendable {
        let lock = NSLock()
        var token: NSObjectProtocol?
        /// The last typing-type event per subject and op, to extend.
        var typing: [String: HistoryEvent] = [:]
        /// Tasks just created in this process, still being named.
        var naming: [UUID: (event: HistoryEvent, last: Date)] = [:]
    }
    private static let state = State()

    /// Start recording, for every container in this process. Call before
    /// anything is saved; later calls do nothing.
    public static func install() {
        state.lock.lock(); defer { state.lock.unlock() }
        guard state.token == nil else { return }
        // queue nil: runs inside the save, on the saving context's thread.
        state.token = NotificationCenter.default.addObserver(
            forName: ModelContext.willSave, object: nil, queue: nil) { note in
            guard let context = note.object as? ModelContext else { return }
            record(in: context)
        }
    }

    // MARK: - Recording

    static func record(in context: ModelContext, now: Date = Date()) {
        let inserted = context.insertedModelsArray
        let changed = context.changedModelsArray
        let deleted = context.deletedModelsArray

        let newNotes = inserted.compactMap { $0 as? Note }
        let newFolders = inserted.compactMap { $0 as? Folder }.filter(\.isProject)
        let notes = changed.compactMap { $0 as? Note }
        let folders = changed.compactMap { $0 as? Folder }.filter(\.isProject)
        let goneNotes = deleted.compactMap { $0 as? Note }
        guard !(newNotes.isEmpty && newFolders.isEmpty && notes.isEmpty && folders.isEmpty && goneNotes.isEmpty),
              context.container.schema.entities.contains(where: { $0.name == "HistoryEvent" }) else { return }

        let log = Log(context: context, now: now)

        for n in newNotes {
            stamp(n, was: nil, now: now)
            log.addCreated(n.id, Snapshot(n).subject, at: n.createdAt, title: n.title)
        }
        for f in newFolders { log.addCreated(f.id, .project, at: f.createdAt, title: f.name) }

        // What the store holds right now, i.e. before this save.
        let before = ModelContext(context.container)
        before.autosaveEnabled = false

        if !notes.isEmpty || !goneNotes.isEmpty {
            let ids = (notes + goneNotes).map(\.id)
            let old = (try? before.fetch(FetchDescriptor<Note>(predicate: #Predicate { ids.contains($0.id) }))) ?? []
            let oldByID = Dictionary(old.map { ($0.id, Snapshot($0)) }, uniquingKeysWith: { a, _ in a })
            for n in notes {
                guard let was = oldByID[n.id] else { continue }
                stamp(n, was: was, now: now)
                let new = Snapshot(n)
                log.preserve(was, unlessIn: new, store: before)
                log.diff(was, new)
            }
            for n in goneNotes {
                guard let was = oldByID[n.id] else { continue }
                // A row the user opened and left blank was never a task.
                if was.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   was.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
                log.preserve(was, unlessIn: nil, store: before)
                log.add(was.id, was.subject, .purged, at: now, title: was.title)
            }
        }
        if !folders.isEmpty {
            let ids = folders.map(\.id)
            let old = (try? before.fetch(FetchDescriptor<Folder>(predicate: #Predicate { ids.contains($0.id) }))) ?? []
            let oldByID = Dictionary(old.map { ($0.id, ProjectSnapshotState($0)) }, uniquingKeysWith: { a, _ in a })
            for f in folders {
                guard let was = oldByID[f.id] else { continue }
                log.diff(was, ProjectSnapshotState(f), store: before)
            }
        }
    }

    /// The archive and done times belong to their flags: whoever sets the
    /// flag without the time gets it filled in here.
    private static func stamp(_ n: Note, was: Snapshot?, now: Date) {
        if n.archived, n.archivedAt == nil, was?.archived != true { n.archivedAt = now }
        if !n.archived, n.archivedAt != nil { n.archivedAt = nil }
        if n.done, n.completedAt == nil, was?.done != true { n.completedAt = now }
        if !n.done, n.completedAt != nil { n.completedAt = nil }
    }

    // MARK: - States compared

    struct Snapshot {
        var id: UUID, subject: HistorySubject
        var title: String, body: String
        var due: Date?
        var done: Bool, completedAt: Date?
        var archived: Bool, archivedAt: Date?
        var deletedAt: Date?
        var projectID: UUID?, section: String, place: String
        /// The project's groups, to tell a move from a renamed group.
        var groups: [String]
        var pin: String, cadence: String
        var updatedAt: Date

        init(_ n: Note) {
            id = n.id
            subject = n.isHabit ? .habit : .task
            title = n.title
            body = n.bodyMarkdown
            due = n.dueDate
            done = n.done
            completedAt = n.completedAt
            archived = n.archived
            archivedAt = n.archivedAt
            deletedAt = n.deletedAt
            place = n.project.map { $0.name + (n.projectSection.isEmpty ? "" : " / " + n.projectSection) } ?? ""
            projectID = n.project?.id
            section = n.projectSection
            groups = n.project?.sections ?? []
            pin = n.pinned ? (n.longTerm ? "longTerm" : "pinned") : ""
            cadence = n.isHabit ? "\(n.cadenceRaw)/\(n.weeklyTarget)" : ""
            updatedAt = n.updatedAt
        }
    }

    struct ProjectSnapshotState {
        var id: UUID, name: String
        var archivedAt: Date?, deletedAt: Date?
        var settings: [(key: String, value: String)]

        init(_ f: Folder) {
            id = f.id
            name = f.name
            archivedAt = f.archivedAt
            deletedAt = f.deletedAt
            settings = [
                ("modules", "\(f.todosEnabled)\(f.habitsEnabled)\(f.reviewEnabled)\(f.principlesEnabled)"),
                ("sections", f.sectionsText), ("principles", f.principlesText),
                ("questions", f.reviewQuestionsJSON), ("reminder", "\(f.reviewReminderMinute)"),
            ]
        }
    }

    // MARK: - Writing

    private struct Log {
        let context: ModelContext
        let now: Date
        let device = DeviceIdentity.currentName()

        @discardableResult
        func add(_ id: UUID, _ subject: HistorySubject, _ op: HistoryOp, at: Date, title: String,
                 from: String = "", to: String = "", actor: HistoryActor = HistoryRecorder.actor,
                 estimated: Bool = false) -> HistoryEvent {
            let event = HistoryEvent(subjectID: id, subject: subject, op: op, at: at, title: title,
                                     from: from, to: to, actor: actor,
                                     deviceName: actor.kind == .unknown ? "" : device, estimated: estimated)
            context.insert(event)
            return event
        }

        func addCreated(_ id: UUID, _ subject: HistorySubject, at: Date, title: String) {
            let event = add(id, subject, .created, at: at, title: title)
            guard HistoryRecorder.actor.kind == .user else { return }
            state.lock.lock(); defer { state.lock.unlock() }
            state.naming = state.naming.filter { now.timeIntervalSince($0.value.last) < namingWindow }
            state.naming[id] = (event, now)
        }

        func addRename(_ id: UUID, _ subject: HistorySubject, from: String, to: String) {
            // The first title is part of creating it, and so is the rest of
            // the word when a save landed in the middle of typing.
            guard !from.isEmpty else { return }
            if HistoryRecorder.actor.kind == .user, stillNaming(id, title: to) { return }
            addTyping(id, subject, .renamed, title: to, from: from, to: to)
        }

        private func stillNaming(_ id: UUID, title: String) -> Bool {
            state.lock.lock(); defer { state.lock.unlock() }
            guard let naming = state.naming[id], naming.event.modelContext === context, !naming.event.isDeleted,
                  now.timeIntervalSince(naming.last) < namingWindow else { return false }
            naming.event.title = title
            state.naming[id] = (naming.event, now)
            return true
        }

        /// Autosave runs in the middle of typing: extend the run's line
        /// instead of adding one per save.
        func addTyping(_ id: UUID, _ subject: HistorySubject, _ op: HistoryOp, title: String,
                       from: String = "", to: String = "", merge: (String, String) -> String = { $1 }) {
            let actor = HistoryRecorder.actor
            let key = id.uuidString + op.rawValue
            state.lock.lock(); defer { state.lock.unlock() }
            if let last = state.typing[key], last.modelContext === context, !last.isDeleted,
               last.actorKind == actor.kind.rawValue, last.actorName == actor.name,
               now.timeIntervalSince(last.at) < typingWindow, now >= last.at {
                last.at = now
                last.title = title
                last.newValue = merge(last.newValue, to)
                return
            }
            let event = HistoryEvent(subjectID: id, subject: subject, op: op, at: now, title: title,
                                     from: from, to: to, actor: actor, deviceName: device)
            context.insert(event)
            state.typing = state.typing.filter { now.timeIntervalSince($0.value.at) < typingWindow }
            state.typing[key] = event
        }

        /// A time stored on the task that this save clears or replaces (the
        /// completion time when it's reopened, say) and that has no event
        /// yet, because it's from before history or from an older version.
        func preserve(_ was: Snapshot, unlessIn new: Snapshot?, store: ModelContext) {
            let losing = HistoryTimeline.stamps(was).filter { old in
                guard let new else { return true }
                return !HistoryTimeline.stamps(new).contains { $0.op == old.op && $0.at == old.at }
            }
            write(losing, id: was.id, subject: was.subject, title: was.title, store: store)
        }

        func write(_ stamps: [HistoryTimeline.Stamp], id: UUID, subject: HistorySubject, title: String, store: ModelContext) {
            guard !stamps.isEmpty else { return }
            let events = (try? store.fetch(FetchDescriptor<HistoryEvent>(predicate: #Predicate { $0.subjectID == id }))) ?? []
            let items = events.compactMap(HistoryItem.init)
            for s in stamps where !HistoryTimeline.covered(s, by: items) {
                add(id, subject, s.op, at: s.at, title: title, actor: .unknown, estimated: s.estimated)
            }
        }

        func diff(_ a: Snapshot, _ b: Snapshot) {
            func put(_ op: HistoryOp, at: Date? = nil, from: String = "", to: String = "") {
                add(b.id, b.subject, op, at: at ?? now, title: b.title, from: from, to: to)
            }
            if a.title != b.title { addRename(b.id, b.subject, from: a.title, to: b.title) }
            if a.body != b.body { diffBody(a, b) }
            if a.due.map({ DayKey.of($0) }) != b.due.map({ DayKey.of($0) }) {
                put(.scheduled, from: a.due.map { DayKey.of($0) } ?? "", to: b.due.map { DayKey.of($0) } ?? "")
            }
            // Renaming or deleting a group changes its items' group name; the
            // project's own line tells about that, not one per item.
            let groupChanged = a.projectID == b.projectID && !a.section.isEmpty && !b.groups.contains(a.section)
            if a.projectID != b.projectID || (a.section != b.section && !groupChanged) {
                put(.moved, from: a.place, to: b.place)
            }
            if a.pin != b.pin { put(.pinned, from: a.pin, to: b.pin) }
            if a.cadence != b.cadence { addTyping(b.id, b.subject, .settings, title: b.title, to: "cadence") }
            if a.done != b.done { put(b.done ? .completed : .reopened, at: b.done ? b.completedAt : nil) }
            if a.archived != b.archived { put(b.archived ? .archived : .unarchived, at: b.archived ? b.archivedAt : nil) }
            switch (a.deletedAt, b.deletedAt) {
            case (nil, let at?): put(.trashed, at: at)
            case (.some, nil): put(.restored)
            // Emptying the trash backdates the stamp past the retention.
            case (let x?, let y?) where y < x: put(.emptied)
            default: break
            }
        }

        private func diffBody(_ a: Snapshot, _ b: Snapshot) {
            let old = AgentTaskBody.items(in: a.body), new = AgentTaskBody.items(in: b.body)
            // Pair items by text, in order, so a tick is told from an edit.
            var pool = Dictionary(grouping: old, by: \.text)
            for item in new {
                guard let match = pool[item.text]?.first else { continue }
                pool[item.text]?.removeFirst()
                if match.done != item.done {
                    add(b.id, b.subject, item.done ? .itemDone : .itemReopened, at: now, title: b.title, to: item.text)
                }
            }
            func text(_ body: String) -> [String] { AgentTaskBody.lines(body).filter { !$0.isBlank }.map(\.text) }
            if text(a.body) != text(b.body) { addTyping(b.id, b.subject, .edited, title: b.title) }
        }

        func diff(_ a: ProjectSnapshotState, _ b: ProjectSnapshotState, store: ModelContext) {
            var losing: [HistoryTimeline.Stamp] = []
            if let at = a.archivedAt, b.archivedAt != at { losing.append(.init(op: .archived, at: at)) }
            if let at = a.deletedAt, b.deletedAt != at { losing.append(.init(op: .trashed, at: at)) }
            write(losing, id: a.id, subject: .project, title: a.name, store: store)

            if a.name != b.name { addRename(b.id, .project, from: a.name, to: b.name) }
            let changed = zip(a.settings, b.settings).filter { $0.value != $1.value }.map(\.0.key)
            if !changed.isEmpty {
                addTyping(b.id, .project, .settings, title: b.name, to: changed.joined(separator: ","),
                          merge: { old, new in
                    var keys = old.split(separator: ",").map(String.init)
                    for k in new.split(separator: ",").map(String.init) where !keys.contains(k) { keys.append(k) }
                    return keys.joined(separator: ",")
                })
            }
            switch (a.archivedAt, b.archivedAt) {
            case (nil, let at?): add(b.id, .project, .archived, at: at, title: b.name)
            case (.some, nil): add(b.id, .project, .unarchived, at: now, title: b.name)
            default: break
            }
            switch (a.deletedAt, b.deletedAt) {
            case (nil, let at?): add(b.id, .project, .trashed, at: at, title: b.name)
            case (.some, nil): add(b.id, .project, .restored, at: now, title: b.name)
            default: break
            }
        }
    }
}
