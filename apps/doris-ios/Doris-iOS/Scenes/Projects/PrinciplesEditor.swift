import SwiftUI
import SwiftData
import DorisCore
import DorisUI

/// The 原则 module: the list with today's one highlighted, add / edit /
/// delete / reorder.
struct PrinciplesEditor: View {
    @Bindable var project: Folder
    @Environment(\.modelContext) private var ctx
    @ObservedObject private var lang = LanguageSettings.shared
    @State private var draft = ""
    @State private var editingIndex: Int?
    @State private var editText = ""
    @State private var showingEdit = false
    @FocusState private var addFocused: Bool

    var body: some View {
        let list = project.principles
        let todayIndex = Self.todayIndex(count: list.count)
        VStack(alignment: .leading, spacing: 8) {
            if list.isEmpty {
                Text(L("A few lines you want to keep in mind. One shows on 今日 each day, in turn.",
                       "写几条想时时记住的话。每天轮流在「今日」显示一条。"))
                    .font(.system(size: 14))
                    .foregroundStyle(.primary.opacity(0.5))
                    .padding(.vertical, 20)
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
            }
            ForEach(Array(list.enumerated()), id: \.offset) { i, text in
                let isToday = i == todayIndex
                HStack(alignment: .top, spacing: 10) {
                    Text("\(i + 1)")
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundStyle(ProjectStyle.violet.opacity(0.8))
                        .frame(width: 18, alignment: .leading)
                        .padding(.top, 2)
                    Text(text)
                        .font(.system(size: 15, weight: isToday ? .semibold : .regular))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if isToday {
                        Text(L("Today", "今天"))
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(ProjectStyle.violet)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(ProjectStyle.violet.opacity(0.16)))
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 11)
                .background {
                    if isToday {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(ProjectStyle.violet.opacity(0.1))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(ProjectStyle.violet.opacity(0.5), lineWidth: 1))
                    } else {
                        ProjectRowBackground(tint: ProjectStyle.violet)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { startEdit(i, text) }
                .contextMenu {
                    Button { startEdit(i, text) } label: { Label(L("Edit", "编辑"), systemImage: "pencil") }
                    if i > 0 {
                        Button { move(i, by: -1) } label: { Label(L("Move up", "上移"), systemImage: "arrow.up") }
                    }
                    if i < list.count - 1 {
                        Button { move(i, by: 1) } label: { Label(L("Move down", "下移"), systemImage: "arrow.down") }
                    }
                    Button(role: .destructive) { remove(i) } label: {
                        Label(L("Delete", "删除"), systemImage: "trash")
                    }
                }
            }
            HStack(spacing: 8) {
                TextField(L("Add a principle", "加一条原则"), text: $draft, axis: .vertical)
                    .font(.system(size: 15))
                    .focused($addFocused)
                    .lineLimit(1...4)
                    .submitLabel(.done)
                    .onSubmit(add)
                Button(action: add) {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(ProjectStyle.violet)
                }
                .buttonStyle(.plain)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.15),
                                                                        style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            if !list.isEmpty {
                Text(project.principlesOnToday
                     ? L("Long-press to reorder or delete. One a day shows on 今日.", "长按可以排序、删除。每天在「今日」轮流显示一条。")
                     : L("Not shown on 今日 — switch it on in the project settings.", "没在「今日」显示——可以在项目设置里打开。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
            }
        }
        .alert(L("Edit principle", "编辑原则"), isPresented: $showingEdit) {
            TextField(L("Principle", "原则"), text: $editText)
            Button(L("Save", "保存")) {
                if let i = editingIndex { update(i, editText) }
            }
            Button(L("Cancel", "取消"), role: .cancel) {}
        } message: {
            Text(L("Leave it empty to delete it.", "清空就是删除。"))
        }
    }

    /// Same rotation as `Folder.principle(on:)`.
    static func todayIndex(count: Int, date: Date = Date()) -> Int? {
        guard count > 0 else { return nil }
        let day = Calendar.current.ordinality(of: .day, in: .era, for: date) ?? 0
        return day % count
    }

    private func startEdit(_ i: Int, _ text: String) {
        editText = text
        editingIndex = i
        showingEdit = true
    }

    private func write(_ list: [String]) {
        project.principles = list
        ProjectOps.commit(project, in: ctx)
    }

    private func add() {
        let t = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        // One principle per line in storage: fold line breaks.
        write(project.principles + [t.replacingOccurrences(of: "\n", with: " ")])
        draft = ""
    }

    private func update(_ i: Int, _ text: String) {
        var list = project.principles
        guard list.indices.contains(i) else { return }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
        if t.isEmpty { list.remove(at: i) } else { list[i] = t }
        write(list)
    }

    private func move(_ i: Int, by d: Int) {
        var list = project.principles
        guard list.indices.contains(i), list.indices.contains(i + d) else { return }
        list.swapAt(i, i + d)
        write(list)
    }

    private func remove(_ i: Int) {
        var list = project.principles
        guard list.indices.contains(i) else { return }
        list.remove(at: i)
        write(list)
    }
}
