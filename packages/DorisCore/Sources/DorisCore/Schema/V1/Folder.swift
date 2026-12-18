import Foundation
import DorisIPC
import SwiftData

@Model
public final class Folder {
    public var id: UUID = UUID()
    public var name: String = ""
    public var colorHex: String?
    public var position: Int = 0
    public var isPinned: Bool = false
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()

    // MARK: Project (1.15.0)
    //
    // A folder with `isProject` is a 项目: it groups to-dos (ordinary notes
    // whose `folder` is it), habits (notes with `itemKindRaw == "habit"`),
    // a daily review and a few principles. Plain folders (the CLI's
    // `--folder`) leave all of this at its defaults. See `ProjectLogic`.

    public var isProject: Bool = false
    /// Which modules are on. At least one stays on (enforced by the UI).
    public var todosEnabled: Bool = true
    public var habitsEnabled: Bool = false
    public var reviewEnabled: Bool = false
    public var principlesEnabled: Bool = false
    /// Groups inside the project, one name per line, in order.
    public var sectionsText: String = ""
    /// Principles, one per line, in order.
    public var principlesText: String = ""
    /// Show one principle a day on Today (rotating).
    public var principlesOnToday: Bool = true
    /// A daily notification with that day's principle. Off by default.
    public var principlesPush: Bool = false
    /// Review questions as JSON (`[ReviewQuestion]`).
    public var reviewQuestionsJSON: String = ""
    /// Minutes after midnight for the review reminder; -1 = no reminder.
    public var reviewReminderMinute: Int = 1290
    /// Archived projects drop off every list but keep their data.
    public var archivedAt: Date?
    /// Soft delete; the project and its items stay out of every list.
    public var deletedAt: Date?

    public var parent: Folder?

    @Relationship(deleteRule: .cascade, inverse: \Folder.parent)
    public var children: [Folder]? = []

    @Relationship(deleteRule: .nullify, inverse: \Note.folder)
    public var notes: [Note]? = []

    public init(
        id: UUID = UUID(),
        name: String,
        colorHex: String? = nil,
        position: Int = 0,
        isPinned: Bool = false,
        parent: Folder? = nil
    ) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
        self.position = position
        self.isPinned = isPinned
        self.parent = parent
        let now = Date()
        self.createdAt = now
        self.updatedAt = now
    }
}
