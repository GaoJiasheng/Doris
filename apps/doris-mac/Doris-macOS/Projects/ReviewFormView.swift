import SwiftUI
import SwiftData
import AppKit
import DorisCore
import DorisUI

/// The review for one project and one day: check questions (是 / 否),
/// score questions (1–5), the total, a free text box, today's habits as
/// context, and 保存 / 今天跳过. Opens filled in when the day already has
/// an entry.
struct ReviewFormView: View {
    let projectID: UUID
    let day: String
    let onClose: () -> Void
    @ObservedObject private var lang = LanguageSettings.shared
    @ObservedObject private var theme = ThemeSettings.shared
    @Environment(\.modelContext) private var ctx
    @Query(filter: #Predicate<Folder> { $0.isProject }) private var folders: [Folder]
    @Query(filter: #Predicate<HabitCheck> { $0.voidedAt == nil }) private var checks: [HabitCheck]

    @State private var answers = ReviewAnswers()
    @State private var text = ""
    @State private var loaded = false

    private var project: Folder? { folders.first { $0.id == projectID } }
    private var isToday: Bool { day == DayKey.of(Date()) }

    var body: some View {
        ZStack {
            CyberBackground(haloIntensity: 0.5)
            if let p = project {
                form(p)
            } else {
                Text(L("This project is gone.", "这个项目已经不在了。"))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(minWidth: 460, minHeight: 420)
        .preferredColorScheme(theme.mode.colorScheme)
        .onAppear(perform: load)
    }

    private func form(_ p: Folder) -> some View {
        let questions = p.reviewQuestions
        let checkQs = questions.filter { $0.kind == .check }
        let scoreQs = questions.filter { $0.kind == .score }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(isToday ? L("Tonight's review", "今晚复盘") : L("Review", "复盘"))
                        .font(.system(size: 20, weight: .heavy, design: .rounded))
                    Text("\(ProjectEdit.dayLabel(day)) · \(p.name)")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 24)
            .padding(.top, 34)
            .padding(.bottom, 12)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if questions.isEmpty {
                        Text(L("No questions yet — add some in the project's settings. You can still write below.",
                               "还没有设置问题，可以在项目设置里添加。下面照样可以写。"))
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    if !checkQs.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            label(L("CHECK-INS", "打卡题"), hint: L("yes / no", "是 / 否"))
                            ForEach(checkQs) { q in checkRow(q) }
                        }
                    }
                    if !scoreQs.isEmpty {
                        VStack(alignment: .leading, spacing: 9) {
                            label(L("SCORES", "打分题"), hint: L("1 poor · 5 great", "1 很差 · 5 很好"))
                            ForEach(scoreQs) { q in scoreRow(q) }
                            if let t = answers.scoreTotal(for: questions) {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(L("Total", "总分")).font(.system(size: 13)).foregroundStyle(.secondary)
                                    Text("\(t.total)")
                                        .font(.system(size: 22, weight: .heavy, design: .rounded).monospacedDigit())
                                        .foregroundStyle(CyberPalette.neonPink)
                                    Text("/ \(t.max)").font(.system(size: 13)).foregroundStyle(.secondary)
                                }
                                .padding(.top, 4)
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        label(L("ANYTHING ELSE", "想写什么就写"), hint: nil)
                        ZStack(alignment: .topLeading) {
                            if text.isEmpty {
                                Text(L("Write whatever you like — or nothing, it saves either way",
                                       "想写什么就写，不写也能保存"))
                                    .font(.system(size: 13.5))
                                    .foregroundStyle(.primary.opacity(0.35))
                                    .padding(.horizontal, 13)
                                    .padding(.vertical, 10)
                                    .allowsHitTesting(false)
                            }
                            TextEditor(text: $text)
                                .font(.system(size: 13.5))
                                .scrollContentBackground(.hidden)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                        }
                        .frame(minHeight: 110)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.8))
                    }
                    if p.habitsEnabled, isToday, let line = habitsLine(p) {
                        ProjectPanel(tint: CyberPalette.neonCyan) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(L("TODAY'S HABITS", "今天的习惯"))
                                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                                    .kerning(1.5)
                                    .foregroundStyle(CyberPalette.neonCyan)
                                Text(line).font(.system(size: 12.5)).foregroundStyle(.primary.opacity(0.75))
                            }
                        }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 12)
            }

            HStack(spacing: 10) {
                Spacer()
                if isToday {
                    NeonButton(title: L("Skip today", "今天跳过"), tint: .primary.opacity(0.7)) { save(p, skipped: true) }
                }
                NeonButton(title: L("Save", "保存"), tint: CyberPalette.neonPink, filled: true) { save(p, skipped: false) }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
    }

    private func label(_ title: String, hint: String?) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .kerning(1.5)
                .foregroundStyle(CyberPalette.neonPink)
            Spacer()
            if let hint { Text(hint).font(.system(size: 11)).foregroundStyle(.secondary) }
        }
    }

    private func checkRow(_ q: ReviewQuestion) -> some View {
        HStack(spacing: 12) {
            Text(q.title).font(.system(size: 13.5)).frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 0) {
                segment(L("Yes", "是"), on: answers.values[q.id] == 1) { set(q, 1) }
                segment(L("No", "否"), on: answers.values[q.id] == 0) { set(q, 0) }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.8))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
    }

    private func segment(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(on ? Color.black.opacity(0.85) : Color.primary.opacity(0.7))
                .frame(width: 44, height: 26)
                .background(on ? CyberPalette.neonPink : Color.clear)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func scoreRow(_ q: ReviewQuestion) -> some View {
        HStack(spacing: 12) {
            Text(q.title)
                .font(.system(size: 13.5))
                .lineLimit(2)
                .frame(width: 140, alignment: .leading)
            HStack(spacing: 6) {
                ForEach(1...5, id: \.self) { n in
                    let on = answers.values[q.id] == n
                    Button { set(q, on ? nil : n) } label: {
                        Text("\(n)")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .frame(height: 28)
                            .foregroundStyle(on ? Color.black.opacity(0.85) : Color.primary.opacity(0.75))
                            .background(RoundedRectangle(cornerRadius: 8).fill(on ? CyberPalette.neonPink : Color.primary.opacity(0.05)))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(on ? .clear : Color.primary.opacity(0.12), lineWidth: 0.8))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func set(_ q: ReviewQuestion, _ v: Int?) {
        answers.values[q.id] = v
    }

    private func habitsLine(_ p: Folder) -> String? {
        let habits = p.habits.filter { $0.cadence != .whenever }
        guard !habits.isEmpty else { return nil }
        let byHabit = ProjectEdit.checksByHabit(checks)
        let stats = habits.map { ($0, HabitStats.compute(habit: $0, checks: byHabit[$0.id] ?? [])) }
        let ok = stats.filter { $0.1.satisfiedToday }.count
        let open = stats.filter { !$0.1.satisfiedToday }.map { $0.0.title }.prefix(3)
        var line = "\(ok) / \(habits.count)"
        if !open.isEmpty {
            line += L(" · still open: ", " · 还没点：") + open.joined(separator: "、")
        }
        return line
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        if let e = ReviewStore.entry(project: projectID, day: day, in: ctx) {
            answers = ReviewAnswers(json: e.answersJSON)
            text = e.text
        }
    }

    private func save(_ p: Folder, skipped: Bool) {
        ReviewStore.save(project: p, day: day, answers: answers, text: text, skipped: skipped, in: ctx)
        ProjectNotifier.sync(in: ctx)
        onClose()
    }
}

/// The review as its own small window — what the 「开始」 on Today and the
/// project's 复盘 card open. One window; opening another day/project
/// replaces its content.
@MainActor
final class ReviewWindowController {
    static let shared = ReviewWindowController()
    private var window: NSPanel?
    private init() {}

    func show(projectID: UUID, day: String = DayKey.of(Date())) {
        let container = DorisRuntime.shared.container
        let root = ReviewFormView(projectID: projectID, day: day, onClose: { [weak self] in self?.close() })
            .id("\(projectID)-\(day)")
            .modelContainer(container)
        let host = NSHostingController(rootView: AnyView(root))
        let panel = window ?? {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 540, height: 680),
                            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                            backing: .buffered, defer: true)
            p.isReleasedWhenClosed = false
            p.titlebarAppearsTransparent = true
            p.titleVisibility = .hidden
            p.isOpaque = false
            p.backgroundColor = .clear
            p.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            p.center()
            return p
        }()
        panel.title = L("Review", "复盘")
        panel.contentViewController = host
        if window == nil { panel.setContentSize(NSSize(width: 540, height: 680)); panel.center() }
        window = panel
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func close() {
        window?.orderOut(nil)
    }
}
