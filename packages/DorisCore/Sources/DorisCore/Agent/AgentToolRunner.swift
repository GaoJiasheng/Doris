import Foundation
import SwiftData
import DorisIPC

/// Agent access settings, shared with the Settings UI through UserDefaults
/// so DorisCore doesn't depend on it.
public enum AgentSettings {
    /// Whether agents may change tasks, or only read them. On by default.
    public static let allowWritesKey = "doris.agent.allowWrites"
    /// Whether registering an agent also writes a short "use Doris for
    /// to-dos" note into its CLAUDE.md / AGENTS.md. Off by default.
    public static let writeHintsKey = "doris.agent.writeHints"

    public static var allowWrites: Bool {
        UserDefaults.standard.object(forKey: allowWritesKey) as? Bool ?? true
    }

    public static var writeHints: Bool {
        UserDefaults.standard.object(forKey: writeHintsKey) as? Bool ?? false
    }
}

/// Something an agent changed — for the banner, and for the app's own
/// follow-ups (due-date reminders).
public struct AgentChange: Sendable, Equatable {
    public enum Kind: Sendable { case created, updated, completed, reopened, archived }
    public let kind: Kind
    public let noteID: UUID
    public let title: String
    public let dueDate: Date?
    public let done: Bool
    /// A project rather than a task (`noteID` is then the project's id).
    public var isProject: Bool = false
}

public struct AgentToolOutcome {
    public var result: IPCAgentResult
    public var changes: [AgentChange] = []

    static func error(_ text: String) -> AgentToolOutcome {
        AgentToolOutcome(result: IPCAgentResult(text: text, isError: true))
    }
}

/// Carries out agents' tool calls (see `AgentTool`) against the store.
///
/// Every answer is compact JSON that starts from today's date in the
/// user's time zone — agents often don't know it, and need it for "today"
/// and "tomorrow". Errors say how to fix the call, not just that it failed.
/// Nothing here deletes: the strongest thing an agent can do is archive,
/// which the user can undo.
@MainActor
public final class AgentToolRunner {
    private let context: ModelContext
    private let allowWrites: () -> Bool
    private let clock: () -> Date
    private let calendar: Calendar

    /// Within this window, creating a task whose title matches a task just
    /// created returns that task instead — a client retrying a call it
    /// thought had failed shouldn't leave duplicates.
    static let duplicateWindow: TimeInterval = 10 * 60

    public init(context: ModelContext,
                allowWrites: @escaping () -> Bool = { AgentSettings.allowWrites },
                clock: @escaping () -> Date = Date.init,
                calendar: Calendar = .current) {
        self.context = context
        self.allowWrites = allowWrites
        self.clock = clock
        self.calendar = calendar
    }

    /// `client` is the agent's name, for the history.
    public func run(tool name: String, arguments json: String, client: String = "Agent") -> AgentToolOutcome {
        guard let tool = AgentTool(rawValue: name) else {
            let names = AgentTool.allCases.map(\.rawValue).joined(separator: ", ")
            return .error("Unknown tool \"\(name)\". Doris has: \(names).")
        }
        if tool.writes && !allowWrites() {
            return .error("Doris is set to let agents read tasks but not change them. "
                + "The user can allow changes in Doris → Settings → Agents (MCP).")
        }
        // The context is the one the user edits in: save their changes as
        // theirs before making the agent's.
        if tool.writes && context.hasChanges { try? context.save() }
        return HistoryRecorder.$actor.withValue(.agent(client)) {
            perform(tool, json)
        }
    }

    private func perform(_ tool: AgentTool, _ json: String) -> AgentToolOutcome {
        do {
            let args = try Args(json)
            let now = clock()
            switch tool {
            case .listTasks: return try listTasks(args, now: now)
            case .getTask: return try getTask(args, now: now)
            case .createTask: return try createTask(args, now: now)
            case .updateTask: return try updateTask(args, now: now)
            case .checkItem: return try checkItem(args, now: now)
            case .completeTask: return try completeTask(args, now: now)
            case .archiveTask: return try archiveTask(args, now: now)
            case .listProjects: return try listProjects(args, now: now)
            case .createProject: return try createProject(args, now: now)
            case .getHistory: return try getHistory(args, now: now)
            }
        } catch let error as AgentToolError {
            return .error(error.message)
        } catch {
            return .error("Doris couldn't do that: \(error.localizedDescription)")
        }
    }

    // MARK: - Tools

    private func listTasks(_ args: Args, now: Date) throws -> AgentToolOutcome {
        let view = try args.string("view")?.lowercased() ?? "open"
        let views = ["today", "upcoming", "open", "done", "archived", "all"]
        guard views.contains(view) else {
            throw AgentToolError("`view` must be one of \(views.joined(separator: ", ")) (got \"\(view)\").")
        }
        let limit = min(max(try args.int("limit") ?? 30, 1), 100)
        let query = try args.string("query")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        let project = try args.string("project").map { try findProject($0, includeArchived: true) }
        // A project's own list includes its undated to-dos, which the
        // ordinary lists leave out.
        var notes = try view == "archived"
            ? archivedNotes().filter { project == nil || $0.project?.id == project?.id }
            : project.map { $0.todos } ?? liveNotes()
        switch view {
        case "today":
            notes = notes.filter { !$0.isCompleted && ($0.isOverdue(now: now, calendar: calendar)
                || $0.isDueToday(now: now, calendar: calendar) || ($0.pinned && !$0.longTerm)) }
            notes.sort { todayRank($0, now) < todayRank($1, now) }
        case "upcoming":
            notes = notes.filter { !$0.isCompleted && $0.isDueAfterToday(now: now, calendar: calendar) }
            notes.sort { ($0.dueDate ?? .distantFuture) < ($1.dueDate ?? .distantFuture) }
        case "done":
            notes = notes.filter(\.isCompleted)
            notes.sort { ($0.completedAt ?? $0.updatedAt) > ($1.completedAt ?? $1.updatedAt) }
        case "archived":
            notes.sort { ($0.archivedAt ?? $0.updatedAt) > ($1.archivedAt ?? $1.updatedAt) }
        case "open":
            notes = notes.filter { !$0.isCompleted }
            notes.sort(by: openOrder)
        default:
            notes.sort(by: openOrder)
        }
        if !query.isEmpty {
            // Every word must appear somewhere — "健身房 深蹲" finds the gym
            // task whose title has one word and an item the other.
            let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
            notes = notes.filter { note in
                let haystack = ([note.title, AgentTaskBody.notes(in: note.bodyMarkdown)]
                    + AgentTaskBody.items(in: note.bodyMarkdown).map(\.text)).joined(separator: "\n")
                return words.allSatisfy { haystack.localizedCaseInsensitiveContains($0) }
            }
        }
        var out: [String: Any] = [
            "today": todayLine(now),
            "view": view,
            "total": notes.count,
            "tasks": notes.prefix(limit).map { summary($0, now: now) },
        ]
        if !query.isEmpty { out["query"] = query }
        if let project { out["project"] = project.name }
        if notes.count > limit {
            out["more"] = "\(notes.count - limit) more not shown — narrow with `query` or raise `limit`."
        }
        return reply(out)
    }

    private func getTask(_ args: Args, now: Date) throws -> AgentToolOutcome {
        let note = try findNote(try args.requiredString("id"))
        var task = full(note, now: now)
        let history = HistoryStore.timeline(of: note.id, in: context)
        task["history"] = history.prefix(20).map { line($0, withTask: false) }
        if history.count > 20 { task["history_more"] = "\(history.count - 20) earlier — see get_history with this id." }
        return reply(["today": todayLine(now), "task": task])
    }

    private func createTask(_ args: Args, now: Date) throws -> AgentToolOutcome {
        let title = try args.requiredString("title").trimmingCharacters(in: .whitespacesAndNewlines)
        guard title.count <= 300 else { throw AgentToolError("`title` is too long — keep it under 300 characters and put detail in `notes`.") }
        let notesText = try args.string("notes")
        let items = (try args.strings("items") ?? []).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard items.count <= 100 else { throw AgentToolError("At most 100 `items` per task.") }
        let due = try args.string("due").flatMap { try parseDue($0, now: now, allowNone: false) }
        let pinned = try args.bool("pinned") ?? false
        let project = try args.string("project").map { try findProject($0, includeArchived: false) }
        let section = try args.string("section")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !section.isEmpty && project == nil {
            throw AgentToolError("`section` needs `project` — sections belong to a project.")
        }

        // A retry of a call that actually went through.
        let key = title.lowercased()
        if let recent = try liveNotes().first(where: {
            !$0.isCompleted && $0.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == key
                && now.timeIntervalSince($0.createdAt) < Self.duplicateWindow
        }) {
            return reply([
                "today": todayLine(now),
                "task": full(recent, now: now),
                "note": "A task with this title was created moments ago, so Doris returned it instead of adding a duplicate. Use update_task to change it.",
            ])
        }

        let note = Note(title: title,
                        bodyMarkdown: AgentTaskBody.compose(notes: notesText, items: items),
                        isChecklist: !items.isEmpty,
                        pinned: pinned,
                        dueDate: due)
        context.insert(note)
        var remarks: [String] = []
        if let project {
            remarks += place(note, in: project, section: section)
        }
        try context.save()
        var out: [String: Any] = ["today": todayLine(now), "created": full(note, now: now)]
        if !remarks.isEmpty { out["note"] = remarks.joined(separator: " ") }
        var outcome = reply(out)
        outcome.changes = [change(.created, note)]
        return outcome
    }

    /// Files a to-do under a project (and a section of it), switching the
    /// project's to-do module on and adding the section if need be.
    /// Returns what the agent should be told.
    private func place(_ note: Note, in project: Folder, section: String) -> [String] {
        var remarks: [String] = []
        note.folder = project
        note.itemKindRaw = ProjectItemKind.todo.rawValue
        if !project.todosEnabled {
            project.todosEnabled = true
            remarks.append("The project's to-do module was off; Doris switched it on.")
        }
        if !section.isEmpty {
            if let existing = project.sections.first(where: { $0.caseInsensitiveCompare(section) == .orderedSame }) {
                note.projectSection = existing
            } else {
                project.sections = project.sections + [section]
                note.projectSection = section
                remarks.append("Added the section \"\(section)\" to the project.")
            }
        }
        project.updatedAt = Date()
        if note.dueDate == nil {
            remarks.append("It has no due day, so it stays inside the project and isn't on the user's to-do list yet; give it a `due` to put it there.")
        }
        return remarks
    }

    private func updateTask(_ args: Args, now: Date) throws -> AgentToolOutcome {
        let note = try findNote(try args.requiredString("id"))
        // Read and check everything before changing anything, so a call with
        // one bad argument doesn't leave the task half-changed.
        let title = try args.string("title")?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let title, title.isEmpty { throw AgentToolError("`title` can't be empty.") }
        let more = try args.string("append_notes")
        let items = (try args.strings("add_items") ?? []).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let due = args.has("due") && !args.isNull("due")
            ? try parseDue(try args.requiredString("due"), now: now, allowNone: true) : nil
        let pinned = try args.bool("pinned")
        let section = try args.string("section")?.trimmingCharacters(in: .whitespacesAndNewlines)
        let projectArg = try args.string("project")?.trimmingCharacters(in: .whitespacesAndNewlines)
        let leavesProject = projectArg?.lowercased() == "none"
        let target = try projectArg.flatMap { leavesProject ? nil : try findProject($0, includeArchived: false) }
        if projectArg == nil, section != nil, note.project == nil {
            throw AgentToolError("This task isn't in a project, so it has no sections. Pass `project` too.")
        }
        var touched = false

        if let title {
            note.title = title
            touched = true
        }
        if let more, !more.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            note.bodyMarkdown = AgentTaskBody.appending(notes: more, to: note.bodyMarkdown)
            touched = true
        }
        if !items.isEmpty {
            note.bodyMarkdown = AgentTaskBody.appending(items: items, to: note.bodyMarkdown)
            note.isChecklist = true
            // Same rule as the checklist editor: an open step reopens a done task.
            if note.done { note.done = false; note.completedAt = nil }
            touched = true
        }
        if args.has("due") {
            note.dueDate = due
            touched = true
        }
        if let pinned {
            note.pinned = pinned
            note.longTerm = false
            touched = true
        }
        var remarks: [String] = []
        if leavesProject {
            note.folder = nil
            note.projectSection = ""
            touched = true
        } else if let target {
            // The old project's group means nothing in a new one.
            if note.project?.id != target.id { note.projectSection = "" }
            remarks += place(note, in: target, section: section ?? "")
            touched = true
        } else if let section, let project = note.project {
            if section.isEmpty { note.projectSection = "" } else { remarks += place(note, in: project, section: section) }
            touched = true
        }
        guard touched else {
            throw AgentToolError("Nothing to change — pass at least one of title, append_notes, add_items, due, pinned, project, section.")
        }
        note.touch()
        try context.save()
        var updated: [String: Any] = ["today": todayLine(now), "updated": full(note, now: now)]
        if !remarks.isEmpty { updated["note"] = remarks.joined(separator: " ") }
        var outcome = reply(updated)
        outcome.changes = [change(.updated, note)]
        return outcome
    }

    private func checkItem(_ args: Args, now: Date) throws -> AgentToolOutcome {
        let note = try findNote(try args.requiredString("id"))
        guard let number = try args.int("item") else { throw AgentToolError("`item` is required: the item's number from get_task.") }
        let done = try args.bool("done") ?? true
        let items = AgentTaskBody.items(in: note.bodyMarkdown)
        guard !items.isEmpty else {
            throw AgentToolError("This task has no checklist items. Add some with update_task's `add_items`.")
        }
        guard let body = AgentTaskBody.setting(item: number, done: done, in: note.bodyMarkdown) else {
            throw AgentToolError("This task has \(items.count) item\(items.count == 1 ? "" : "s"); `item` must be 1–\(items.count) (got \(number)).")
        }
        note.bodyMarkdown = body
        // Same rule as the checklist editor: ticking the last open item
        // completes the task, unticking one reopens it.
        let allDone = AgentTaskBody.items(in: body).allSatisfy(\.done)
        var kind = AgentChange.Kind.updated
        if allDone && !note.done {
            note.done = true
            note.completedAt = now
            kind = .completed
        } else if !allDone && note.done {
            note.done = false
            note.completedAt = nil
        }
        note.touch()
        try context.save()
        var out: [String: Any] = ["today": todayLine(now), "task": full(note, now: now)]
        if kind == .completed { out["note"] = "That was the last open item, so the task is now done." }
        var outcome = reply(out)
        outcome.changes = [change(kind, note)]
        return outcome
    }

    private func completeTask(_ args: Args, now: Date) throws -> AgentToolOutcome {
        let note = try findNote(try args.requiredString("id"))
        let done = try args.bool("done") ?? true
        // Completing it again keeps the time it was first done.
        if done != note.done || (done && note.completedAt == nil) { note.completedAt = done ? now : nil }
        note.done = done
        note.touch()
        try context.save()
        var outcome = reply(["today": todayLine(now), "task": full(note, now: now)])
        outcome.changes = [change(done ? .completed : .reopened, note)]
        return outcome
    }

    private func archiveTask(_ args: Args, now: Date) throws -> AgentToolOutcome {
        let note = try findNote(try args.requiredString("id"))
        if !note.archived || note.archivedAt == nil { note.archivedAt = now }
        note.archived = true
        note.touch()
        try context.save()
        var outcome = reply([
            "today": todayLine(now),
            "archived": summary(note, now: now),
            "note": "Archived, not deleted: the user can restore it in Doris (Settings → Archived).",
        ])
        outcome.changes = [change(.archived, note)]
        return outcome
    }

    // MARK: - History

    private func getHistory(_ args: Args, now: Date) throws -> AgentToolOutcome {
        let limit = min(max(try args.int("limit") ?? 50, 1), 200)
        let since = try args.string("since").flatMap { try parseDue($0, now: now, allowNone: false, field: "since") }
        // `until` names a day and includes it.
        let until = try args.string("until").flatMap { try parseDue($0, now: now, allowNone: false, field: "until") }
            .flatMap { calendar.date(byAdding: .day, value: 1, to: $0) }
        let action = try args.string("action")?.lowercased()
        if let action, HistoryOp(rawValue: action) == nil {
            throw AgentToolError("Unknown `action` \"\(action)\". Use created, renamed, edited, scheduled, completed, reopened, moved, archived, unarchived, trashed, restored or purged.")
        }
        var items = HistoryStore.all(in: context)
        if let raw = try args.string("id") {
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard text.count >= 6 else { throw AgentToolError("`id` needs at least its first 6 characters.") }
            items = items.filter { $0.subjectID.uuidString.hasPrefix(text) }
            guard !items.isEmpty else { throw AgentToolError("Nothing in the history has the id \"\(raw)\". Search by title with `query` instead.") }
            guard Set(items.map(\.subjectID)).count == 1 else { throw AgentToolError("More than one id starts with \"\(raw)\"; pass the full id.") }
        }
        if let action { items = items.filter { $0.op.rawValue == action } }
        items = HistoryTimeline.filter(items, text: try args.string("query") ?? "", since: since, until: until)
        var out: [String: Any] = [
            "today": todayLine(now),
            "total": items.count,
            "history": items.prefix(limit).map { line($0, withTask: true) },
        ]
        if items.count > limit {
            out["more"] = "\(items.count - limit) older not shown — narrow with `query`, `since` / `until` or `action`, or raise `limit`."
        }
        return reply(out)
    }

    private func line(_ i: HistoryItem, withTask: Bool) -> [String: Any] {
        var d: [String: Any] = ["at": format(i.at, "yyyy-MM-dd HH:mm:ss"), "action": i.op.rawValue]
        if withTask {
            d["id"] = i.subjectID.uuidString
            d["title"] = i.title
            if i.subject != .task { d["kind"] = i.subject.rawValue }
        }
        if !i.from.isEmpty { d["from"] = i.from }
        if !i.to.isEmpty { d["to"] = i.to }
        switch i.actor.kind {
        case .user: d["by"] = "user"
        case .agent: d["by"] = i.actor.name
        case .system: d["by"] = "Doris"
        case .unknown: break
        }
        if !i.device.isEmpty { d["device"] = i.device }
        if i.estimated { d["estimated"] = true }
        return d
    }

    // MARK: - Projects

    private static let moduleNames = ["todos", "habits", "review", "principles"]

    private func listProjects(_ args: Args, now: Date) throws -> AgentToolOutcome {
        let includeArchived = try args.bool("include_archived") ?? false
        let projects = try allProjects().filter { includeArchived || $0.archivedAt == nil }
        return reply([
            "today": todayLine(now),
            "total": projects.count,
            "projects": projects.map { projectSummary($0) },
        ])
    }

    private func createProject(_ args: Args, now: Date) throws -> AgentToolOutcome {
        let name = try args.requiredString("name").trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.count <= 100 else { throw AgentToolError("`name` is too long — keep it under 100 characters.") }
        var modules = Set((try args.strings("modules") ?? ["todos"]).map { $0.trimmingCharacters(in: .whitespaces).lowercased() })
        if let bad = modules.first(where: { !Self.moduleNames.contains($0) }) {
            throw AgentToolError("Unknown module \"\(bad)\". `modules` can hold \(Self.moduleNames.joined(separator: ", ")).")
        }
        let sections = (try args.strings("sections") ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let principles = (try args.strings("principles") ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if !principles.isEmpty { modules.insert("principles") }
        if modules.isEmpty { modules = ["todos"] }

        let existing = try allProjects()
        if let same = existing.first(where: { $0.isLiveProject && $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            return reply([
                "today": todayLine(now),
                "project": projectSummary(same),
                "note": "A project with this name already exists, so Doris returned it instead of adding another.",
            ])
        }
        let folders = try context.fetch(FetchDescriptor<Folder>())
        let position = (folders.map(\.position).max() ?? -1) + 1
        let colors = ProjectPalette.colors
        let project = Folder.newProject(name: name, colorHex: colors[existing.count % colors.count], position: position)
        project.todosEnabled = modules.contains("todos")
        project.habitsEnabled = modules.contains("habits")
        project.reviewEnabled = modules.contains("review")
        project.principlesEnabled = modules.contains("principles")
        if project.reviewEnabled { project.reviewQuestions = Folder.defaultReviewQuestions }
        project.sections = sections
        project.principles = principles
        context.insert(project)
        try context.save()
        var outcome = reply(["today": todayLine(now), "created": projectSummary(project)])
        outcome.changes = [AgentChange(kind: .created, noteID: project.id, title: project.name,
                                       dueDate: nil, done: false, isProject: true)]
        return outcome
    }

    private func projectSummary(_ p: Folder) -> [String: Any] {
        var modules: [String] = []
        if p.todosEnabled { modules.append("todos") }
        if p.habitsEnabled { modules.append("habits") }
        if p.reviewEnabled { modules.append("review") }
        if p.principlesEnabled { modules.append("principles") }
        let todos = p.todos
        var d: [String: Any] = [
            "id": p.id.uuidString,
            "name": p.name,
            "modules": modules,
            "open_todos": todos.filter { !$0.isCompleted }.count,
            "undated_todos": todos.filter { !$0.isCompleted && $0.dueDate == nil }.count,
        ]
        if !p.sections.isEmpty { d["sections"] = p.sections }
        if p.habitsEnabled { d["habits"] = p.habits.map(\.title) }
        if p.principlesEnabled && !p.principles.isEmpty { d["principles"] = p.principles }
        d["created"] = timeString(p.createdAt)
        if let at = p.archivedAt { d["archived"] = timeString(at) }
        return d
    }

    private func allProjects() throws -> [Folder] {
        try context.fetch(FetchDescriptor<Folder>(predicate: #Predicate { $0.isProject },
                                                  sortBy: [SortDescriptor(\.position)]))
            .filter { $0.deletedAt == nil }
    }

    /// By id, a unique id prefix (6+ characters), the exact name, or a
    /// name that only one project contains.
    private func findProject(_ raw: String, includeArchived: Bool) throws -> Folder {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let projects = try allProjects().filter { includeArchived || $0.archivedAt == nil }
        if let id = UUID(uuidString: text), let p = projects.first(where: { $0.id == id }) { return p }
        if text.count >= 6 {
            let hits = projects.filter { $0.id.uuidString.lowercased().hasPrefix(text.lowercased()) }
            if hits.count == 1 { return hits[0] }
        }
        if let p = projects.first(where: { $0.name.caseInsensitiveCompare(text) == .orderedSame }) { return p }
        let partial = projects.filter { $0.name.localizedCaseInsensitiveContains(text) }
        if partial.count == 1 { return partial[0] }
        let names = projects.map { "\"\($0.name)\"" }.joined(separator: ", ")
        if partial.count > 1 {
            throw AgentToolError("More than one project matches \"\(text)\": \(partial.map { "\"\($0.name)\"" }.joined(separator: ", ")). Pass the full name or id.")
        }
        throw AgentToolError(projects.isEmpty
            ? "There are no projects yet. Create one with create_project."
            : "No project called \"\(text)\". The user's projects: \(names). Use list_projects for ids.")
    }

    // MARK: - Lookup

    /// Notes on the user's lists: not trashed, not archived, and listed as
    /// tasks (no habits, no undated project to-dos — those stay private to
    /// their project).
    private func liveNotes() throws -> [Note] {
        try context.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.deletedAt == nil && !$0.archived }))
            .listedAsTasks()
    }

    /// Archived to-dos, wherever they belong. Habits aren't tasks.
    private func archivedNotes() throws -> [Note] {
        try context.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.deletedAt == nil && $0.archived }))
            .filter { !$0.isHabit }
    }

    /// By full id, or by a unique prefix of at least 6 characters. Habits
    /// aren't tasks, and these tools don't change them.
    private func findNote(_ raw: String) throws -> Note {
        let note = try findAnyNote(raw)
        if note.isHabit {
            throw AgentToolError("\"\(note.title)\" is a habit in a project, not a task; these tools don't change habits.")
        }
        return note
    }

    private func findAnyNote(_ raw: String) throws -> Note {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = UUID(uuidString: text) {
            var fd = FetchDescriptor<Note>(predicate: #Predicate { $0.id == id && $0.deletedAt == nil })
            fd.fetchLimit = 1
            if let note = try context.fetch(fd).first { return note }
        } else if text.count >= 6 {
            let prefix = text.lowercased()
            let all = try context.fetch(FetchDescriptor<Note>(predicate: #Predicate { $0.deletedAt == nil }))
            let matches = all.filter { $0.id.uuidString.lowercased().hasPrefix(prefix) }
            if matches.count == 1 { return matches[0] }
            if matches.count > 1 { throw AgentToolError("More than one task starts with \"\(text)\"; pass the full id.") }
        }
        throw AgentToolError("No task with id \"\(text)\". Use list_tasks to find its id.")
    }

    // MARK: - Output

    private func summary(_ note: Note, now: Date) -> [String: Any] {
        var d: [String: Any] = ["id": note.id.uuidString, "title": note.title]
        if let due = note.dueDate {
            d["due"] = dayString(due)
            if note.isOverdue(now: now, calendar: calendar) { d["overdue"] = true }
            else if note.isDueToday(now: now, calendar: calendar) && !note.isCompleted { d["due_today"] = true }
        }
        if note.pinned { d[note.longTerm ? "long_term" : "pinned"] = true }
        if note.isCompleted { d["done"] = true }
        if note.archived {
            d["archived"] = timeString(note.archivedAt ?? note.updatedAt)
            if note.archivedAt == nil { d["archived_estimated"] = true }
        }
        let items = AgentTaskBody.items(in: note.bodyMarkdown)
        if !items.isEmpty { d["checklist"] = "\(items.filter(\.done).count)/\(items.count)" }
        if let p = note.project {
            d["project"] = p.name
            if !note.projectSection.isEmpty { d["section"] = note.projectSection }
            if note.dueDate == nil { d["in_todo_list"] = false }
        }
        return d
    }

    private func full(_ note: Note, now: Date) -> [String: Any] {
        var d = summary(note, now: now)
        let notes = AgentTaskBody.notes(in: note.bodyMarkdown)
        if !notes.isEmpty { d["notes"] = notes }
        let items = AgentTaskBody.items(in: note.bodyMarkdown)
        if !items.isEmpty {
            d["items"] = items.map { ["n": $0.number, "done": $0.done, "text": $0.text] as [String: Any] }
        }
        d["created"] = timeString(note.createdAt)
        d["updated"] = timeString(note.updatedAt)
        if let c = note.completedAt, note.done { d["completed"] = timeString(c) }
        return d
    }

    private func reply(_ object: [String: Any]) -> AgentToolOutcome {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8)
        return AgentToolOutcome(result: IPCAgentResult(text: String(decoding: data, as: UTF8.self)))
    }

    private func change(_ kind: AgentChange.Kind, _ note: Note) -> AgentChange {
        AgentChange(kind: kind, noteID: note.id, title: note.title, dueDate: note.dueDate, done: note.isCompleted)
    }

    // MARK: - Ordering

    /// Today's list: overdue first (oldest first), then due today, then pinned.
    private func todayRank(_ note: Note, _ now: Date) -> (Int, Date, Double) {
        if note.isOverdue(now: now, calendar: calendar) { return (0, note.dueDate ?? now, 0) }
        if note.isDueToday(now: now, calendar: calendar) { return (1, note.dueDate ?? now, 0) }
        return (2, .distantFuture, note.order)
    }

    /// Dated tasks by date, then pinned, then most recently changed.
    private func openOrder(_ a: Note, _ b: Note) -> Bool {
        switch (a.dueDate, b.dueDate) {
        case let (x?, y?) where x != y: return x < y
        case (_?, nil): return true
        case (nil, _?): return false
        default: break
        }
        if a.pinned != b.pinned { return a.pinned }
        return a.updatedAt > b.updatedAt
    }

    // MARK: - Dates

    private func parseDue(_ raw: String, now: Date, allowNone: Bool, field: String = "due") throws -> Date? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let today = calendar.startOfDay(for: now)
        switch text {
        case "today": return today
        case "tomorrow": return calendar.date(byAdding: .day, value: 1, to: today)
        case "none", "":
            if allowNone { return nil }
        default:
            // YYYY-MM-DD, also taken from the front of a full timestamp.
            let day = String(text.prefix(10))
            let parts = day.split(separator: "-").compactMap { Int($0) }
            if day.count == 10, parts.count == 3,
               let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
               calendar.component(.day, from: date) == parts[2] {
                return calendar.startOfDay(for: date)
            }
        }
        throw AgentToolError("`\(field)` must be YYYY-MM-DD, today or tomorrow\(allowNone ? ", or none to clear it" : "") (got \"\(raw)\").")
    }

    private func todayLine(_ now: Date) -> String {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd (EEEE)"
        return "\(f.string(from: now)) \(calendar.timeZone.identifier)"
    }

    private func dayString(_ date: Date) -> String { format(date, "yyyy-MM-dd") }
    private func timeString(_ date: Date) -> String { format(date, "yyyy-MM-dd HH:mm") }

    private func format(_ date: Date, _ pattern: String) -> String {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = pattern
        return f.string(from: date)
    }
}

struct AgentToolError: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

/// A tool call's arguments, with type checks that explain themselves.
/// Lenient where it's harmless: "true" for true, "3" for 3, a single
/// string where a list is expected.
struct Args {
    private let values: [String: Any]

    init(_ json: String) throws {
        let trimmed = json.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { values = [:]; return }
        guard let object = try? JSONSerialization.jsonObject(with: Data(trimmed.utf8)),
              let dict = object as? [String: Any] else {
            throw AgentToolError("Arguments must be a JSON object.")
        }
        values = dict
    }

    func has(_ key: String) -> Bool { values[key] != nil }
    func isNull(_ key: String) -> Bool { values[key] is NSNull }

    func string(_ key: String) throws -> String? {
        guard let v = values[key], !(v is NSNull) else { return nil }
        if let s = v as? String { return s }
        throw AgentToolError("`\(key)` must be a string.")
    }

    func requiredString(_ key: String) throws -> String {
        guard let s = try string(key), !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AgentToolError("`\(key)` is required.")
        }
        return s
    }

    func bool(_ key: String) throws -> Bool? {
        guard let v = values[key], !(v is NSNull) else { return nil }
        if let n = v as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue }
        if let s = v as? String {
            switch s.lowercased() {
            case "true", "yes", "1": return true
            case "false", "no", "0": return false
            default: break
            }
        }
        throw AgentToolError("`\(key)` must be true or false.")
    }

    func int(_ key: String) throws -> Int? {
        guard let v = values[key], !(v is NSNull) else { return nil }
        if let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() { return n.intValue }
        if let s = v as? String, let i = Int(s.trimmingCharacters(in: .whitespaces)) { return i }
        throw AgentToolError("`\(key)` must be a number.")
    }

    func strings(_ key: String) throws -> [String]? {
        guard let v = values[key], !(v is NSNull) else { return nil }
        if let a = v as? [Any] {
            return try a.map {
                guard let s = $0 as? String else { throw AgentToolError("`\(key)` must be a list of strings.") }
                return s
            }
        }
        if let s = v as? String { return [s] }
        throw AgentToolError("`\(key)` must be a list of strings.")
    }
}
