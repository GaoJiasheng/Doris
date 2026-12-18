import SwiftUI
import SwiftData
import DorisCore
import DorisUI

// MARK: - 原则

/// The project's principles; today's (the one Today shows) highlighted.
/// 「编辑」 turns the list into fields: add, reword, reorder, delete.
struct PrinciplesCard: View {
    @Bindable var project: Folder
    @ObservedObject private var lang = LanguageSettings.shared
    @Environment(\.modelContext) private var ctx
    @State private var editing = false
    @State private var draft: [String] = []

    var body: some View {
        let list = project.principles
        let today = project.principle(on: Date())
        ProjectPanel(tint: ProjectTint.violet, strength: 0.08) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(L("PRINCIPLES", "原则"))
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .kerning(1.5)
                        .foregroundStyle(ProjectTint.violet)
                    Spacer()
                    Button(editing ? L("Done", "完成") : L("\(list.count) · Edit", "\(list.count) 条 · 编辑")) {
                        if editing { save() } else { draft = list; if draft.isEmpty { draft = [""] } }
                        editing.toggle()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.primary.opacity(0.55))
                }
                if editing {
                    editor
                } else if list.isEmpty {
                    Text(L("A few lines you want to keep in mind. One shows on Today each day.",
                           "写几句想提醒自己的话，每天在「今日」轮换显示一条。"))
                        .font(.system(size: 12))
                        .foregroundStyle(.primary.opacity(0.5))
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(Array(list.enumerated()), id: \.offset) { _, line in
                        let isToday = line == today
                        Text(line)
                            .font(.system(size: 13, weight: isToday ? .bold : .regular))
                            .foregroundStyle(isToday ? Color.primary : Color.primary.opacity(0.65))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(draft.indices, id: \.self) { i in
                HStack(spacing: 4) {
                    TextField(L("A principle", "一条原则"), text: Binding(
                        get: { draft.indices.contains(i) ? draft[i] : "" },
                        set: { if draft.indices.contains(i) { draft[i] = $0 } }))
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12.5))
                    iconButton("chevron.up", disabled: i == 0) { draft.swapAt(i, i - 1) }
                    iconButton("chevron.down", disabled: i == draft.count - 1) { draft.swapAt(i, i + 1) }
                    iconButton("minus.circle", disabled: false) { draft.remove(at: i) }
                }
            }
            Button {
                draft.append("")
            } label: {
                Label(L("Add", "添加"), systemImage: "plus")
                    .font(.system(size: 12))
                    .foregroundStyle(ProjectTint.violet)
            }
            .buttonStyle(.plain)
        }
    }

    private func iconButton(_ symbol: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 18, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary.opacity(disabled ? 0.2 : 0.55))
        .disabled(disabled)
    }

    private func save() {
        project.principles = draft
        ProjectEdit.commit(project, ctx)
    }
}

// MARK: - 复盘

/// Tonight's status, the last 7 days' totals, the start button and the
/// history (click a day to view / edit it).
struct ReviewRailCard: View {
    let project: Folder
    @ObservedObject private var lang = LanguageSettings.shared
    @Query private var entries: [ReviewEntry]
    @State private var showAll = false

    init(project: Folder) {
        self.project = project
        let id = project.id
        _entries = Query(filter: #Predicate<ReviewEntry> { $0.projectID == id && $0.deletedAt == nil })
    }

    /// Latest per day, newest first (two devices may each write one).
    private var byDay: [ReviewEntry] {
        var map: [String: ReviewEntry] = [:]
        for e in entries where (map[e.day]?.updatedAt ?? .distantPast) < e.updatedAt { map[e.day] = e }
        return map.values.sorted { $0.day > $1.day }
    }

    var body: some View {
        let days = byDay
        let todayKey = DayKey.of(Date())
        let today = days.first { $0.day == todayKey }
        let questions = project.reviewQuestions
        ProjectPanel(tint: CyberPalette.neonPink, strength: 0.04) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text(L("REVIEW", "复盘"))
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .kerning(1.5)
                        .foregroundStyle(CyberPalette.neonPink)
                    Spacer()
                    Text(status(today))
                        .font(.system(size: 11.5))
                        .foregroundStyle(.primary.opacity(0.55))
                }
                ReviewBars(entries: days, questions: questions)
                if let avg = average(days, questions) {
                    Text(avg)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.primary.opacity(0.55))
                }
                NeonButton(title: today == nil ? L("Start tonight's review", "开始今晚复盘")
                                               : L("Open today's review", "查看今天的复盘"),
                           tint: CyberPalette.neonPink, filled: today == nil) {
                    ReviewWindowController.shared.show(projectID: project.id, day: todayKey)
                }
                .frame(maxWidth: .infinity)
                if !days.isEmpty { history(days) }
            }
        }
    }

    private func status(_ today: ReviewEntry?) -> String {
        if let today {
            return today.skipped ? L("Skipped today", "今天跳过了") : L("Done today", "今天已复盘")
        }
        if project.reviewReminderMinute >= 0 {
            let t = ProjectEdit.timeLabel(project.reviewReminderMinute)
            return L("Tonight \(t) · not yet", "今晚 \(t) · 还没做")
        }
        return L("Not yet today", "今天还没做")
    }

    private func average(_ days: [ReviewEntry], _ qs: [ReviewQuestion]) -> String? {
        let keys = Set(DayKey.lastDays(7))
        let totals = days.filter { keys.contains($0.day) && !$0.skipped }
            .compactMap { ReviewAnswers(json: $0.answersJSON).scoreTotal(for: qs) }
        guard !totals.isEmpty, let max = totals.first?.max else { return nil }
        let avg = Double(totals.map(\.total).reduce(0, +)) / Double(totals.count)
        return L("Last 7 days · avg \(String(format: "%.1f", avg)) / \(max)",
                 "最近 7 天得分 · 均分 \(String(format: "%.1f", avg)) / \(max)")
    }

    private func history(_ days: [ReviewEntry]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Divider().opacity(0.5).padding(.bottom, 4)
            ForEach(days.prefix(showAll ? 60 : 5)) { e in
                Button {
                    ReviewWindowController.shared.show(projectID: project.id, day: e.day)
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(ProjectEdit.dayLabel(e.day))
                            .font(.system(size: 11.5).monospacedDigit())
                            .foregroundStyle(.primary.opacity(0.7))
                            .fixedSize()
                        if e.skipped {
                            Text(L("skipped", "跳过")).font(.system(size: 11)).foregroundStyle(.secondary)
                        } else if let t = ReviewAnswers(json: e.answersJSON).scoreTotal(for: project.reviewQuestions) {
                            Text("\(t.total)/\(t.max)")
                                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(CyberPalette.neonPink)
                        }
                        Text(e.text.replacingOccurrences(of: "\n", with: " "))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.primary.opacity(0.5))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if days.count > 5 {
                Button(showAll ? L("Show less", "收起") : L("All \(days.count) days", "全部 \(days.count) 天")) {
                    showAll.toggle()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(.primary.opacity(0.5))
                .padding(.top, 2)
            }
        }
    }
}

/// Seven bars, one per day ending today: the score total (or the share of
/// 是 answers when there are only check questions).
struct ReviewBars: View {
    let entries: [ReviewEntry]
    let questions: [ReviewQuestion]

    var body: some View {
        let keys = DayKey.lastDays(7)
        let map = Dictionary(entries.map { ($0.day, $0) }, uniquingKeysWith: { a, b in a.updatedAt > b.updatedAt ? a : b })
        HStack(alignment: .bottom, spacing: 8) {
            ForEach(keys, id: \.self) { k in
                let v = value(map[k])
                VStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(v > 0 ? CyberPalette.neonPink.opacity(0.6) : Color.primary.opacity(0.15))
                        .frame(height: max(3, 56 * v))
                    Text(k == keys.last ? L("Tdy", "今") : weekday(k))
                        .font(.system(size: 10))
                        .foregroundStyle(.primary.opacity(0.45))
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(height: 76, alignment: .bottom)
    }

    /// 0…1.
    private func value(_ e: ReviewEntry?) -> Double {
        guard let e, !e.skipped else { return 0 }
        let answers = ReviewAnswers(json: e.answersJSON)
        if let t = answers.scoreTotal(for: questions), t.max > 0 { return Double(t.total) / Double(t.max) }
        let checks = questions.filter { $0.kind == .check }
        guard !checks.isEmpty else { return 0.5 }
        return Double(checks.filter { answers.values[$0.id] == 1 }.count) / Double(checks.count)
    }

    private func weekday(_ key: String) -> String {
        guard let d = DayKey.date(key) else { return "" }
        return d.formatted(.dateTime.weekday(.narrow))
    }
}
