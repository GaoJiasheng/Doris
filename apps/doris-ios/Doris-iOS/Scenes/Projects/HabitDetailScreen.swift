import SwiftUI
import SwiftData
import DorisCore
import DorisUI

/// One habit: title and description, the cadence's own button (每天: a big
/// 「今天做到了」; 每周: 「记一次」; 遇到时: 做到了 / 没做到 with a one-line
/// memo; 守住: 「记一次破戒」), a five-week grid, streaks, the cadence
/// editor, and the recent marks with undo.
struct HabitDetailScreen: View {
    @Bindable var habit: Note
    @ObservedObject private var lang = LanguageSettings.shared
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss

    @Query private var checks: [HabitCheck]
    @State private var memo = ""
    @State private var confirmingDelete = false
    @State private var touchTask: Task<Void, Never>?
    /// Text was typed here — stamp `updatedAt` on the way out.
    @State private var edited = false
    @FocusState private var memoFocused: Bool

    init(habit: Note) {
        self.habit = habit
        let id = habit.id
        _checks = Query(filter: #Predicate<HabitCheck> { $0.habitID == id && $0.voidedAt == nil },
                        sort: [SortDescriptor(\HabitCheck.createdAt, order: .reverse)])
    }

    private var tint: Color { habit.project?.tint ?? CyberPalette.neonCyan }

    var body: some View {
        let stats = HabitStats.compute(habit: habit, checks: checks)
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                titleBlock
                actionBlock(stats)
                gridBlock
                settingsBlock
                recordsBlock
                Button(role: .destructive) { confirmingDelete = true } label: {
                    Label(L("Delete habit", "删除习惯"), systemImage: "trash")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 40)
        }
        .readableContentWidth(700)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background { CyberBackground().ignoresSafeArea() }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(habit.project.map { L("Habit · \($0.displayName)", "习惯 · \($0.displayName)") } ?? L("Habit", "习惯"))
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .lineLimit(1)
            }
        }
        .alert(L("Delete this habit?", "删除这个习惯？"), isPresented: $confirmingDelete) {
            Button(L("Delete", "删除"), role: .destructive) {
                ProjectOps.trash(habit, in: ctx)
                dismiss()
            }
            Button(L("Cancel", "取消"), role: .cancel) {}
        } message: {
            Text(L("It moves to the Trash with its marks.", "会移到废纸篓，打卡记录一起保留。"))
        }
        .onChange(of: habit.title) { _, _ in scheduleTouch() }
        .onChange(of: habit.bodyMarkdown) { _, _ in scheduleTouch() }
        .onDisappear {
            touchTask?.cancel()
            guard edited else { return }
            habit.touch()
            try? ctx.save()
        }
    }

    // MARK: - Title

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if !habit.projectSection.isEmpty {
                    Text(habit.projectSection)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(tint)
                }
                CadenceChip(habit: habit)
            }
            TextField(L("Habit", "习惯"), text: $habit.title, axis: .vertical)
                .font(.system(size: 24, weight: .bold))
                .lineLimit(1...3)
            TextField(L("Description (optional)", "说明（可不填）"), text: $habit.bodyMarkdown, axis: .vertical)
                .font(.system(size: 14))
                .foregroundStyle(.primary.opacity(0.7))
                .lineLimit(1...8)
        }
    }

    // MARK: - Action

    @ViewBuilder
    private func actionBlock(_ stats: HabitStats) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            switch habit.cadence {
            case .daily:
                bigButton(stats.today == .done ? L("Done today", "今天做到了") : L("Did it today", "今天做到了"),
                          icon: stats.today == .done ? "checkmark.circle.fill" : "circle",
                          filled: stats.today == .done) {
                    HabitStore.toggleToday(habit, in: ctx)
                }
                Text(stats.today == .done ? L("Tap again to undo.", "再点一下撤销。")
                                          : L("One tap a day.", "每天点一下。"))
                    .font(.caption).foregroundStyle(.secondary)
            case .weekly:
                HStack {
                    Text(L("This week", "本周"))
                        .font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Text("\(stats.weekDone) / \(max(1, habit.weeklyTarget))")
                        .font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(stats.weekDone >= max(1, habit.weeklyTarget) ? tint : .primary)
                }
                bigButton(L("Log one", "记一次"), icon: "plus.circle", filled: false) {
                    HabitStore.mark(habit, delta: 1, in: ctx)
                }
            case .whenever:
                Text(L("Did it come up?", "刚才遇到了？"))
                    .font(.system(size: 15, weight: .semibold))
                HStack(spacing: 10) {
                    bigButton(L("Did it", "做到了"), icon: "checkmark", filled: true) {
                        HabitStore.mark(habit, delta: 1, memo: trimmedMemo, in: ctx)
                        memo = ""; memoFocused = false
                    }
                    bigButton(L("Didn't", "没做到"), icon: "xmark", filled: false, tint: CyberPalette.alert) {
                        HabitStore.mark(habit, delta: -1, memo: trimmedMemo, in: ctx)
                        memo = ""; memoFocused = false
                    }
                }
                memoField
            case .keep:
                HStack {
                    Text(stats.today == .missed ? L("Broken today", "今天破了")
                                                : L("Holding — day \(stats.streak)", "守住中 · 第 \(stats.streak) 天"))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(stats.today == .missed ? CyberPalette.alert : tint)
                    Spacer()
                }
                bigButton(L("Log a break", "记一次破戒"), icon: "exclamationmark.circle", filled: false,
                          tint: CyberPalette.alert) {
                    HabitStore.mark(habit, delta: -1, memo: trimmedMemo, in: ctx)
                    memo = ""; memoFocused = false
                }
                memoField
                Text(L("Nothing to tap on a normal day.", "平时什么都不用点。"))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(ProjectRowBackground(tint: tint))
    }

    private var trimmedMemo: String { memo.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var memoField: some View {
        TextField(L("What happened? (optional)", "补一句发生了什么（可不填）"), text: $memo)
            .font(.system(size: 14))
            .focused($memoFocused)
            .submitLabel(.done)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 9).fill(.primary.opacity(0.05)))
    }

    private func bigButton(_ title: String, icon: String, filled: Bool, tint: Color? = nil,
                           action: @escaping () -> Void) -> some View {
        let c = tint ?? self.tint
        return Button {
            withAnimation(.easeInOut(duration: 0.15)) { action() }
        } label: {
            Label(title, systemImage: icon)
                .font(.system(size: 16, weight: .semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .foregroundStyle(filled ? Color.black.opacity(0.85) : c)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(filled ? c : c.opacity(0.1))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(c.opacity(filled ? 0 : 0.6), lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Grid

    private var gridBlock: some View {
        let cal = Calendar.current
        let sinceMonday = (cal.component(.weekday, from: Date()) + 5) % 7
        let window = 28 + sinceMonday + 1
        let s = HabitStats.compute(habit: habit, checks: checks, window: window)
        let cells: [HabitDayState?] = s.days.map(Optional.some) + Array(repeating: nil, count: 6 - sinceMonday)
        let done = s.days.filter { $0 == .done }.count
        let missed = s.days.filter { $0 == .missed }.count
        let weekdays = L("M,T,W,T,F,S,S", "一,二,三,四,五,六,日").split(separator: ",").map(String.init)

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L("Last 5 weeks", "最近 5 周"))
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                Text(gridSummary(done: done, missed: missed))
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 6) {
                ForEach(0..<7, id: \.self) { i in
                    Text(weekdays[i])
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                ForEach(Array(cells.enumerated()), id: \.offset) { i, cell in
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(fill(cell))
                        .overlay(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .strokeBorder(i == window - 1 ? Color.primary.opacity(0.7)
                                              : (cell == .empty ? Color.primary.opacity(0.14) : .clear),
                                              lineWidth: i == window - 1 ? 1.5 : 1)
                        )
                        .aspectRatio(1, contentMode: .fit)
                }
            }
            HStack(spacing: 16) {
                if habit.cadence == .daily || habit.cadence == .keep {
                    stat(habit.cadence == .keep ? L("Held", "已守住") : L("Streak", "连续"),
                         L("\(s.streak) d", "\(s.streak) 天"))
                    stat(L("Longest", "最长"), L("\(s.longest) d", "\(s.longest) 天"))
                } else {
                    stat(L("This week", "本周"), habit.cadence == .weekly
                         ? "\(s.weekDone)/\(max(1, habit.weeklyTarget))"
                         : L("\(s.weekDone) yes · \(s.weekMissed) no", "做到 \(s.weekDone) · 没做到 \(s.weekMissed)"))
                }
                Spacer()
            }
        }
        .padding(14)
        .background(ProjectRowBackground())
    }

    private func gridSummary(done: Int, missed: Int) -> String {
        switch habit.cadence {
        case .daily, .weekly: return L("\(done) days", "做到 \(done) 天")
        case .whenever: return L("\(done) yes · \(missed) no", "做到 \(done) 次 · 没做到 \(missed) 次")
        case .keep: return L("\(missed) breaks", "破戒 \(missed) 次")
        }
    }

    private func fill(_ cell: HabitDayState?) -> Color {
        switch cell {
        case .done?: return tint
        case .missed?: return CyberPalette.alert
        case .empty?: return .clear
        case nil: return .primary.opacity(0.03)
        }
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.system(size: 11)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 17, weight: .bold, design: .rounded).monospacedDigit())
        }
    }

    // MARK: - Settings

    private var settingsBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L("Cadence", "节奏")).font(.system(size: 14))
                Spacer()
                Picker(L("Cadence", "节奏"), selection: Binding(
                    get: { habit.cadence },
                    set: { habit.cadence = $0; if $0 == .weekly && habit.weeklyTarget < 1 { habit.weeklyTarget = 3 }; commit() }
                )) {
                    ForEach(HabitCadence.allCases, id: \.self) { Text(cadenceLabel($0)).tag($0) }
                }
                .tint(CyberPalette.neonCyan)
            }
            if habit.cadence == .weekly {
                Stepper(value: Binding(get: { max(1, habit.weeklyTarget) },
                                       set: { habit.weeklyTarget = $0; commit() }), in: 1...7) {
                    Text(L("\(max(1, habit.weeklyTarget)) times a week", "每周 \(max(1, habit.weeklyTarget)) 次"))
                        .font(.system(size: 14))
                }
            }
            if let p = habit.project, !p.sections.isEmpty {
                HStack {
                    Text(L("Group", "分组")).font(.system(size: 14))
                    Spacer()
                    Picker(L("Group", "分组"), selection: Binding(
                        get: { p.sections.contains(habit.projectSection) ? habit.projectSection : "" },
                        set: { habit.projectSection = $0; commit() }
                    )) {
                        Text(L("No group", "不分组")).tag("")
                        ForEach(p.sections, id: \.self) { Text($0).tag($0) }
                    }
                    .tint(CyberPalette.neonCyan)
                }
            }
            Text(cadenceHint(habit.cadence))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .background(ProjectRowBackground())
    }

    // MARK: - Records

    @ViewBuilder
    private var recordsBlock: some View {
        if !checks.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(L("Log", "记录"))
                    .font(.system(size: 14, weight: .semibold))
                ForEach(checks.prefix(30)) { c in
                    HStack(spacing: 10) {
                        Text(markLabel(c))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(c.delta > 0 ? tint : CyberPalette.alert)
                            .frame(width: 54, alignment: .leading)
                        Text(c.memo.isEmpty ? L("—", "没写") : c.memo)
                            .font(.system(size: 13))
                            .foregroundStyle(c.memo.isEmpty ? Color.secondary : Color.primary)
                            .lineLimit(2)
                        Spacer(minLength: 6)
                        Text(dayLabel(c.day))
                            .font(.system(size: 12).monospacedDigit())
                            .foregroundStyle(.secondary)
                        Button {
                            withAnimation { HabitStore.void(c, in: ctx) }
                        } label: {
                            Image(systemName: "arrow.uturn.backward.circle")
                                .font(.system(size: 16))
                                .foregroundStyle(.primary.opacity(0.4))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(L("Undo", "撤销"))
                    }
                    .padding(.vertical, 4)
                }
            }
            .padding(14)
            .background(ProjectRowBackground())
        }
    }

    private func markLabel(_ c: HabitCheck) -> String {
        if c.delta > 0 { return habit.cadence == .weekly ? L("Once", "记一次") : L("Did it", "做到了") }
        return habit.cadence == .keep ? L("Break", "破戒") : L("Didn't", "没做到")
    }

    private func dayLabel(_ key: String) -> String {
        guard let d = DayKey.date(key) else { return key }
        let cal = Calendar.current
        if cal.isDateInToday(d) { return L("Today", "今天") }
        if cal.isDateInYesterday(d) { return L("Yesterday", "昨天") }
        return d.formatted(.dateTime.month(.defaultDigits).day().weekday(.abbreviated))
    }

    // MARK: - Saving

    private func commit() {
        habit.touch()
        try? ctx.save()
    }

    private func scheduleTouch() {
        edited = true
        touchTask?.cancel()
        touchTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1200))
            guard !Task.isCancelled else { return }
            habit.touch()
        }
    }
}
