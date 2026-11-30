import Foundation

/// Which part of the Active to-do list a task sits in. Derived from the
/// two stored flags rather than stored itself, so the CloudKit schema stays
/// as it is: `pinned && !longTerm` is 置顶, `pinned && longTerm` is 长期,
/// anything not pinned is 日常.
public enum TodoGroup: String, CaseIterable, Sendable {
    case pinned
    case longTerm
    case daily

    /// Top-to-bottom position of the section in the list.
    public var rank: Int {
        switch self {
        case .pinned:   return 0
        case .longTerm: return 1
        case .daily:    return 2
        }
    }

    /// Collapsed sections, as stored in one `@AppStorage` string so the
    /// main window and the popup share the same key.
    public static func decodeSet(_ raw: String) -> Set<TodoGroup> {
        Set(raw.split(separator: ",").compactMap { TodoGroup(rawValue: String($0)) })
    }

    public static func encodeSet(_ groups: Set<TodoGroup>) -> String {
        allCases.filter(groups.contains).map(\.rawValue).joined(separator: ",")
    }
}

extension Note {
    /// The note's section. Setting it writes both flags, so a note is never
    /// left long-term without being pinned. Doesn't stamp `updatedAt`; the
    /// caller does, once per user action.
    public var todoGroup: TodoGroup {
        get {
            guard pinned else { return .daily }
            return longTerm ? .longTerm : .pinned
        }
        set {
            pinned = newValue != .daily
            longTerm = newValue == .longTerm
        }
    }

    /// The 置顶 / 长期 actions (menu, swipe, row pin): picking the kind the
    /// note already has sends it back to 日常; picking the other switches
    /// to it. One rule for every device so a swipe on the iPhone does what
    /// the Mac's menu does. Doesn't stamp `updatedAt`, like `todoGroup`.
    public func toggleTodoGroup(_ group: TodoGroup) {
        todoGroup = todoGroup == group ? .daily : group
    }
}

/// One non-empty section of the Active list.
public struct TodoSection: Identifiable {
    public let group: TodoGroup
    public let notes: [Note]
    public var id: TodoGroup { group }
    /// What the header counts: the tasks still to do.
    public var openCount: Int { notes.filter { !$0.done }.count }
}

/// The Active to-do list's ordering, sections and reordering, shared by the
/// Mac main window and the notch popup. Pure over `[Note]`; callers save.
public enum TodoListLayout {
    /// Section first (置顶 → 长期 → 日常), then not-done before done, then
    /// the manual `order`, then creation time for legacy rows at order 0.
    public static func sorted(_ notes: [Note]) -> [Note] {
        notes.sorted { lhs, rhs in
            let lg = lhs.todoGroup.rank, rg = rhs.todoGroup.rank
            if lg != rg                 { return lg < rg }
            if lhs.done != rhs.done     { return !lhs.done && rhs.done }
            if lhs.order != rhs.order   { return lhs.order < rhs.order }
            return lhs.createdAt < rhs.createdAt
        }
    }

    /// Splits an already-sorted list into its non-empty sections.
    public static func sections(of sorted: [Note]) -> [TodoSection] {
        TodoGroup.allCases.compactMap { g in
            let rows = sorted.filter { $0.todoGroup == g }
            return rows.isEmpty ? nil : TodoSection(group: g, notes: rows)
        }
    }

    /// Headers only earn their space when there is something besides 日常;
    /// a plain list of day-to-day tasks looks the way it always did.
    public static func showsHeaders(_ sections: [TodoSection]) -> Bool {
        sections.contains { $0.group != .daily }
    }

    /// The rows actually on screen, top to bottom: collapsed sections are
    /// skipped. Without headers nothing can be collapsed (there'd be no way
    /// to expand it again), so a stored 日常 collapse is ignored then.
    public static func visibleRows(_ sections: [TodoSection],
                                   collapsed: Set<TodoGroup>) -> [Note] {
        let hidden = showsHeaders(sections) ? collapsed : []
        return sections.filter { !hidden.contains($0.group) }.flatMap(\.notes)
    }

    /// Drop `dragged` right before `target`, taking on the target's section.
    /// Returns false (and changes nothing) when either isn't in `sorted`.
    @discardableResult
    public static func move(_ dragged: Note, before target: Note, in sorted: [Note]) -> Bool {
        guard dragged.id != target.id,
              sorted.contains(where: { $0.id == dragged.id }),
              sorted.contains(where: { $0.id == target.id }) else { return false }
        var seq = sorted.filter { $0.id != dragged.id }
        let idx = seq.firstIndex(where: { $0.id == target.id }) ?? 0
        dragged.todoGroup = target.todoGroup
        seq.insert(dragged, at: idx)
        renumber(seq)
        return true
    }

    /// Drop `dragged` on a section header: it joins that section, first in it.
    @discardableResult
    public static func move(_ dragged: Note, toTopOf group: TodoGroup, in sorted: [Note]) -> Bool {
        guard sorted.contains(where: { $0.id == dragged.id }) else { return false }
        var seq = sorted.filter { $0.id != dragged.id }
        dragged.todoGroup = group
        seq.insert(dragged, at: startIndex(of: group, in: seq))
        renumber(seq)
        return true
    }

    /// Place a freshly created note right below `previous`, in its section
    /// (Return on a row), or at the end of 日常 when `previous` is nil (the
    /// add button). The note doesn't need to be in `sorted` yet.
    public static func insert(_ new: Note, after previous: Note?, in sorted: [Note]) {
        var seq = sorted.filter { $0.id != new.id }
        if let previous, let pIdx = seq.firstIndex(where: { $0.id == previous.id }) {
            new.todoGroup = previous.todoGroup
            seq.insert(new, at: pIdx + 1)
        } else {
            new.todoGroup = .daily
            seq.append(new)
        }
        renumber(seq)
    }

    /// Where a section begins in a sorted sequence (or would, if empty).
    private static func startIndex(of group: TodoGroup, in seq: [Note]) -> Int {
        seq.firstIndex(where: { $0.todoGroup.rank >= group.rank }) ?? seq.count
    }

    /// Renumbering the whole sequence (rather than averaging neighbours)
    /// sidesteps legacy rows that all share order 0.
    private static func renumber(_ seq: [Note]) {
        for (i, n) in seq.enumerated() { n.order = Double(i) }
    }
}
