import SwiftUI
import DorisCore

/// The 置顶 / 长期 controls, shared so the Mac's context menu, the iPhone's
/// swipe and long-press menu, and every editor word them the same way and
/// all write through `Note.todoGroup`.
public extension TodoGroup {
    /// Wording for the action `note.toggleTodoGroup(self)`: the "remove"
    /// form when the note already has this kind.
    @MainActor func actionTitle(for note: Note) -> String {
        let on = note.todoGroup == self
        switch self {
        case .pinned:   return on ? L("Unpin", "取消置顶") : L("Pin to top", "置顶")
        case .longTerm: return on ? L("Remove long-term", "取消长期") : L("Long-term", "长期")
        case .daily:    return title
        }
    }

    func actionSymbol(for note: Note) -> String {
        if self == .pinned { return note.todoGroup == .pinned ? "pin.slash" : "pin" }
        return symbol
    }
}

/// One of the editor's two chips over the same choice: on only for its own
/// kind, so a 长期 task doesn't also light up 置顶, and turning either off
/// leaves the task 日常 with no stray `longTerm`.
public struct TodoGroupChip: View {
    public let note: Note
    public let group: TodoGroup

    @ObservedObject private var lang = LanguageSettings.shared

    public init(note: Note, group: TodoGroup) {
        self.note = note
        self.group = group
    }

    public var body: some View {
        let on = note.todoGroup == group
        Toggle(isOn: Binding(
            get: { note.todoGroup == group },
            set: { isOn in
                note.todoGroup = isOn ? group : .daily
                note.touch()
            }
        )) {
            Label(group.title, systemImage: group.symbol)
                .font(.caption)
        }
        .toggleStyle(.button)
        .tint(group.tint)
        .help(helpText(on: on))
    }

    private func helpText(on: Bool) -> String {
        switch group {
        case .pinned:
            return on ? L("Unpin from top", "取消置顶") : L("Pin to top of list", "置顶到列表顶部")
        case .longTerm:
            return on ? L("Remove long-term", "取消长期") : L("Mark as long-term", "设为长期")
        case .daily:
            return group.title
        }
    }
}
