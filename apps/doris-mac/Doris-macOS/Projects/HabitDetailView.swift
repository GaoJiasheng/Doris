import SwiftUI
import SwiftData
import DorisCore
import DorisUI

/// A habit's own page: what it is, how often, today's mark, the last five
/// weeks, streaks and the recent marks (each can be undone).
struct HabitDetailView: View {
    @Bindable var habit: Note
    let onClose: () -> Void
    @ObservedObject private var lang = LanguageSettings.shared
    @Environment(\.modelContext) private var ctx
    @Query private var marks: [HabitCheck]
    @State private var memo = ""
    @State private var confirmingDelete = false

    init(habit: Note, onClose: @escaping () -> Void) {
        self.habit = habit
        self.onClose = onClose
        let id = habit.id
        _marks = Query(filter: #Predicate<HabitCheck> { $0.habitID == id && $0.voidedAt == nil },
                       sort: [SortDescriptor(\HabitCheck.createdAt, order: .reverse)])
    }

    private var stats: HabitStats { HabitStats.compute(habit: habit, checks: marks, window: 35) }

    var body: some View {
        VStack(spacing: 0) {
            topBar
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 6)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    TextField(L("Habit", "习惯"), text: $habit.title, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.title3.weight(.semibold))
                        .lineLimit(2)
                    TextField("", text: $habit.bodyMarkdown,
                              prompt: Text(L("What it means, why it matters (optional)", "说明：具体指什么、为什么（可选）"))
                                .foregroundStyle(.primary.opacity(0.35)),
                              axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .foregroundStyle(.primary.opacity(0.8))
                        .lineLimit(1...6)
                    todayBlock
                    gridBlock
                    settingsBlock
                    marksBlock
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 24)
            }
        }
        .onChange(of: habit.title) { _, _ in habit.touch() }
        .onChange(of: habit.bodyMarkdown) { _, _ in habit.touch() }
        .alert(L("Move this habit to the trash?", "把这个习惯移到回收站？"), isPresented: $confirmingDelete) {
            Button(L("Move to trash", "移到回收站"), role: .destructive) {
                ProjectEdit.trash(habit, ctx)
                onClose()
            }
            Button(L("Cancel", "取消"), role: .cancel) {}
        } message: {
            Text(L("It stays in the trash for 30 days, marks included.", "会在回收站保留 30 天，打卡记录也在。"))
        }
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            Button {
                try? ctx.save()
                onClose()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.75))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
                    .overlay(Capsule().stroke(Color.primary.opacity(0.15), lineWidth: 0.6))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.escape, modifiers: [])
            .help(L("Back", "返回"))
            if let p = habit.project {
                Text(p.name).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer()
            Button { confirmingDelete = true } label: {
                Image(systemName: "trash")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(CyberPalette.neonPink.opacity(0.9))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(CyberPalette.neonPink.opacity(0.08)))
                    .overlay(Capsule().stroke(CyberPalette.neonPink.opacity(0.25), lineWidth: 0.6))
            }
            .buttonStyle(.plain)
            .help(L("Move to trash", "移到回收站"))
        }
    }

    // MARK: Today

    private var todayBlock: some View {
        let s = stats
        return ProjectPanel(tint: CyberPalette.neonCyan) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    HabitRing(state: s.today, size: 22)
                    Text(s.summary(for: habit))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(HabitText.summaryTint(habit, s))
                    Spacer()
                    Text(HabitText.cadenceChip(habit))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                actions(s)
            }
        }
    }

    @ViewBuilder
    private func actions(_ s: HabitStats) -> some View {
        switch habit.cadence {
        case .daily:
            NeonButton(title: s.today == .done ? L("Done today — undo", "今天做到了 · 撤销") : L("Did it today", "今天做到了"),
                       symbol: s.today == .done ? "arrow.uturn.backward" : "checkmark",
                       filled: s.today != .done) {
                HabitStore.toggleToday(habit, in: ctx)
            }
        case .weekly:
            NeonButton(title: L("Log one", "记一次"), symbol: "plus", filled: true) {
                HabitStore.mark(habit, delta: 1, in: ctx)
            }
        case .whenever:
            VStack(alignment: .leading, spacing: 8) {
                TextField(L("What happened (optional)", "发生了什么（可选）"), text: $memo)
                    .textFieldStyle(.roundedBorder)
                HStack(spacing: 8) {
                    NeonButton(title: L("Did it", "做到了"), symbol: "checkmark", filled: true) {
                        HabitStore.mark(habit, delta: 1, memo: memo, in: ctx); memo = ""
                    }
                    NeonButton(title: L("Didn't", "没做到"), symbol: "xmark", tint: CyberPalette.neonPink) {
                        HabitStore.mark(habit, delta: -1, memo: memo, in: ctx); memo = ""
                    }
                }
            }
        case .keep:
            VStack(alignment: .leading, spacing: 8) {
                TextField(L("What happened (optional)", "发生了什么（可选）"), text: $memo)
                    .textFieldStyle(.roundedBorder)
                NeonButton(title: L("Log a slip", "记一次破戒"), symbol: "xmark", tint: CyberPalette.neonPink) {
                    HabitStore.mark(habit, delta: -1, memo: memo, in: ctx); memo = ""
                }
            }
        }
    }

    // MARK: Five weeks

    private var gridBlock: some View {
        let s = stats
        return VStack(alignment: .leading, spacing: 8) {
            ProjectSectionHeader(title: L("LAST 5 WEEKS", "最近 5 周"), tint: CyberPalette.neonCyan)
            let rows = stride(from: 0, to: s.days.count, by: 7).map { Array(s.days[$0..<min($0 + 7, s.days.count)]) }
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, week in
                    HabitDots(days: week, size: 16)
                }
            }
            HStack(spacing: 18) {
                if habit.cadence == .daily || habit.cadence == .keep {
                    stat(L("Streak", "当前连续"), L("\(s.streak) d", "\(s.streak) 天"))
                    stat(L("Longest", "最长"), L("\(s.longest) d", "\(s.longest) 天"))
                }
                if habit.cadence == .weekly {
                    stat(L("This week", "本周"), "\(s.weekDone) / \(max(1, habit.weeklyTarget))")
                }
                if habit.cadence == .whenever {
                    stat(L("Did it", "做到"), "\(s.weekDone)")
                    stat(L("Didn't", "没做到"), "\(s.weekMissed)")
                }
            }
            .padding(.top, 4)
        }
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 17, weight: .bold, design: .rounded).monospacedDigit())
            Text(label).font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }

    // MARK: Settings

    private var settingsBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            ProjectSectionHeader(title: L("HOW OFTEN", "频率"), tint: CyberPalette.neonCyan)
            CadencePicker(cadence: Binding(get: { habit.cadence },
                                           set: { habit.cadence = $0; habit.touch() }))
            if habit.cadence == .weekly {
                Stepper(value: Binding(get: { max(1, habit.weeklyTarget) },
                                       set: { habit.weeklyTarget = $0; habit.touch() }), in: 1...7) {
                    Text(L("\(max(1, habit.weeklyTarget)) times a week", "每周 \(max(1, habit.weeklyTarget)) 次"))
                        .font(.system(size: 13))
                }
            }
            if let p = habit.project, !p.sections.isEmpty {
                Picker(L("Group", "分组"), selection: Binding(get: { habit.projectSection },
                                                             set: { habit.projectSection = $0; habit.touch() })) {
                    Text(L("None", "不分组")).tag("")
                    ForEach(p.sections, id: \.self) { Text($0).tag($0) }
                }
                .frame(maxWidth: 260)
            }
        }
    }

    // MARK: Marks

    /// Newest day first; within a day, newest mark first.
    private var recentMarks: [HabitCheck] {
        Array(marks.sorted { $0.day != $1.day ? $0.day > $1.day : $0.createdAt > $1.createdAt }.prefix(20))
    }

    private var marksBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            ProjectSectionHeader(title: L("RECENT MARKS", "最近记录"), tint: CyberPalette.neonCyan)
            if marks.isEmpty {
                Text(L("No marks yet.", "还没有记录。"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            ForEach(recentMarks) { m in
                HStack(spacing: 10) {
                    Image(systemName: m.delta > 0 ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(m.delta > 0 ? CyberPalette.neonCyan : CyberPalette.neonPink)
                    Text(ProjectEdit.dayLabel(m.day))
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(.primary.opacity(0.7))
                    Text(m.createdAt.formatted(.dateTime.hour().minute()))
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.secondary)
                    if !m.memo.isEmpty {
                        Text(m.memo).font(.system(size: 12)).lineLimit(1)
                    }
                    Spacer()
                    Button(L("Undo", "撤销")) { HabitStore.void(m, in: ctx) }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.primary.opacity(0.5))
                }
                .padding(.vertical, 3)
            }
        }
    }
}

/// Four cadence cards with their hints.
struct CadencePicker: View {
    @Binding var cadence: HabitCadence

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
            ForEach(HabitCadence.allCases, id: \.self) { c in
                let on = c == cadence
                Button { cadence = c } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(c.label).font(.system(size: 13, weight: .semibold))
                        Text(c.hint).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(on ? CyberPalette.neonCyan.opacity(0.14) : Color.primary.opacity(0.05)))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(on ? CyberPalette.neonCyan.opacity(0.6) : .clear, lineWidth: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}
