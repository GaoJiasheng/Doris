import Foundation

/// A project's groups (分组), shared by its to-dos and habits. They're names
/// on the project (`sections`); an item points at its group by name, so
/// renaming and deleting carry the items along — always go through here.
extension Folder {
    public struct ItemGroup: Identifiable {
        /// "" for items in no group.
        public let name: String
        public let items: [Note]
        public var id: String { name }
    }

    /// `items` split for display: no group first, then every group that
    /// belongs in this module. A group still unused anywhere shows too,
    /// empty — a new one must be somewhere to be filled — while one that
    /// only the other module uses stays out of this one.
    /// - Parameter siblings: all live items of the module, including those
    ///   not in `items` (the done ones), so finishing a group's last to-do
    ///   doesn't make the group vanish.
    public func itemGroups(_ items: [Note], siblings: [Note]) -> [ItemGroup] {
        let names = sections
        let known = Set(names)
        let here = Set(siblings.map(\.projectSection)).union(items.map(\.projectSection))
        let anywhere = Set(liveItems.map(\.projectSection)).union(here)
        var out: [ItemGroup] = []
        let loose = items.filter { !known.contains($0.projectSection) }
        if !loose.isEmpty { out.append(ItemGroup(name: "", items: loose)) }
        for name in names where here.contains(name) || !anywhere.contains(name) {
            out.append(ItemGroup(name: name, items: items.filter { $0.projectSection == name }))
        }
        return out
    }

    /// The group an item is really in ("" when its group is gone).
    public func groupName(of note: Note) -> String {
        sections.contains(note.projectSection) ? note.projectSection : ""
    }

    public static func cleanGroupName(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Whether `raw` can be a group's name here: not blank, not taken.
    public func canUseGroupName(_ raw: String, renaming old: String? = nil) -> Bool {
        let name = Self.cleanGroupName(raw)
        return !name.isEmpty && !sections.contains { $0 != old && $0.caseInsensitiveCompare(name) == .orderedSame }
    }

    @discardableResult
    public func addGroup(_ raw: String) -> Bool {
        guard canUseGroupName(raw) else { return false }
        sections = sections + [Self.cleanGroupName(raw)]
        updatedAt = Date()
        return true
    }

    @discardableResult
    public func renameGroup(_ old: String, to raw: String) -> Bool {
        let name = Self.cleanGroupName(raw)
        var list = sections
        guard let i = list.firstIndex(of: old), name != old, canUseGroupName(raw, renaming: old) else { return false }
        list[i] = name
        sections = list
        // Archived items too: they come back to the group they left.
        for n in notes ?? [] where n.projectSection == old { n.projectSection = name }
        updatedAt = Date()
        return true
    }

    /// Its items stay in the project, in no group.
    public func deleteGroup(_ name: String) {
        sections = sections.filter { $0 != name }
        for n in notes ?? [] where n.projectSection == name { n.projectSection = "" }
        updatedAt = Date()
    }

    public func moveGroup(_ name: String, by offset: Int) {
        var list = sections
        guard let i = list.firstIndex(of: name), list.indices.contains(i + offset) else { return }
        list.swapAt(i, i + offset)
        sections = list
        updatedAt = Date()
    }
}
