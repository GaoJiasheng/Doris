import SwiftUI
import DorisCore

public extension Notification.Name {
    /// Posted (object = the project's `UUID`) when a project tag on a task
    /// row is clicked. The Mac main window observes it and opens that
    /// project in its 项目 tab.
    static let dorisProjectTagTapped = Notification.Name("doris.projectTagTapped")
}

/// Colours for projects (项目): the project's own `colorHex`, falling back
/// to the palette's violet.
public enum ProjectTint {
    public static let violet = Color(red: 0.706, green: 0.627, blue: 1.0)   // #B4A0FF
    public static let orange = Color(red: 1.0, green: 0.702, blue: 0.420)   // #FFB36B

    public static func color(hex: String?) -> Color {
        hex.flatMap(Color.init(hex:)) ?? violet
    }

    public static func color(for project: Folder) -> Color {
        color(hex: project.colorHex)
    }
}

/// The small project tag a dated project to-do carries in the ordinary
/// to-do surfaces: the project's colour dot + its name. Clicking it opens
/// the project (posts `.dorisProjectTagTapped` unless the host passes its
/// own action).
public struct ProjectTagChip: View {
    private let project: Folder
    private let action: (() -> Void)?

    public init(project: Folder, action: (() -> Void)? = nil) {
        self.project = project
        self.action = action
    }

    public var body: some View {
        let tint = ProjectTint.color(for: project)
        Button {
            if let action { action() } else {
                NotificationCenter.default.post(name: .dorisProjectTagTapped, object: project.id)
            }
        } label: {
            HStack(spacing: 4) {
                Circle().fill(tint).frame(width: 6, height: 6)
                Text(project.name.isEmpty ? L("Project", "项目") : project.name)
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(tint.opacity(0.10)))
            .overlay(Capsule().stroke(tint.opacity(0.45), lineWidth: 0.6))
            .fixedSize()
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(L("Open project", "打开项目"))
    }
}
