import SwiftUI
import SwiftData
import DorisCore
import DorisUI

/// What projects add to the Today surfaces (the main window / notch popup
/// Today tab, the desktop card): today's principle, today's habits and —
/// in the evening — the review prompt. Hidden while a meeting or a screen
/// share is on, if the user keeps that setting on.
///
/// `top` is the principle + habits (shown above the existing Today
/// content); `bottom` is the review prompt (below it).
struct ProjectTodayBlocks: View {
    enum Part { case top, bottom }
    enum Style { case regular, compact }

    let part: Part
    var style: Style = .regular
    @ObservedObject private var privacy = ProjectPrivacy.shared
    @ObservedObject private var lang = LanguageSettings.shared
    @Query(filter: #Predicate<Folder> { $0.isProject }) private var folders: [Folder]

    private var live: [Folder] { ProjectEdit.live(folders) }

    var body: some View {
        if !privacy.shouldHide && !live.isEmpty {
            switch part {
            case .top:
                VStack(alignment: .leading, spacing: style == .compact ? 10 : 16) {
                    PrinciplesCarousel(projects: live, style: style)
                    TodayHabitsSection(projects: live, style: style)
                }
            case .bottom:
                // Re-checked every minute: the card appears at the
                // reminder time without anything else changing.
                TimelineView(.periodic(from: .now, by: 60)) { ctx in
                    TonightReviewCards(projects: live, now: ctx.date, style: style)
                }
            }
        }
    }
}

// MARK: - 原则

private struct PrinciplesCarousel: View {
    let projects: [Folder]
    let style: ProjectTodayBlocks.Style
    @State private var index = 0

    private var items: [(Folder, String)] {
        projects.compactMap { p in
            guard p.principlesEnabled, p.principlesOnToday, let line = p.principle(on: Date()) else { return nil }
            return (p, line)
        }
    }

    var body: some View {
        let list = items
        if !list.isEmpty {
            let i = min(index, list.count - 1)
            let (project, line) = list[i]
            let compact = style == .compact
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(L("PRINCIPLE · \(project.name)", "原则 · \(project.name)"))
                        .font(.system(size: compact ? 9.5 : 10.5, weight: .bold, design: .monospaced))
                        .kerning(1.2)
                        .foregroundStyle(ProjectTint.violet)
                        .lineLimit(1)
                    Spacer()
                    if list.count > 1 {
                        HStack(spacing: 5) {
                            ForEach(0..<list.count, id: \.self) { k in
                                Button { index = k } label: {
                                    Circle()
                                        .fill(k == i ? ProjectTint.violet : ProjectTint.violet.opacity(0.3))
                                        .frame(width: 6, height: 6)
                                        .padding(2)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                Text(line)
                    .font(.system(size: compact ? 12.5 : 15, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, compact ? 10 : 14)
            .padding(.vertical, compact ? 8 : 12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(ProjectTint.violet.opacity(0.09)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(ProjectTint.violet.opacity(0.3), lineWidth: 0.8))
            .contentShape(Rectangle())
            .onTapGesture {
                if list.count > 1 { index = (i + 1) % list.count }
            }
            .contextMenu {
                Button(L("Open project", "打开项目")) { ProjectRouter.shared.open(project.id) }
            }
        }
    }
}

// MARK: - 今日习惯

private struct TodayHabitsSection: View {
    let projects: [Folder]
    let style: ProjectTodayBlocks.Style
    @Environment(\.modelContext) private var ctx
    @Query(filter: #Predicate<HabitCheck> { $0.voidedAt == nil }) private var checks: [HabitCheck]

    private var habits: [Note] {
        projects.filter(\.habitsEnabled).flatMap { ProjectEdit.ordered($0.habits) }
    }

    var body: some View {
        let all = habits
        if !all.isEmpty {
            let byHabit = ProjectEdit.checksByHabit(checks)
            let stats = Dictionary(uniqueKeysWithValues: all.map {
                ($0.id, HabitStats.compute(habit: $0, checks: byHabit[$0.id] ?? []))
            })
            let counted = all.filter { $0.cadence != .whenever }
            let whenever = all.filter { $0.cadence == .whenever }
            let ok = counted.filter { stats[$0.id]?.satisfiedToday == true }.count
            let compact = style == .compact

            VStack(alignment: .leading, spacing: compact ? 6 : 8) {
                HStack(spacing: 8) {
                    Image(systemName: "circle.dashed")
                        .font(.system(size: compact ? 10 : 13, weight: .black))
                        .foregroundStyle(CyberPalette.neonCyan)
                    Text(L("TODAY'S HABITS", "今日习惯"))
                        .font(.system(size: compact ? 10 : 14, weight: .bold, design: .monospaced))
                        .kerning(compact ? 1.2 : 2)
                        .foregroundStyle(CyberPalette.neonCyan)
                    if !counted.isEmpty {
                        Text("\(ok) / \(counted.count)")
                            .font(.system(size: compact ? 10 : 13, weight: .bold, design: .monospaced))
                            .foregroundStyle(CyberPalette.neonCyan.opacity(0.65))
                    }
                    Rectangle().fill(CyberPalette.neonCyan.opacity(0.2)).frame(height: 0.6)
                }
                if !counted.isEmpty {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                        ForEach(counted) { h in
                            if let s = stats[h.id] { cell(h, s, compact: compact) }
                        }
                    }
                }
                if !whenever.isEmpty {
                    HStack(spacing: 6) {
                        Text(L("Came up today?", "今天遇到了？"))
                            .font(.system(size: compact ? 10 : 11.5))
                            .foregroundStyle(.primary.opacity(0.5))
                        ForEach(whenever) { h in
                            if let s = stats[h.id] { wheneverChip(h, s, compact: compact) }
                        }
                    }
                }
            }
        }
    }

    private func cell(_ h: Note, _ s: HabitStats, compact: Bool) -> some View {
        Button { HabitStore.primaryTap(h, in: ctx) } label: {
            HStack(spacing: 8) {
                HabitRing(state: s.today, size: compact ? 13 : 15)
                Text(h.title)
                    .font(.system(size: compact ? 11 : 12.5))
                    .foregroundStyle(s.satisfiedToday ? Color.primary.opacity(0.55) : Color.primary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(s.summary(for: h))
                    .font(.system(size: compact ? 9.5 : 10.5))
                    .foregroundStyle(HabitText.summaryTint(h, s))
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.horizontal, compact ? 7 : 9)
            .padding(.vertical, compact ? 5 : 7)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(CyberPalette.neonCyan.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(CyberPalette.neonCyan.opacity(0.12), lineWidth: 0.8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(HabitText.primaryHelp(h))
        .contextMenu {
            if let p = h.project {
                Button(L("Open project", "打开项目")) { ProjectRouter.shared.open(p.id) }
            }
        }
    }

    private func wheneverChip(_ h: Note, _ s: HabitStats, compact: Bool) -> some View {
        let marked = s.today != .empty
        let tint = s.today == .missed ? CyberPalette.neonPink : CyberPalette.neonCyan
        return Button { HabitStore.primaryTap(h, in: ctx) } label: {
            HStack(spacing: 4) {
                if marked {
                    Image(systemName: s.today == .missed ? "xmark" : "checkmark")
                        .font(.system(size: 8, weight: .bold))
                }
                Text(h.title).font(.system(size: compact ? 10 : 11)).lineLimit(1)
            }
            .foregroundStyle(marked ? tint : Color.primary.opacity(0.75))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(marked ? tint.opacity(0.14) : Color.primary.opacity(0.06)))
            .overlay(Capsule().stroke(marked ? tint.opacity(0.4) : Color.primary.opacity(0.12), lineWidth: 0.6))
            .fixedSize()
        }
        .buttonStyle(.plain)
        .help(marked ? L("Click to undo", "再点撤销") : L("Did it — right-click for didn't", "做到了 · 右键可记没做到"))
        .contextMenu {
            Button(L("Did it", "做到了")) { HabitStore.mark(h, delta: 1, in: ctx) }
            Button(L("Didn't", "没做到")) { HabitStore.mark(h, delta: -1, in: ctx) }
        }
    }
}

// MARK: - 今晚复盘

private struct TonightReviewCards: View {
    let projects: [Folder]
    let now: Date
    let style: ProjectTodayBlocks.Style
    @Query(filter: #Predicate<ReviewEntry> { $0.deletedAt == nil }) private var entries: [ReviewEntry]

    var body: some View {
        let due = projects.filter { ProjectEdit.reviewDue($0, entries: entries, now: now) }
        if !due.isEmpty {
            VStack(spacing: 8) {
                ForEach(due) { p in card(p) }
            }
        }
    }

    private func card(_ p: Folder) -> some View {
        let compact = style == .compact
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L("Tonight's review · \(p.name)", "今晚复盘 · \(p.name)"))
                    .font(.system(size: compact ? 11.5 : 13, weight: .bold))
                    .lineLimit(1)
                Text(L("About two minutes", "约 2 分钟"))
                    .font(.system(size: compact ? 10 : 11))
                    .foregroundStyle(.primary.opacity(0.6))
            }
            Spacer(minLength: 6)
            NeonButton(title: L("Start", "开始"), tint: CyberPalette.neonPink, filled: true) {
                ReviewWindowController.shared.show(projectID: p.id)
            }
        }
        .padding(.horizontal, compact ? 10 : 12)
        .padding(.vertical, compact ? 8 : 11)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(CyberPalette.neonPink.opacity(0.12)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(CyberPalette.neonPink.opacity(0.4), lineWidth: 0.8))
    }
}
