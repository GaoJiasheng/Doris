import SwiftUI
import SwiftData
import DorisCore
import DorisUI

/// A day's review: the project's questions (打卡: 是 / 否; 打分: 1–5), the
/// score total, a free text box, 保存 and (for today) 今天跳过. Prefills
/// from the saved entry for that day.
struct ReviewFormView: View {
    let project: Folder
    let day: String
    var onSaved: () -> Void = {}

    @Environment(\.modelContext) private var ctx
    @ObservedObject private var lang = LanguageSettings.shared
    @State private var answers = ReviewAnswers()
    @State private var text = ""
    @State private var existing: ReviewEntry?
    @State private var savedFlash = false

    private var questions: [ReviewQuestion] { project.reviewQuestions }
    private var checks: [ReviewQuestion] { questions.filter { $0.kind == .check } }
    private var scores: [ReviewQuestion] { questions.filter { $0.kind == .score } }
    private var isToday: Bool { day == DayKey.of(Date()) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let e = existing {
                Text(e.skipped ? L("Skipped. You can still fill it in.", "已跳过，也可以补写。")
                               : L("Saved — edit any time.", "已保存，随时可以改。"))
                    .font(.caption)
                    .foregroundStyle(e.skipped ? Color.secondary : CyberPalette.neonCyan)
            }
            if !checks.isEmpty {
                block(title: L("Check-ins", "打卡题")) {
                    ForEach(checks) { q in
                        HStack(spacing: 10) {
                            Text(q.title)
                                .font(.system(size: 14))
                                .frame(maxWidth: .infinity, alignment: .leading)
                            yesNo(q)
                        }
                    }
                }
            }
            if !scores.isEmpty {
                block(title: L("Scores", "打分题"), trailing: totalLabel) {
                    ForEach(scores) { q in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(q.title).font(.system(size: 14))
                            HStack(spacing: 6) {
                                ForEach(1...5, id: \.self) { n in scoreButton(q, n) }
                            }
                        }
                    }
                }
            }
            block(title: L("Anything to write", "想写什么就写")) {
                ZStack(alignment: .topLeading) {
                    if text.isEmpty {
                        Text(L("Write anything — or nothing; it saves either way", "想写什么就写，不写也能保存"))
                            .font(.system(size: 14))
                            .foregroundStyle(.primary.opacity(0.35))
                            .padding(.top, 8)
                            .padding(.leading, 5)
                            .allowsHitTesting(false)
                    }
                    TextEditor(text: $text)
                        .font(.system(size: 14))
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 110)
                }
            }
            HStack(spacing: 10) {
                if isToday && existing == nil {
                    Button {
                        ReviewStore.save(project: project, day: day, answers: answers, text: text,
                                         skipped: true, in: ctx)
                        finish()
                    } label: {
                        Text(L("Skip today", "今天跳过"))
                            .font(.system(size: 15, weight: .medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .foregroundStyle(.primary.opacity(0.7))
                            .background(RoundedRectangle(cornerRadius: 12).fill(.primary.opacity(0.07)))
                    }
                    .buttonStyle(.plain)
                }
                Button {
                    ReviewStore.save(project: project, day: day, answers: answers, text: text, in: ctx)
                    finish()
                } label: {
                    Text(savedFlash ? L("Saved", "已保存") : L("Save", "保存"))
                        .font(.system(size: 15, weight: .bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .foregroundStyle(.black.opacity(0.85))
                        .background(RoundedRectangle(cornerRadius: 12).fill(CyberPalette.neonPink))
                }
                .buttonStyle(.plain)
            }
        }
        .task(id: day) { load() }
    }

    private var totalLabel: String? {
        guard let t = answers.scoreTotal(for: questions) else { return nil }
        return L("Total \(t.total) / \(t.max)", "总分 \(t.total) / \(t.max)")
    }

    private func load() {
        let e = ReviewStore.entry(project: project.id, day: day, in: ctx)
        existing = e
        answers = e.map { ReviewAnswers(json: $0.answersJSON) } ?? ReviewAnswers()
        text = e?.text ?? ""
    }

    private func finish() {
        ProjectNotifier.sync(in: ctx)
        existing = ReviewStore.entry(project: project.id, day: day, in: ctx)
        withAnimation { savedFlash = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { withAnimation { savedFlash = false } }
        hideKeyboard()
        onSaved()
    }

    private func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    // MARK: - Pieces

    private func block<Content: View>(title: String, trailing: String? = nil,
                                      @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.secondary)
                Spacer()
                if let trailing {
                    Text(trailing)
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(CyberPalette.neonPink)
                }
            }
            content()
        }
        .padding(14)
        .background(ProjectRowBackground(tint: CyberPalette.neonPink))
    }

    private func yesNo(_ q: ReviewQuestion) -> some View {
        let v = answers.values[q.id]
        return HStack(spacing: 0) {
            option(L("Yes", "是"), selected: v == 1, tint: CyberPalette.neonPink) { toggle(q, 1) }
            option(L("No", "否"), selected: v == 0, tint: .primary.opacity(0.5)) { toggle(q, 0) }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8).fill(.primary.opacity(0.07)))
    }

    private func option(_ title: String, selected: Bool, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 40)
                .padding(.vertical, 5)
                .foregroundStyle(selected ? Color.black.opacity(0.85) : .primary.opacity(0.6))
                .background(RoundedRectangle(cornerRadius: 6).fill(selected ? tint : .clear))
        }
        .buttonStyle(.plain)
    }

    private func toggle(_ q: ReviewQuestion, _ value: Int) {
        if answers.values[q.id] == value { answers.values[q.id] = nil } else { answers.values[q.id] = value }
    }

    private func scoreButton(_ q: ReviewQuestion, _ n: Int) -> some View {
        let selected = answers.values[q.id] == n
        return Button { toggle(q, n) } label: {
            Text("\(n)")
                .font(.system(size: 14, weight: .semibold).monospacedDigit())
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .foregroundStyle(selected ? Color.black.opacity(0.85) : .primary.opacity(0.75))
                .background(RoundedRectangle(cornerRadius: 8).fill(selected ? CyberPalette.neonPink : .primary.opacity(0.04)))
                .overlay(RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(selected ? CyberPalette.neonPink : .primary.opacity(0.12), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - The 复盘 module in a project

/// Today's form, the last 7 days as bars, and the history list.
struct ReviewModuleView: View {
    let project: Folder
    @ObservedObject private var lang = LanguageSettings.shared
    @Query private var all: [ReviewEntry]

    init(project: Folder) {
        self.project = project
        let id = project.id
        _all = Query(filter: #Predicate<ReviewEntry> { $0.projectID == id && $0.deletedAt == nil })
    }

    /// Latest entry per day, newest day first (as `ReviewStore.entries`).
    private var entries: [ReviewEntry] {
        var byDay: [String: ReviewEntry] = [:]
        for e in all where (byDay[e.day]?.updatedAt ?? .distantPast) < e.updatedAt { byDay[e.day] = e }
        return byDay.values.sorted { $0.day > $1.day }
    }

    var body: some View {
        let today = DayKey.of(Date())
        VStack(alignment: .leading, spacing: 16) {
            ProjectGroupHeader(title: L("Today · ", "今天 · ") + Date().formatted(.dateTime.month().day().weekday(.abbreviated)),
                               tint: CyberPalette.neonPink)
            ReviewFormView(project: project, day: today)
            ReviewWeekBars(project: project, entries: entries)
            let past = entries.filter { $0.day != today }
            if !past.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ProjectGroupHeader(title: L("History", "历史"))
                    ForEach(past.prefix(60)) { e in
                        NavigationLink(value: ProjectRoute.review(project: project.id, day: e.day)) {
                            ReviewHistoryRow(project: project, entry: e)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

struct ReviewHistoryRow: View {
    let project: Folder
    let entry: ReviewEntry

    var body: some View {
        let total = ReviewAnswers(json: entry.answersJSON).scoreTotal(for: project.reviewQuestions)
        HStack(spacing: 12) {
            Text(ReviewDay.label(entry.day))
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .frame(width: 78, alignment: .leading)
            if entry.skipped {
                Text(L("Skipped", "跳过"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else if let total {
                Text("\(total.total)/\(total.max)")
                    .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(CyberPalette.neonPink)
            }
            Text(entry.text.replacingOccurrences(of: "\n", with: " "))
                .font(.system(size: 13))
                .foregroundStyle(.primary.opacity(0.6))
                .lineLimit(1)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.primary.opacity(0.25))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(ProjectRowBackground())
        .contentShape(Rectangle())
    }
}

/// Seven bars, one per day: the score total (or just "done" when the
/// project has no score questions).
struct ReviewWeekBars: View {
    let project: Folder
    let entries: [ReviewEntry]

    var body: some View {
        let keys = DayKey.lastDays(7)
        let qs = project.reviewQuestions
        let maxScore = max(1, qs.filter { $0.kind == .score }.count * 5)
        let byDay = Dictionary(entries.map { ($0.day, $0) }, uniquingKeysWith: { a, _ in a })
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Last 7 days", "最近 7 天"))
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.secondary)
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(keys, id: \.self) { k in
                    let e = byDay[k]
                    let fraction: CGFloat = {
                        guard let e, !e.skipped else { return 0 }
                        if let t = ReviewAnswers(json: e.answersJSON).scoreTotal(for: qs) {
                            return CGFloat(t.total) / CGFloat(maxScore)
                        }
                        return 1
                    }()
                    VStack(spacing: 4) {
                        ZStack(alignment: .bottom) {
                            RoundedRectangle(cornerRadius: 4).fill(.primary.opacity(0.06))
                            RoundedRectangle(cornerRadius: 4)
                                .fill(CyberPalette.neonPink.opacity(e?.skipped == true ? 0.25 : 0.85))
                                .frame(height: max(e == nil ? 0 : 3, 70 * fraction))
                        }
                        .frame(height: 70)
                        Text(ReviewDay.weekday(k))
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(14)
        .background(ProjectRowBackground())
    }
}

enum ReviewDay {
    @MainActor static func label(_ key: String) -> String {
        guard let d = DayKey.date(key) else { return key }
        let cal = Calendar.current
        if cal.isDateInToday(d) { return L("Today", "今天") }
        if cal.isDateInYesterday(d) { return L("Yesterday", "昨天") }
        return d.formatted(.dateTime.month(.defaultDigits).day().weekday(.abbreviated))
    }

    static func weekday(_ key: String) -> String {
        guard let d = DayKey.date(key) else { return "" }
        return d.formatted(.dateTime.weekday(.narrow))
    }
}

// MARK: - Pushed / presented forms

/// One day's review, pushed from the history list.
struct ReviewScreen: View {
    let project: Folder
    let day: String
    @ObservedObject private var lang = LanguageSettings.shared

    var body: some View {
        ScrollView {
            ReviewFormView(project: project, day: day)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
        }
        .readableContentWidth(700)
        .scrollDismissesKeyboard(.interactively)
        .background { CyberBackground().ignoresSafeArea() }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 1) {
                    Text(L("Review", "复盘")).font(.system(size: 15, weight: .semibold, design: .rounded))
                    Text("\(ReviewDay.label(day)) · \(project.displayName)")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// Tonight's review as a sheet, from the 今晚复盘 card on 今日.
struct ReviewSheet: View {
    let project: Folder
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var theme = ThemeSettings.shared
    @ObservedObject private var lang = LanguageSettings.shared

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("Tonight's review", "今晚复盘"))
                        .font(.system(size: 26, weight: .heavy, design: .rounded))
                    Text(Date().formatted(.dateTime.month().day().weekday(.abbreviated)) + " · " + project.displayName)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .padding(.bottom, 10)
                    ReviewFormView(project: project, day: DayKey.of(Date())) {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { dismiss() }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            .scrollDismissesKeyboard(.interactively)
            .background { CyberBackground().ignoresSafeArea() }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Close", "关闭")) { dismiss() }
                }
            }
        }
        .preferredColorScheme(theme.mode.colorScheme)
    }
}
