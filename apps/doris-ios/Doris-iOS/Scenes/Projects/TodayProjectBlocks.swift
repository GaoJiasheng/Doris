import SwiftUI
import SwiftData
import DorisCore
import DorisUI

// The 项目 blocks on 今日: the 原则 card, 今日习惯, and 今晚复盘.

// MARK: - 原则

/// Today's principle of each live project that shows them on 今日 — one
/// page per project, swiped sideways when there are several.
struct TodayPrinciplesCard: View {
    let projects: [Folder]
    @ObservedObject private var lang = LanguageSettings.shared
    @State private var pageIndex = 0

    private var pages: [(project: Folder, text: String)] {
        projects.compactMap { p in p.principle(on: Date()).map { (p, $0) } }
    }

    private func pageView(_ project: Folder, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Principle · \(project.displayName)", "原则 · \(project.displayName)"))
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .kerning(1)
                .foregroundStyle(project.tint)
                .lineLimit(1)
            Text(text)
                .font(.system(size: 17, weight: .semibold, design: .rounded))
                .foregroundStyle(.primary)
                .lineLimit(3)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 2)
        .contentShape(Rectangle())
        .onTapGesture { ProjectRouter.shared.open(project.id) }
    }

    var body: some View {
        let pages = self.pages
        if !pages.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                if pages.count == 1 {
                    pageView(pages[0].project, pages[0].text)
                } else {
                    TabView(selection: $pageIndex) {
                        ForEach(Array(pages.enumerated()), id: \.offset) { i, item in
                            pageView(item.project, item.text)
                                .frame(maxHeight: .infinity, alignment: .topLeading)
                                .tag(i)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    .frame(height: 88)
                }
                if pages.count > 1 {
                    HStack(spacing: 5) {
                        ForEach(0..<pages.count, id: \.self) { i in
                            Circle()
                                .fill(i == pageIndex ? ProjectStyle.violet : Color.primary.opacity(0.2))
                                .frame(width: 5, height: 5)
                        }
                    }
                }
            }
            .padding(14)
            .background {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(ProjectStyle.violet.opacity(0.08))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(ProjectStyle.violet.opacity(0.35), lineWidth: 0.8)
                    )
            }
        }
    }
}

// MARK: - 今日习惯

/// The habits of live projects with habits on: a two-column grid of the
/// ones counted every day (ring + title + summary), and the 遇到时 ones as
/// chips under it.
struct TodayHabitsSection: View {
    let habits: [Note]
    let checks: [HabitCheck]
    var columns: [GridItem]
    var onOpen: (Note) -> Void

    @Environment(\.modelContext) private var ctx
    @ObservedObject private var lang = LanguageSettings.shared

    var body: some View {
        let byHabit = checks.byHabit()
        let counted = habits.filter { $0.cadence != .whenever }
        let whenever = habits.filter { $0.cadence == .whenever }
        let stats = Dictionary(uniqueKeysWithValues: habits.map {
            ($0.id, HabitStats.compute(habit: $0, checks: byHabit[$0.id] ?? []))
        })
        let satisfied = counted.filter { stats[$0.id]?.satisfiedToday == true }.count

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "circle.circle")
                    .font(.system(size: 13, weight: .black))
                    .foregroundStyle(CyberPalette.neonCyan)
                Text(L("HABITS", "今日习惯"))
                    .font(.system(size: 14, weight: .bold, design: .monospaced))
                    .foregroundStyle(CyberPalette.neonCyan)
                    .kerning(2)
                if !counted.isEmpty {
                    Text("\(satisfied) / \(counted.count)")
                        .font(.system(size: 13, weight: .semibold, design: .monospaced).monospacedDigit())
                        .foregroundStyle(CyberPalette.neonCyan.opacity(0.7))
                }
                Rectangle()
                    .fill(CyberPalette.neonCyan.opacity(0.18))
                    .frame(height: 0.6)
            }
            if !counted.isEmpty {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(counted) { h in
                        if let s = stats[h.id] { cell(h, s) }
                    }
                }
            }
            if !whenever.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("Did these come up today?", "今天遇到了？"))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    FlowChips(items: whenever) { h in
                        chip(h, stats[h.id]?.today ?? .empty)
                    }
                }
            }
        }
    }

    private func cell(_ h: Note, _ s: HabitStats) -> some View {
        HStack(spacing: 10) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { HabitStore.primaryTap(h, in: ctx) }
            } label: {
                HabitRing(state: s.today, tint: h.project?.tint ?? CyberPalette.neonCyan, size: 24)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("Check \(h.title)", "打卡 \(h.title)"))
            Button { onOpen(h) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(h.title.isEmpty ? L("Untitled", "无标题") : h.title)
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(s.satisfiedToday && h.cadence != .keep ? Color.primary.opacity(0.55) : Color.primary)
                        .lineLimit(1)
                    Text(s.summary(for: h))
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(summaryColor(h, s))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(ProjectRowBackground(tint: CyberPalette.neonCyan))
    }

    private func summaryColor(_ h: Note, _ s: HabitStats) -> Color {
        if h.cadence == .keep { return s.today == .missed ? CyberPalette.alert : ProjectStyle.orange }
        return s.satisfiedToday ? CyberPalette.neonCyan : .primary.opacity(0.45)
    }

    private func chip(_ h: Note, _ today: HabitDayState) -> some View {
        let tint: Color = today == .done ? CyberPalette.neonCyan : today == .missed ? CyberPalette.alert : .primary.opacity(0.6)
        return Button {
            withAnimation(.easeInOut(duration: 0.15)) { HabitStore.primaryTap(h, in: ctx) }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: today == .done ? "checkmark.circle.fill"
                      : today == .missed ? "xmark.circle.fill" : "circle")
                    .font(.system(size: 12))
                Text(h.title.isEmpty ? L("Untitled", "无标题") : h.title)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Capsule().fill(tint.opacity(0.1)))
            .overlay(Capsule().strokeBorder(tint.opacity(0.35), lineWidth: 0.7))
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { HabitStore.mark(h, delta: 1, in: ctx) } label: {
                Label(L("Did it", "做到了"), systemImage: "checkmark.circle")
            }
            Button { HabitStore.mark(h, delta: -1, in: ctx) } label: {
                Label(L("Didn't", "没做到"), systemImage: "xmark.circle")
            }
            Button { onOpen(h) } label: {
                Label(L("Open", "打开"), systemImage: "arrow.up.right")
            }
        }
    }
}

/// Wrapping row of chips.
struct FlowChips<Item: Identifiable, Content: View>: View {
    let items: [Item]
    @ViewBuilder var content: (Item) -> Content

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(items) { content($0) }
        }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width {
                x = 0; y += rowHeight + spacing; rowHeight = 0
            }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: min(maxX, width), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX; y += rowHeight + spacing; rowHeight = 0
            }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

// MARK: - 今晚复盘

/// One card per project whose review is still to do today, from its
/// reminder time (18:00 when the reminder is off).
struct TodayReviewCards: View {
    let projects: [Folder]
    let reviews: [ReviewEntry]
    var onStart: (Folder) -> Void
    @ObservedObject private var lang = LanguageSettings.shared

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let due = Self.due(projects, reviews: reviews, now: context.date)
            if !due.isEmpty {
                VStack(spacing: 8) {
                    ForEach(due) { p in card(p) }
                }
            }
        }
    }

    static func due(_ projects: [Folder], reviews: [ReviewEntry], now: Date) -> [Folder] {
        let today = DayKey.of(now)
        let c = Calendar.current.dateComponents([.hour, .minute], from: now)
        let minute = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        return projects.filter { p in
            guard p.isLiveProject, p.reviewEnabled else { return false }
            guard !reviews.contains(where: { $0.projectID == p.id && $0.day == today }) else { return false }
            let from = p.reviewReminderMinute >= 0 ? p.reviewReminderMinute : 18 * 60
            return minute >= from
        }
    }

    private func card(_ p: Folder) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "moon.stars.fill")
                .font(.system(size: 18))
                .foregroundStyle(CyberPalette.neonPink)
            VStack(alignment: .leading, spacing: 2) {
                Text(L("Tonight's review · \(p.displayName)", "今晚复盘 · \(p.displayName)"))
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                Text(L("About two minutes", "约 2 分钟"))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 6)
            Button { onStart(p) } label: {
                Text(L("Start", "开始"))
                    .font(.system(size: 14, weight: .bold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 7)
                    .foregroundStyle(.black.opacity(0.85))
                    .background(Capsule().fill(CyberPalette.neonPink))
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(CyberPalette.neonPink.opacity(0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(CyberPalette.neonPink.opacity(0.35), lineWidth: 0.8)
                )
        }
    }
}
