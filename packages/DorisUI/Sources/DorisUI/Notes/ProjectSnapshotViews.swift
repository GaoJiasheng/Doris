import SwiftUI
import DorisCore

public extension Notification.Name {
    /// Posted when Today's "all projects" link is clicked: the host
    /// switches to its 项目 tab.
    static let dorisProjectsTabRequested = Notification.Name("doris.projectsTabRequested")
}

/// 今日 → 项目进展: one snapshot per project, cards on wide screens and
/// rows on the iPhone. Each card leads with its project's main module (see
/// `ProjectSnapshot`); a click opens the project.
public struct TodayProjectSnapshots: View {
    public enum Layout { case cards, rows }

    private let projects: [Folder]
    private let checks: [HabitCheck]
    private let reviews: [ReviewEntry]
    private let layout: Layout
    private let limit = 4

    @ObservedObject private var lang = LanguageSettings.shared
    @AppStorage("doris.today.projectSnapshots.collapsed") private var collapsed = false

    public init(projects: [Folder], checks: [HabitCheck], reviews: [ReviewEntry], layout: Layout) {
        self.projects = projects
        self.checks = checks
        self.reviews = reviews
        self.layout = layout
    }

    public var body: some View {
        // Re-read every minute so a review's time arriving shows up.
        TimelineView(.periodic(from: .now, by: 60)) { ctx in
            let snaps = ProjectSnapshot.forToday(projects: projects, checks: checks, reviews: reviews, now: ctx.date)
            if !snaps.isEmpty {
                let byID = Dictionary(uniqueKeysWithValues: projects.map { ($0.id, $0) })
                content(snaps, byID)
            }
        }
    }

    @ViewBuilder
    private func content(_ snaps: [ProjectSnapshot], _ byID: [UUID: Folder]) -> some View {
        let shown = Array(snaps.prefix(limit))
        VStack(alignment: .leading, spacing: 10) {
            header(count: snaps.count)
            if collapsed {
                collapsedRow(shown, byID)
            } else {
                switch layout {
                case .cards:
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 10, alignment: .top)], spacing: 10) {
                        ForEach(shown) { s in
                            if let p = byID[s.id] {
                                Button { open(s.id) } label: { ProjectSnapshotCard(snapshot: s, project: p) }
                                    .buttonStyle(.plain)
                            }
                        }
                    }
                case .rows:
                    VStack(spacing: 0) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { i, s in
                            if let p = byID[s.id] {
                                if i > 0 { Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 0.6).padding(.leading, 31) }
                                Button { open(s.id) } label: { ProjectSnapshotRow(snapshot: s, project: p) }
                                    .buttonStyle(.plain)
                            }
                        }
                    }
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.035)))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.primary.opacity(0.08), lineWidth: 0.6))
                }
                if snaps.count > limit {
                    Button { openAll() } label: {
                        Text(L("\(snaps.count - limit) more projects →", "还有 \(snaps.count - limit) 个项目 →"))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(ProjectTint.violet)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func header(count: Int) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "square.stack.3d.up")
                .font(.system(size: 13, weight: .black))
                .foregroundStyle(ProjectTint.violet)
            Text(L("PROJECTS", "项目进展"))
                .font(.system(size: 14, weight: .bold, design: .monospaced))
                .kerning(2)
                .foregroundStyle(ProjectTint.violet)
            Text("\(count)")
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundStyle(ProjectTint.violet.opacity(0.6))
            Rectangle().fill(ProjectTint.violet.opacity(0.18)).frame(height: 0.6)
            Button { openAll() } label: {
                Text(L("All", "全部"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { collapsed.toggle() }
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(collapsed ? -90 : 0))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(collapsed ? L("Expand", "展开") : L("Collapse", "收起"))
        }
    }

    /// Folded: one line of dots and headline numbers.
    private func collapsedRow(_ shown: [ProjectSnapshot], _ byID: [UUID: Folder]) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { collapsed = false }
        } label: {
            HStack(spacing: 14) {
                ForEach(shown) { s in
                    if let p = byID[s.id] {
                        HStack(spacing: 5) {
                            RoundedRectangle(cornerRadius: 2.5).fill(ProjectTint.color(for: p)).frame(width: 8, height: 8)
                            Text(SnapshotText.short(s))
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .foregroundStyle(s.needsAttention ? Color.primary : Color.secondary)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.035)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func open(_ id: UUID) {
        NotificationCenter.default.post(name: .dorisProjectTagTapped, object: id)
    }

    private func openAll() {
        NotificationCenter.default.post(name: .dorisProjectsTabRequested, object: nil)
    }
}

// MARK: - Card

/// The wide card: name + headline, the module's picture, the today line.
public struct ProjectSnapshotCard: View {
    let snapshot: ProjectSnapshot
    let project: Folder

    public init(snapshot: ProjectSnapshot, project: Folder) {
        self.snapshot = snapshot
        self.project = project
    }

    public var body: some View {
        let tint = ProjectTint.color(for: project)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                RoundedRectangle(cornerRadius: 3).fill(tint).frame(width: 9, height: 9)
                Text(SnapshotText.name(project))
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                SnapshotHero(snapshot: snapshot, size: 19)
            }
            SnapshotPicture(snapshot: snapshot, tint: tint, compact: false)
            Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 0.6)
            SnapshotTodayLine(snapshot: snapshot, tint: tint, size: 12)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.035)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(tint.opacity(0.28), lineWidth: 0.8))
        .opacity(snapshot.allDoneToday ? 0.6 : 1)
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - Row

/// The iPhone row: name + today line on the left, a small picture and the
/// headline on the right.
public struct ProjectSnapshotRow: View {
    let snapshot: ProjectSnapshot
    let project: Folder

    public init(snapshot: ProjectSnapshot, project: Folder) {
        self.snapshot = snapshot
        self.project = project
    }

    public var body: some View {
        let tint = ProjectTint.color(for: project)
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 3).fill(tint).frame(width: 9, height: 9)
            VStack(alignment: .leading, spacing: 3) {
                Text(SnapshotText.name(project))
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                SnapshotTodayLine(snapshot: snapshot, tint: tint, size: 12)
            }
            Spacer(minLength: 6)
            if snapshot.kind != .principles {
                SnapshotPicture(snapshot: snapshot, tint: tint, compact: true)
                SnapshotHero(snapshot: snapshot, size: 15)
                    .frame(minWidth: 40, alignment: .trailing)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .opacity(snapshot.allDoneToday ? 0.6 : 1)
        .contentShape(Rectangle())
    }
}

// MARK: - Pieces

/// The headline number with its small unit.
struct SnapshotHero: View {
    let snapshot: ProjectSnapshot
    let size: CGFloat
    @ObservedObject private var lang = LanguageSettings.shared

    var body: some View {
        if let (value, unit) = SnapshotText.hero(snapshot) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(size: size, weight: .bold, design: .rounded))
                    .monospacedDigit()
                if !unit.isEmpty {
                    Text(unit)
                        .font(.system(size: max(10, size * 0.55), weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            .fixedSize()
        }
    }
}

/// The module's picture: progress bar, seven-day squares, score bars or
/// today's principle.
struct SnapshotPicture: View {
    let snapshot: ProjectSnapshot
    let tint: Color
    let compact: Bool

    var body: some View {
        switch snapshot.kind {
        case .todos:
            if compact || snapshot.segments.isEmpty {
                bar(done: snapshot.todoDone, total: snapshot.todoTotal)
                    .frame(width: compact ? 54 : nil, height: compact ? 5 : 6)
            } else {
                segmented
            }
        case .habits:
            HStack(spacing: compact ? 3 : 5) {
                ForEach(Array(snapshot.habitDays.enumerated()), id: \.offset) { _, m in square(m) }
                if !compact {
                    Spacer(minLength: 0)
                    Text(L("last 7 days", "近 7 天"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
        case .review:
            HStack(alignment: .bottom, spacing: compact ? 3 : 5) {
                ForEach(Array(snapshot.reviewDays.enumerated()), id: \.offset) { i, v in
                    reviewBar(v, today: i == snapshot.reviewDays.count - 1)
                }
                if !compact {
                    Spacer(minLength: 0)
                    Text(L("\(snapshot.reviewsWritten) of 7 days", "7 天写了 \(snapshot.reviewsWritten) 篇"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(height: compact ? 14 : 26, alignment: .bottom)
        case .principles:
            if let p = snapshot.principle {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "quote.opening")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(tint)
                        .padding(.top, 3)
                    Text(p)
                        .font(.system(size: 13.5, weight: .medium, design: .rounded))
                        .lineLimit(2)
                }
            }
        }
    }

    private func bar(done: Int, total: Int) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.09))
                Capsule().fill(tint)
                    .frame(width: total == 0 ? 0 : max(3, geo.size.width * CGFloat(done) / CGFloat(total)))
            }
        }
    }

    /// One stretch per section, as wide as its share of the to-dos.
    private var segmented: some View {
        let segs = snapshot.segments
        let total = max(1, segs.reduce(0) { $0 + $1.total })
        return GeometryReader { geo in
            let gap: CGFloat = 4
            let usable = geo.size.width - gap * CGFloat(segs.count - 1)
            HStack(alignment: .top, spacing: gap) {
                ForEach(Array(segs.enumerated()), id: \.offset) { _, s in
                    VStack(alignment: .leading, spacing: 4) {
                        bar(done: s.done, total: s.total).frame(height: 6)
                        Text("\(s.name.isEmpty ? L("Other", "其他") : s.name) \(s.done)/\(s.total)")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .frame(width: max(18, usable * CGFloat(s.total) / CGFloat(total)), alignment: .leading)
                }
            }
        }
        .frame(height: 22)
    }

    @ViewBuilder
    private func square(_ m: ProjectSnapshot.DayMark) -> some View {
        let side: CGFloat = compact ? 7 : 15
        let r: CGFloat = compact ? 2 : 4
        let shape = RoundedRectangle(cornerRadius: r, style: .continuous)
        switch m {
        case .full:    shape.fill(tint).frame(width: side, height: side)
        case .partial: shape.fill(tint.opacity(0.42)).frame(width: side, height: side)
        case .missed:  shape.fill(CyberPalette.overdueAccent.opacity(0.35)).frame(width: side, height: side)
        case .empty:   shape.stroke(Color.primary.opacity(0.16), lineWidth: 1).frame(width: side, height: side)
        case .pending: shape.stroke(tint, style: StrokeStyle(lineWidth: 1.2, dash: [2.5, 2])).frame(width: side, height: side)
        }
    }

    @ViewBuilder
    private func reviewBar(_ v: Double?, today: Bool) -> some View {
        let w: CGFloat = compact ? 5 : 14
        let full: CGFloat = compact ? 14 : 26
        if let v {
            RoundedRectangle(cornerRadius: compact ? 1.5 : 3).fill(tint)
                .frame(width: w, height: max(3, full * CGFloat(snapshot.reviewHasScores ? v : 1)))
        } else if today && !snapshot.reviewDoneToday {
            RoundedRectangle(cornerRadius: compact ? 1.5 : 3)
                .stroke(tint, style: StrokeStyle(lineWidth: 1, dash: [2.5, 2]))
                .frame(width: w, height: full)
        } else {
            RoundedRectangle(cornerRadius: 1.5).fill(Color.primary.opacity(0.14)).frame(width: w, height: 3)
        }
    }
}

/// "过期 1 · 今天 2 · 下一步 …" — what the project still asks today.
struct SnapshotTodayLine: View {
    let snapshot: ProjectSnapshot
    let tint: Color
    let size: CGFloat
    @ObservedObject private var lang = LanguageSettings.shared

    var body: some View {
        let parts = snapshot.todayBits.map { piece($0) }
        parts.dropFirst().reduce(parts.first ?? Text("")) { $0 + Text("  ·  ").foregroundColor(.secondary.opacity(0.6)) + $1 }
            .font(.system(size: size))
            .lineLimit(1)
            .truncationMode(.tail)
    }

    private func piece(_ bit: ProjectSnapshot.TodayBit) -> Text {
        let dim = Color.secondary
        switch bit {
        case .overdue(let n):
            return Text(L("\(n) overdue", "过期 \(n)")).foregroundColor(CyberPalette.overdueAccent)
        case .dueToday(let n):
            return Text(L("\(n) today", "今天 \(n)")).foregroundColor(.primary)
        case .unscheduled(let n):
            return Text(L("\(n) unscheduled", "未排期 \(n)")).foregroundColor(dim)
        case .next(let t):
            return Text(L("Next ", "下一步 ")).foregroundColor(dim) + Text(t).foregroundColor(.primary)
        case .habitsLeft(let titles):
            return Text(L("Still to do: ", "还差：")).foregroundColor(dim)
                + Text(titles.joined(separator: L(", ", "、"))).foregroundColor(.primary)
        case .habitDots(let done, let total):
            let dots = total <= 5
                ? String(repeating: "●", count: done) + String(repeating: "○", count: max(0, total - done))
                : "\(done)/\(total)"
            return Text(L("Habits ", "打卡 ")).foregroundColor(dim) + Text(dots).foregroundColor(tint)
        case .weekly(let w):
            return Text("\(w.title) ").foregroundColor(.primary)
                + Text(L("this week \(w.done)/\(w.target)", "本周 \(w.done)/\(w.target)")).foregroundColor(dim)
        case .review(let minute, let done):
            if done { return Text(L("Review ✓", "复盘 ✓")).foregroundColor(CyberPalette.neonGreen) }
            if snapshot.reviewDueNow { return Text(L("Time to review", "该复盘了")).foregroundColor(tint) }
            if let minute {
                return Text(L("Review ", "复盘 ")).foregroundColor(dim)
                    + Text(String(format: "%02d:%02d", minute / 60, minute % 60)).foregroundColor(.primary)
            }
            return Text(L("Review tonight", "今晚复盘")).foregroundColor(dim)
        case .principle(let p):
            return Text(L("Principle: ", "原则：")).foregroundColor(dim) + Text(p).foregroundColor(.primary)
        case .empty:
            return Text(L("Nothing here yet", "还没有内容")).foregroundColor(dim)
        case .allDone:
            return Text(L("All done for today ✓", "今天都做完了 ✓")).foregroundColor(CyberPalette.neonGreen)
        }
    }
}

@MainActor
enum SnapshotText {
    static func name(_ p: Folder) -> String {
        p.name.isEmpty ? L("Untitled", "未命名") : p.name
    }

    /// Headline number and its unit, by the leading module.
    static func hero(_ s: ProjectSnapshot) -> (String, String)? {
        switch s.kind {
        case .todos:
            return s.todoTotal == 0 ? ("—", "") : ("\(s.percent)%", "")
        case .habits:
            if s.streak > 0 { return ("\(s.streak)", L("day streak", "天连续")) }
            if let w = s.weekly { return ("\(w.done)/\(w.target)", L("this week", "本周")) }
            return ("\(s.habitsDoneToday)/\(s.habitCount)", L("today", "今天"))
        case .review:
            if s.reviewHasScores, let score = s.latestScore {
                return (String(format: "%.1f", score), "/10")
            }
            return ("\(s.reviewsWritten)/7", L("days", "天"))
        case .principles:
            return nil
        }
    }

    /// For the folded line.
    static func short(_ s: ProjectSnapshot) -> String {
        guard let (v, unit) = hero(s) else { return L("Principle", "原则") }
        switch s.kind {
        case .habits where s.streak > 0: return L("\(v)d", "\(v)天")
        case .review where unit == "/10": return v
        default: return v
        }
    }
}
