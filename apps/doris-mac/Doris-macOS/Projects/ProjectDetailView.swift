import SwiftUI
import SwiftData
import DorisCore
import DorisUI

/// One project, as the right side of the 项目 tab: title + module chips +
/// 新建 / 项目设置 on top; 待办 and 习惯 in the main column; 原则 and 复盘
/// in a rail on the right (stacked under the main column when the window
/// is narrow). Only the modules that are switched on appear.
///
/// Opening a to-do, a habit or the settings replaces the whole pane, the
/// way opening a task does in the 待办 tab.
struct ProjectDetailView: View {
    @Bindable var project: Folder
    @ObservedObject private var lang = LanguageSettings.shared
    @Environment(\.modelContext) private var ctx

    enum Page: Equatable {
        case main
        case todo(Note)
        case habit(Note)
        case settings
    }
    @State private var page: Page = .main
    @State private var adding = false
    @State private var roomy = false

    var body: some View {
        Group {
            switch page {
            case .main:
                main
            case .todo(let n):
                InlineNoteEditor(note: n) { page = .main }
                    .id(n.id)
            case .habit(let h):
                HabitDetailView(habit: h) { page = .main }
                    .id(h.id)
            case .settings:
                ProjectSettingsView(project: project) { page = .main }
            }
        }
        // A to-do / habit that went away (deleted on another device, moved
        // to another project) takes its page with it.
        .onChange(of: project.liveItems.map(\.id)) { _, ids in
            switch page {
            case .todo(let n), .habit(let n):
                if !ids.contains(n.id) && !n.isTrashed { page = .main }
            default: break
            }
        }
    }

    private var main: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
                .padding(.horizontal, 22)
                .padding(.top, 16)
            content
        }
        .onGeometryChange(for: Bool.self) { $0.size.width >= 700 } action: { roomy = $0 }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(ProjectTint.color(for: project))
                        .frame(width: 12, height: 12)
                    Text(project.name.isEmpty ? L("Untitled", "未命名") : project.name)
                        .font(.system(size: 22, weight: .heavy, design: .rounded))
                        .lineLimit(1)
                }
                HStack(spacing: 6) {
                    ForEach(ProjectModule.allCases.filter { $0.isOn(project) }, id: \.self) {
                        ProjectModuleChip(module: $0)
                    }
                }
            }
            Spacer(minLength: 8)
            if project.todosEnabled || project.habitsEnabled {
                NeonButton(title: L("New", "新建"), symbol: "plus", filled: true) { adding = true }
                    .popover(isPresented: $adding, arrowEdge: .bottom) {
                        NewProjectItemForm(project: project) { _ in adding = false }
                    }
            }
            NeonButton(title: L("Settings", "项目设置"), symbol: "slider.horizontal.3",
                       tint: .primary.opacity(0.75)) { page = .settings }
        }
    }

    // MARK: Body

    private var hasMain: Bool { project.todosEnabled || project.habitsEnabled }
    private var hasRail: Bool { project.principlesEnabled || project.reviewEnabled }

    @ViewBuilder
    private var content: some View {
        if hasMain && hasRail && roomy {
            HStack(alignment: .top, spacing: 18) {
                ScrollView { mainColumn.padding(.bottom, 24) }
                ScrollView { railColumn.padding(.bottom, 24) }
                    .frame(width: 300)
            }
            .padding(.horizontal, 22)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if hasMain { mainColumn }
                    if hasRail { railColumn }
                    if !hasMain { guideHint }
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 24)
            }
        }
    }

    private var mainColumn: some View {
        VStack(alignment: .leading, spacing: 22) {
            if project.todosEnabled {
                ProjectTodoModule(project: project) { page = .todo($0) }
            }
            if project.habitsEnabled {
                ProjectHabitModule(project: project) { page = .habit($0) }
            }
            guideHint
        }
    }

    private var guideHint: some View {
        GuideHint(topic: .projects) { SettingsWindowController.shared.show(section: .agents) }
            .padding(.top, 8)
    }

    private var railColumn: some View {
        VStack(alignment: .leading, spacing: 14) {
            if project.principlesEnabled {
                PrinciplesCard(project: project)
            }
            if project.reviewEnabled {
                ReviewRailCard(project: project)
            }
        }
    }
}
