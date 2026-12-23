import SwiftUI

/// Where a page's "how do I hook things up to this?" hint points: one
/// section of the website's guide (https://doris.gavin.pub/guide).
public enum GuideTopic: String, CaseIterable, Sendable {
    case today, todos, projects, events, stats

    /// The guide page, at this topic's section.
    public var url: URL {
        URL(string: "https://doris.gavin.pub/guide#\(anchor)")!
    }

    private var anchor: String {
        switch self {
        case .today, .todos: return "mcp"
        case .projects: return "projects"
        case .events: return "events"
        case .stats: return "stats"
        }
    }

    /// One line on what can feed this page. The iPhone wording says the
    /// hooking-up happens on the Mac — agents don't run on the phone.
    @MainActor public var line: String {
        #if os(macOS)
        switch self {
        case .today:
            return L("Claude Code and Codex can add to-dos and tell you what's left today.",
                     "Claude Code、Codex 可以帮你记待办、看今天还剩什么。")
        case .todos:
            return L("Tell your agent \"remind me to…\" and the to-do lands here.",
                     "对 agent 说「记一下……」，待办就会出现在这里。")
        case .projects:
            return L("Agents can start projects and add to-dos to them too.",
                     "agent 也能建项目、往项目里加待办。")
        case .events:
            return L("Claude Code and Codex finishing a task, or a script calling doris notify, shows up here.",
                     "Claude Code、Codex 干完活，或脚本调用 doris notify，都会出现在这里。")
        case .stats:
            return L("Token usage is read from Claude Code, Codex and LM Studio logs on this Mac.",
                     "Token 用量读自这台 Mac 上 Claude Code、Codex、LM Studio 的日志。")
        }
        #else
        switch self {
        case .today, .todos:
            return L("Connect Claude Code or Codex on your Mac and what they add shows up here.",
                     "在 Mac 上接入 Claude Code、Codex，它们记的待办会同步到这里。")
        case .projects:
            return L("Agents on your Mac can start projects and add to-dos to them.",
                     "Mac 上的 agent 也能建项目、往项目里加待办。")
        case .events:
            return L("Claude Code and Codex on your Mac, and the doris CLI, send their notices here.",
                     "Mac 上的 Claude Code、Codex 和 doris 命令行发来的通知都在这里。")
        case .stats:
            return L("Token usage comes from the agents' logs on your Macs.",
                     "Token 用量来自你 Mac 上各个 agent 的日志。")
        }
        #endif
    }

    /// Whether the hint was closed on this page (per device).
    fileprivate var hiddenKey: String { "doris.guideHint.hidden.\(rawValue)" }
}

/// "接入手册 ↗" — a small link to the guide.
public struct GuideLink: View {
    let topic: GuideTopic
    @ObservedObject private var lang = LanguageSettings.shared

    public init(topic: GuideTopic) { self.topic = topic }

    public var body: some View {
        Link(destination: topic.url) {
            HStack(spacing: 3) {
                Text(L("Guide", "接入手册"))
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 9, weight: .semibold))
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(CyberPalette.neonCyan)
        }
        .buttonStyle(.plain)
        .help(topic.url.absoluteString)
    }
}

/// A quiet, one-line hint at the edge of a page: what can feed it, a
/// link to the guide and — on the Mac — a button straight to the setting.
/// Closable; once closed it stays closed on this device.
public struct GuideHint: View {
    let topic: GuideTopic
    let connect: (() -> Void)?
    @AppStorage private var hidden: Bool
    @ObservedObject private var lang = LanguageSettings.shared

    /// - Parameter connect: opens the matching setting ("去接入"); leave
    ///   out where there's nothing to switch on.
    public init(topic: GuideTopic, connect: (() -> Void)? = nil) {
        self.topic = topic
        self.connect = connect
        _hidden = AppStorage(wrappedValue: false, topic.hiddenKey)
    }

    public var body: some View {
        if !hidden {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(CyberPalette.neonCyan.opacity(0.8))
                Text(topic.line)
                    .font(.system(size: 12))
                    .foregroundStyle(.primary.opacity(0.55))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                if let connect {
                    Button(action: connect) {
                        Text(L("Set up", "去接入"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(CyberPalette.neonCyan)
                    }
                    .buttonStyle(.plain)
                }
                GuideLink(topic: topic)
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { hidden = true }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.primary.opacity(0.35))
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("Hide this hint", "隐藏这条提示"))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.7)
            )
            .transition(.opacity)
        }
    }
}
