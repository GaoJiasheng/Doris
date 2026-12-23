import AppKit
import SwiftUI
import DorisCore
import DorisUI

/// Stand-alone settings panel. Lives outside the menu-bar avatar so the
/// pickers and bindings table can be a regular floating window the user
/// can click around in.
///
/// Styling: matches the dropdown panel + main window — adaptive cyber
/// gradient (dark / light), no vibrancy, no HUD chrome. The previous
/// `.hudWindow` style mask is what gave the window that frosted-glass /
/// dark translucent look the user complained about.
/// A settings section that can be opened directly — from the pages' guide
/// hints and from `doris://settings/<section>` links (the website's guide).
enum SettingsSection: String {
    case integrations, agents

    init?(path: String) {
        let key = path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        switch key {
        case "integrations", "notifications", "hooks": self = .integrations
        case "agents", "mcp": self = .agents
        default: return nil
        }
    }
}

/// The section the settings window should scroll to next.
final class SettingsFocus: ObservableObject {
    static let shared = SettingsFocus()
    @Published var target: SettingsSection?
}

@MainActor
final class SettingsWindowController {
    static let shared = SettingsWindowController()
    private var window: NSPanel?

    /// Open settings scrolled to `section`.
    func show(section: SettingsSection) {
        show()
        // After the window (and its scroll view) is up.
        DispatchQueue.main.async { SettingsFocus.shared.target = section }
    }

    func show() {
        if let existing = window {
            existing.title = L("Doris · Settings", "Doris · 设置")
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let panel = NSPanel(
            // Compact size — was 660pt tall with a lot of empty bottom
            // space. 560 fits the four sections snugly with breathing
            // room for one more binding row.
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 560),
            // Plain titled panel — no `.hudWindow` (that style mask
            // gave us the dark vibrancy / frosted-glass look).
            // `.fullSizeContentView` lets the SwiftUI content extend
            // under the title bar so our `CyberPalette.backdrop`
            // gradient fills the whole window including the title-bar
            // strip. Without this the titlebar would render as either
            // empty (with `titlebarAppearsTransparent = true`) or as
            // the system's default light-gray vibrancy bar.
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: true
        )
        panel.title = L("Doris · Settings", "Doris · 设置")
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        // Solid window — let the SwiftUI backdrop (`CyberPalette.backdrop`)
        // paint the actual color so it follows Dark / Light theme. The
        // window itself is just a transparent titlebar host.
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.titlebarAppearsTransparent = true
        // Hide the title text but keep the close button — titlebar
        // becomes a translucent strip over the gradient with just the
        // traffic-light buttons. (Title text on the cyber gradient
        // looks awkward; the window is small enough that "this is
        // settings" is implicit.)
        panel.titleVisibility = .hidden

        let rootView = SettingsRoot()
        let host = NSHostingController(rootView: rootView)
        host.view.wantsLayer = true
        // Strip any NSVisualEffectView SwiftUI / AppKit might layer
        // underneath. Defense in depth — the styleMask change should
        // already cover it.
        DispatchQueue.main.async { stripVisualEffects(from: host.view) }
        panel.contentViewController = host
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = panel
    }

    func close() {
        window?.orderOut(nil)
    }
}

/// Recursively hide any `NSVisualEffectView` inside the host's view tree.
/// macOS sometimes inserts these as backing material for hosted SwiftUI
/// content; once hidden the cyber-gradient background paints unimpeded.
private func stripVisualEffects(from view: NSView) {
    for sub in view.subviews {
        if let vfx = sub as? NSVisualEffectView { vfx.isHidden = true }
        else { stripVisualEffects(from: sub) }
    }
}

/// Wrapper that paints the adaptive cyber backdrop behind the actual
/// settings content and applies the theme's color scheme to the whole
/// subtree. Pulled out so it can be re-rendered when theme changes.
private struct SettingsRoot: View {
    @ObservedObject private var theme = ThemeSettings.shared

    var body: some View {
        ZStack(alignment: .top) {
            // Same `CyberPalette.backdrop` the dropdown panel and main
            // window use — adaptive (dark = deep purple, light = cream),
            // honors `preferredColorScheme` further down.
            CyberPalette.backdrop
                .ignoresSafeArea()
            // Pad the top so the traffic-light buttons don't overlap
            // the first section. Title-bar buttons sit ~6pt down from
            // the top and are ~14pt tall, so 22pt clears them with a
            // little breathing room without wasting space.
            AppearanceSettingsView()
                .padding(.top, 22)
        }
        // Explicit frame is required: when SwiftUI is hosted via
        // NSHostingController inside an NSPanel, removing the frame
        // makes the gradient collapse to 0×0 and the ScrollView
        // shrinks to content size — the window ends up showing only
        // the title-bar strip. Match the panel's content rect.
        .frame(width: 540, height: 540)
        .preferredColorScheme(theme.mode.colorScheme)
    }
}

private struct AppearanceSettingsView: View {
    @ObservedObject var settings = AppearanceSettings.shared
    @ObservedObject var voice = VoiceSettings.shared
    @ObservedObject var lang = LanguageSettings.shared
    @ObservedObject var theme = ThemeSettings.shared
    @ObservedObject var sync = SyncSettings.shared
    @ObservedObject var integrations = IntegrationsRegistry.shared
    @ObservedObject var avatarSettings = AvatarSettings.shared
    @ObservedObject var desktopPanel = DesktopPanelSettings.shared
    @ObservedObject var projectPrivacy = ProjectPrivacy.shared
    /// Drives the character-pack picker in `appearanceSection`. Switching a
    /// pack re-skins the avatar, portrait, notch mark, app icon, and theme.
    @ObservedObject var packStore = CharacterPackStore.shared
    /// Toggled by the "Install CLI…" button on a .missingCLI integration
    /// row — presents the InstallCLIWizardView as a sheet so the user
    /// can finish the wizard without leaving Settings. On dismiss we
    /// re-poll the registry so the row flips out of .missingCLI
    /// automatically once the symlink is in place.
    @State private var showInstallWizard = false
    @AppStorage(AgentSettings.allowWritesKey) private var agentAllowWrites = true
    @AppStorage(AgentSettings.writeHintsKey) private var agentWriteHints = false
    @State private var copiedAgentConfig = false
    /// A register / unregister that failed, shown instead of failing silently.
    @State private var integrationError: String?
    @ObservedObject private var focus = SettingsFocus.shared
    /// The section just jumped to, briefly highlighted.
    @State private var highlighted: SettingsSection?

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            // Order: theme / language / appearance are the everyday
            // tweaks at the top. Integrations / Voice / Sync sit at
            // the bottom as the "set once, forget" infrastructure
            // tier — burying them keeps the scroll anchored on what
            // you actually touch each day.
            VStack(alignment: .leading, spacing: 14) {
                themeSection
                Divider().overlay(Color.primary.opacity(0.08))
                languageSection
                Divider().overlay(Color.primary.opacity(0.08))
                appearanceSection
                Divider().overlay(Color.primary.opacity(0.08))
                windowSection
                Divider().overlay(Color.primary.opacity(0.08))
                projectsSection
                Divider().overlay(Color.primary.opacity(0.08))
                NotchStatsSettingsSection()
                Divider().overlay(Color.primary.opacity(0.08))
                integrationsSection
                    .id(SettingsSection.integrations)
                    .modifier(FocusHighlight(on: highlighted == .integrations))
                Divider().overlay(Color.primary.opacity(0.08))
                agentsSection
                    .id(SettingsSection.agents)
                    .modifier(FocusHighlight(on: highlighted == .agents))
                Divider().overlay(Color.primary.opacity(0.08))
                voiceSection
                Divider().overlay(Color.primary.opacity(0.08))
                syncSection
                // Anchored at the very bottom of the scroll: the build
                // identity. Tracks project.yml via Bundle.main so it
                // never goes stale.
                versionFooter
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 6)
        }
        .scrollContentBackground(.hidden)
        .onChange(of: focus.target) { _, target in
            guard let target else { return }
            withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(target, anchor: .top) }
            highlighted = target
            focus.target = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                withAnimation(.easeOut(duration: 0.5)) { if highlighted == target { highlighted = nil } }
            }
        }
        }
        // Re-poll provider statuses every time the panel appears so
        // the user sees fresh "已注册" / "未注册" pills (e.g. after
        // editing ~/.claude/settings.json by hand outside Doris).
        .task { await integrations.refresh() }
        .alert(L("Couldn't change the integration", "没能完成接入设置"),
               isPresented: Binding(get: { integrationError != nil }, set: { if !$0 { integrationError = nil } })) {
            Button(L("OK", "好")) { integrationError = nil }
        } message: {
            Text(integrationError ?? "")
        }
        .sheet(isPresented: $showInstallWizard) {
            InstallCLIWizardView {
                showInstallWizard = false
                Task { await integrations.refresh() }
            }
        }
    }

    // MARK: - Sync

    /// Sync section — mirrors the iOS Settings → Sync tab. Status banner
    /// at the top reflects the same `SyncSettings.shared` state that
    /// drives the toolbar sync pill, so the two surfaces always agree.
    private var syncSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Sync", "同步"))
                .font(.headline)
                .foregroundStyle(.primary)

            SyncStatusBanner()

            HStack {
                Text(L("Use iCloud sync", "使用 iCloud 同步"))
                    .frame(width: 160, alignment: .leading)
                    .foregroundStyle(.primary)
                Toggle("", isOn: $sync.cloudKitEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                Spacer()
            }

            HStack {
                Text(L("Auto-sync every minute", "每分钟自动同步"))
                    .frame(width: 160, alignment: .leading)
                    .foregroundStyle(.primary)
                Toggle("", isOn: $sync.autoSyncEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                Spacer()
            }

            SyncNowRow()

            Text(L(
                "Sync Now saves your changes and checks that iCloud is reachable; \"Last synced\" only updates when both succeed. Restart Doris after turning iCloud on or off.",
                "「立即同步」会保存改动并确认 iCloud 可以连上，两步都成功才会更新「上次同步」时间。开关 iCloud 后需重启 Doris 才能生效。"
            ))
            .font(.caption)
            .foregroundStyle(.primary.opacity(0.6))
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Integrations

    /// "应用集成" — show each registered IntegrationProvider as a row
    /// with current status + an action button. Bound to the shared
    /// `IntegrationsRegistry`, which already debounces filesystem
    /// reads to the explicit `refresh()` we call in `.task`.
    private var integrationsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(L("App integrations", "应用集成"))
                    .font(.headline)
                    .foregroundStyle(.primary)
                if integrations.isRefreshing {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.7)
                }
                Spacer()
                GuideLink(topic: .events)
            }
            Text(L(
                "Route task-completion notifications from Claude Code and Codex through Doris instead of the system Notification Center.",
                "把 Claude Code 和 Codex 的「任务完成」通知改走 Doris，绕过系统通知中心。"
            ))
            .font(.caption)
            .foregroundStyle(.primary.opacity(0.6))
            .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 8) {
                ForEach(integrations.providers, id: \.id) { provider in
                    integrationRow(provider)
                }
            }
        }
    }

    // MARK: - Agents (MCP)

    /// "Agent 接入" — register Doris as an MCP server with the agents on
    /// this Mac, and decide what they may do.
    private var agentsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L("Agents (MCP)", "Agent 接入(MCP)"))
                    .font(.headline)
                    .foregroundStyle(.primary)
                Spacer()
                GuideLink(topic: .todos)
            }
            Text(L(
                "Let AI agents on this Mac read and update your tasks and projects — \"add a to-do\", \"what's left today\", \"start a project for the move\", ticking off steps as they work. Nothing can be deleted, and every change shows in the notch.",
                "让这台 Mac 上的 AI agent 读写你的待办和项目：「记一个待办」「今天还剩什么」「建个搬家项目」，边干活边勾掉步骤。不能删除任何东西，每次改动都会在刘海提示。"
            ))
            .font(.caption)
            .foregroundStyle(.primary.opacity(0.6))
            .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 8) {
                ForEach(integrations.mcpProviders, id: \.id) { provider in
                    integrationRow(provider)
                }
            }

            settingSwitch(L("Agents can change tasks", "允许 agent 修改任务"),
                          caption: L("Off: agents can only read your tasks.", "关闭后 agent 只能查看，不能新建或修改。"),
                          isOn: $agentAllowWrites)
            settingSwitch(L("Tell agents when to use Doris", "告诉 agent 何时用 Doris"),
                          caption: L("Adds a short, marked section to CLAUDE.md / AGENTS.md so agents think of Doris when you say \"remind me…\". Removed when you turn this off.",
                                     "在 CLAUDE.md / AGENTS.md 里加一小段带标记的说明，让 agent 听到「记一下」时想到 Doris。关闭即移除。"),
                          isOn: $agentWriteHints)
                .onChange(of: agentWriteHints) { _, _ in integrations.syncAgentHints() }

            HStack(spacing: 8) {
                Button(L("Copy config for other apps", "复制配置（给其他应用）")) {
                    copyAgentConfig()
                }
                .controlSize(.small)
                if copiedAgentConfig {
                    Text(L("Copied", "已复制"))
                        .font(.caption)
                        .foregroundStyle(CyberPalette.neonCyan)
                }
            }
            Text(L("Claude Desktop, Cursor, LM Studio and others: paste it into their MCP settings.",
                   "Claude Desktop、Cursor、LM Studio 等：粘贴到它们的 MCP 设置里。"))
                .font(.caption)
                .foregroundStyle(.primary.opacity(0.5))
        }
    }

    private func settingSwitch(_ title: String, caption: String, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(.primary)
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.primary.opacity(0.55))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
        }
    }

    private func copyAgentConfig() {
        let config: [String: Any] = ["mcpServers": ["doris": ["command": DorisCLILink.path, "args": ["mcp"]]]]
        guard let data = try? JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .withoutEscapingSlashes]) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(String(decoding: data, as: UTF8.self), forType: .string)
        copiedAgentConfig = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copiedAgentConfig = false }
    }

    private func isAgentRow(_ provider: any IntegrationProvider) -> Bool {
        provider.id.hasSuffix("-mcp")
    }

    @ViewBuilder
    private func integrationRow(_ provider: any IntegrationProvider) -> some View {
        let status = integrations.statuses[provider.id] ?? .notApplicable
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: provider.iconSymbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.primary.opacity(0.85))
                .frame(width: 22, height: 22)
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 3) {
                Text(provider.displayName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(integrationSubtitle(provider: provider, status: status))
                    .font(.caption)
                    .foregroundStyle(.primary.opacity(0.6))
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            integrationActionView(provider: provider, status: status)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
        )
    }

    /// Subtitle copy varies with status — bare summary for the .full
    /// happy paths, plus a clearer "manual setup" line for tiers that
    /// can't be auto-wired.
    private func integrationSubtitle(provider: any IntegrationProvider, status: IntegrationStatus) -> String {
        switch status {
        case .error(let msg):
            return msg
        case .missingCLI:
            return L("Doris CLI not installed — finish the install wizard first.",
                     "Doris CLI 还没装，请先完成安装向导。")
        case .brokenHook(let path):
            if isAgentRow(provider) {
                return L("It points at a doris that's gone (\(path)).", "指向的 doris 已不存在(\(path))。")
            }
            return L("The hook can't run doris (\(path)) — notifications aren't arriving.",
                     "钩子无法运行 doris(\(path))，通知收不到。")
        default:
            break
        }
        // English brand summary lives on the provider; the Chinese mirror
        // lives here so localization stays in the UI layer.
        switch provider.id {
        case "claude-code":
            return L("Auto-write a Stop hook into ~/.claude/settings.json.",
                     "自动写入 Stop 钩子到 ~/.claude/settings.json。")
        case "codex":
            return L("Auto-wire Codex's notify hook in ~/.codex/config.toml.",
                     "自动接入 ~/.codex/config.toml 的 notify 钩子。")
        case "claude-code-mcp":
            return L("Adds Doris to ~/.claude.json. Reopen running Claude Code sessions to use it.",
                     "写入 ~/.claude.json。正在运行的 Claude Code 会话重开后生效。")
        case "codex-mcp":
            return L("Adds Doris to ~/.codex/config.toml. New Codex sessions can use it.",
                     "写入 ~/.codex/config.toml。新开的 Codex 会话即可使用。")
        default:
            return provider.summary
        }
    }

    @ViewBuilder
    private func integrationActionView(provider: any IntegrationProvider, status: IntegrationStatus) -> some View {
        switch provider.supportTier {
        case .full:
            switch status {
            case .registered:
                HStack(spacing: 6) {
                    statusBadge(isAgentRow(provider) ? L("Connected", "已接入") : L("Registered", "已注册"),
                                tint: CyberPalette.neonCyan)
                    Button(isAgentRow(provider) ? L("Disconnect", "断开") : L("Unregister", "取消注册")) {
                        Task {
                            do { try await integrations.unregister(provider) }
                            catch { integrationError = error.localizedDescription }
                        }
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .foregroundStyle(.primary.opacity(0.65))
                }
            case .missingCLI:
                Button(L("Install CLI…", "安装 CLI…")) {
                    // Reuse the existing FirstRun wizard as a sheet —
                    // it already handles symlinking into /usr/local/bin
                    // or ~/.local/bin. On dismiss we refresh and the
                    // row flips to "未注册" so the user can click
                    // Register without leaving Settings.
                    showInstallWizard = true
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            case .notRegistered, .notApplicable:
                Button(isAgentRow(provider) ? L("Connect", "接入") : L("Register", "注册")) {
                    Task {
                        do { try await integrations.register(provider) }
                        catch { integrationError = error.localizedDescription }
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            case .brokenHook:
                // Re-registering bakes the stable ~/.doris/bin/doris path.
                // Launch already does this automatically; the button covers
                // an app moved while running.
                Button(L("Repair", "修复")) {
                    Task { try? await integrations.register(provider) }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .tint(CyberPalette.alert)
            case .error:
                Button(L("Retry", "重试")) {
                    Task { await integrations.refresh() }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

        case .manual:
            HStack(spacing: 6) {
                statusBadge(L("Manual", "手动配置"), tint: .primary.opacity(0.55))
                if let url = provider.tutorialURL {
                    Button(L("Tutorial →", "查看教程 →")) {
                        NSWorkspace.shared.open(url)
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .foregroundStyle(CyberPalette.neonCyan)
                }
            }

        case .unsupported:
            statusBadge(L("Not supported", "暂不支持"), tint: .primary.opacity(0.4))
        }
    }

    private func statusBadge(_ label: String, tint: Color) -> some View {
        Text(label)
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                Capsule().fill(tint.opacity(0.15))
            )
            .overlay(
                Capsule().stroke(tint.opacity(0.45), lineWidth: 0.5)
            )
            .foregroundStyle(tint)
    }

    private var themeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Theme", "主题"))
                .font(.headline)
                .foregroundStyle(.primary)
            HStack {
                Text(L("Mode", "模式"))
                    .frame(width: 110, alignment: .leading)
                    .foregroundStyle(.primary)
                Picker("", selection: $theme.mode) {
                    ForEach(ThemeSettings.Mode.allCases) { m in
                        Label(m.displayName, systemImage: m.iconName).tag(m)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(maxWidth: 240, alignment: .leading)
                Spacer()
                ThemeToggleButton()
            }
            Text(L(
                "Dark is the neon cyber look. Light is a bright version with white cards and deeper, readable accents. Colours follow the character you pick, and the sun/moon button flips between them anywhere in the app.",
                "深色是霓虹赛博风格；浅色是明亮版本，白色卡片，强调色加深以保证清晰可读。配色随所选形象变化，随处可点太阳/月亮按钮一键切换。"
            ))
            .font(.caption)
            .foregroundStyle(.primary.opacity(0.6))
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Language

    private var languageSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Language", "语言"))
                .font(.headline)
                .foregroundStyle(.primary)
            HStack {
                Text(L("Display", "显示"))
                    .frame(width: 110, alignment: .leading)
                    .foregroundStyle(.primary)
                Picker("", selection: $lang.mode) {
                    ForEach(LanguageSettings.Mode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(maxWidth: 240, alignment: .leading)
                Spacer()
            }
            Text(L(
                "Switch the interface between English and Chinese.",
                "在英文和中文之间切换界面。"
            ))
            .font(.caption)
            .foregroundStyle(.primary.opacity(0.6))
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Voice

    private var voiceSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L("Voice", "语音"))
                    .font(.headline)
                    .foregroundStyle(.primary)
                Spacer()
                Toggle(isOn: $voice.enabled) {
                    Text(L("Enabled", "启用"))
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                }
                .toggleStyle(.switch)
            }

            VStack(alignment: .leading, spacing: 6) {
                bindingsHeader
                ForEach($voice.bindings) { $binding in
                    BindingRow(binding: $binding) {
                        voice.removeBinding(id: binding.id)
                    }
                    .disabled(!voice.enabled)
                }

                HStack {
                    Button {
                        voice.addBinding()
                    } label: {
                        Label(L("Add binding", "添加绑定"), systemImage: "plus.circle.fill")
                    }
                    .buttonStyle(.borderless)
                    .disabled(!voice.enabled || voice.bindings.count >= VoiceSettings.TriggerKey.allCases.count)
                    Spacer()
                }
                .padding(.top, 4)
            }

            Text(L(
                "Hold a trigger key, speak, release. Doris transcribes locally with Apple Speech, then activates the chosen app and pastes (with optional auto-submit). Press Esc anytime to abort. First use prompts for Microphone, Speech Recognition, Input Monitoring, and Accessibility.",
                "按住触发键说话，松开后 Doris 用 Apple Speech 本地转写，自动前置目标 App 并粘贴（可选自动回车）。任何时候按 Esc 可终止录音。首次使用会逐步请求麦克风、语音识别、输入监听及辅助功能权限。"
            ))
            .font(.caption)
            .foregroundStyle(.primary.opacity(0.6))
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var bindingsHeader: some View {
        HStack(spacing: 8) {
            Text(L("Trigger", "触发键")).frame(width: 110, alignment: .leading)
            Text(L("Language", "语言")).frame(width: 90, alignment: .leading)
            Text(L("Send to", "发送给")).frame(width: 130, alignment: .leading)
            Text(L("Submit", "回车")).frame(width: 50, alignment: .leading)
            Spacer()
        }
        .font(.caption2)
        .foregroundStyle(.primary.opacity(0.5))
        .padding(.bottom, 2)
    }

    // MARK: - Version footer

    /// Compact build-identity strip at the bottom of the settings
    /// scroll. Reads CFBundleShortVersionString + CFBundleVersion via
    /// `Bundle.main` so it stays in lockstep with `project.yml` —
    /// avoids the "iOS Settings still says 0.7.0" stale-string bug.
    private var versionFooter: some View {
        HStack {
            Spacer()
            Text("Doris " + Self.appVersionString)
                .font(.caption2.monospaced())
                .foregroundStyle(.primary.opacity(0.35))
                .textSelection(.enabled)
            Spacer()
        }
        .padding(.top, 6)
        .padding(.bottom, 2)
    }

    private static var appVersionString: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let short = (info["CFBundleShortVersionString"] as? String) ?? "?"
        let build = (info["CFBundleVersion"] as? String) ?? "?"
        return "\(short) (\(build))"
    }

    // MARK: - Appearance

    // MARK: - Window (avatar + desktop panel)

    private var windowSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Window", "窗口"))
                .font(.headline)
                .foregroundStyle(.primary)

            // Edge-docked (notch / menu bar) vs free-floating desktop pet.
            VStack(alignment: .leading, spacing: 4) {
                Text(L("Avatar placement", "助手位置")).font(.subheadline)
                Picker("", selection: Binding(get: { avatarSettings.placement },
                                              set: { avatarSettings.placement = $0 })) {
                    Text(L("Screen edge", "贴边")).tag(AvatarPlacement.edge)
                    Text(L("Desktop pet", "桌面")).tag(AvatarPlacement.desktop)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            if avatarSettings.placement == .desktop {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("Pet size", "桌宠大小")).font(.subheadline)
                    Picker("", selection: Binding(get: { avatarSettings.petSize },
                                                  set: { avatarSettings.petSize = $0 })) {
                        Text(L("Small", "小")).tag(PetSize.small)
                        Text(L("Medium", "中")).tag(PetSize.medium)
                        Text(L("Large", "大")).tag(PetSize.large)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
            }

            Toggle(isOn: Binding(get: { desktopPanel.visible },
                                 set: { $0 ? DesktopPanelController.shared.show()
                                           : DesktopPanelController.shared.hide() })) {
                Text(L("Desktop panel", "桌面面板")).font(.subheadline)
            }
            .toggleStyle(.switch)

            Text(L(
                "The desktop panel floats your pinned and today's tasks on the desktop. To stick a single task there, right-click it → Stick to desktop.",
                "桌面面板会在桌面上浮出「置顶 + 今日」的任务汇总。想把单个任务贴到桌面：右键该任务 →「贴到桌面」。"
            ))
            .font(.caption)
            .foregroundStyle(.primary.opacity(0.6))
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Projects

    private var projectsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Projects", "项目"))
                .font(.headline)
                .foregroundStyle(.primary)
            Toggle(isOn: $projectPrivacy.hideWhenSharing) {
                Text(L("Hide project content in meetings and while sharing the screen",
                       "开会、共享屏幕时隐藏项目内容")).font(.subheadline)
            }
            .toggleStyle(.switch)
            Text(L(
                "Principles, today's habits and the evening review fold away from Today and the desktop panel while Feishu / Lark, Zoom, Tencent Meeting or DingTalk is on a call, or the screen is being shared.",
                "飞书、Zoom、腾讯会议、钉钉在通话中或屏幕正在共享时，「今日」和桌面面板上的原则、今日习惯、今晚复盘会自动收起。"
            ))
            .font(.caption)
            .foregroundStyle(.primary.opacity(0.6))
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var appearanceSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Appearance", "外观"))
                .font(.headline)
                .foregroundStyle(.primary)

            // Character-pack picker — shown once more than the built-in pack
            // is installed. Switching re-skins avatar / portrait / notch mark
            // / app icon / color theme live.
            if packStore.available.count > 1 {
                HStack {
                    Text(L("Character", "形象"))
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                    Spacer()
                    Picker("", selection: $packStore.selectedID) {
                        ForEach(packStore.available) { pack in
                            Text(L(pack.displayNameEN, pack.displayName)).tag(pack.id)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 180)
                }
                Text(L("Pick the character Doris uses — its animation, portrait, menu-bar mark and colour theme switch with it.",
                       "选择 Doris 的形象 —— 动画、头像、刘海图标与配色主题随之切换。"))
                    .font(.caption)
                    .foregroundStyle(.primary.opacity(0.6))
                    .fixedSize(horizontal: false, vertical: true)
                Divider().overlay(Color.primary.opacity(0.08))
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(L("Background opacity", "背景不透明度"))
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                    Spacer()
                    Text("\(Int(settings.backgroundOpacity * 100))%")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.primary.opacity(0.6))
                }
                Slider(value: $settings.backgroundOpacity, in: 0.30 ... 1.0)
            }

            Text(L(
                "On the notch extension (top edge of a notched display) the avatar always renders as solid black so it fuses with the real notch — this slider has no effect there. On every other edge, the avatar background uses this opacity.",
                "在刘海扩展形态（带刘海屏幕的顶部）下，头像始终渲染为纯黑以与真刘海融合，此滑块无效。其它边缘下，头像背景采用该不透明度。"
            ))
            .font(.caption)
            .foregroundStyle(.primary.opacity(0.6))
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// One row in the bindings table.
private struct BindingRow: View {
    @Binding var binding: VoiceBinding
    let onDelete: () -> Void
    @ObservedObject private var lang = LanguageSettings.shared

    var body: some View {
        HStack(spacing: 8) {
            Picker("", selection: $binding.triggerKey) {
                ForEach(VoiceSettings.TriggerKey.allCases) { k in
                    Text(k.displayName).tag(k)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(width: 110)

            Picker("", selection: $binding.language) {
                ForEach(VoiceSettings.VoiceLanguage.allCases) { l in
                    Text(l.displayName).tag(l)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(width: 90)

            Picker("", selection: $binding.provider) {
                ForEach(VoiceSettings.Provider.allCases) { p in
                    Text(p.displayName).tag(p)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(width: 130)

            Toggle("", isOn: $binding.autoSubmit)
                .toggleStyle(.switch)
                .labelsHidden()
                .frame(width: 50, alignment: .leading)

            Spacer()

            Button(action: onDelete) {
                Image(systemName: "minus.circle.fill")
                    .foregroundStyle(Color.red.opacity(0.7))
            }
            .buttonStyle(.borderless)
            .help(L("Remove this binding", "删除此绑定"))
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Sync status banner

/// Status card at the top of the Sync section. Mirrors the iOS Settings
/// → Sync banner and the toolbar sync pill — same `SyncSettings.shared`
/// state, four mutually exclusive variants: in-sync (cyan checkmark),
/// error (red triangle + full message), local-only (muted slash), and
/// first-run "never synced".
private struct SyncStatusBanner: View {
    @ObservedObject private var sync = SyncSettings.shared
    @ObservedObject private var lang = LanguageSettings.shared
    @State private var nowTick = Date()
    private let tickTimer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        let hasError = sync.lastSyncError != nil
        let accent: Color =
            hasError ? .red :
            !sync.cloudKitEnabled ? Color.primary.opacity(0.45) :
            CyberPalette.neonCyan

        HStack(alignment: .top, spacing: 10) {
            Image(systemName: bannerIcon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(bannerTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(hasError ? .red : .primary)
                Text(bannerSubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(accent.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(accent.opacity(hasError ? 0.45 : 0.18), lineWidth: 0.7)
        )
        .onReceive(tickTimer) { nowTick = $0 }
    }

    private var bannerIcon: String {
        if sync.lastSyncError != nil { return "exclamationmark.icloud.fill" }
        if !sync.cloudKitEnabled     { return "icloud.slash" }
        if sync.lastSyncedAt == nil  { return "icloud" }
        return "checkmark.icloud.fill"
    }

    private var bannerTitle: String {
        if sync.lastSyncError != nil { return L("Sync failed", "同步失败") }
        if !sync.cloudKitEnabled     { return L("iCloud sync is off", "iCloud 同步未开启") }
        if sync.lastSyncedAt == nil  { return L("Not synced yet", "尚未同步") }
        return L("In sync with iCloud", "已与 iCloud 同步")
    }

    private var bannerSubtitle: String {
        if let err = sync.lastSyncError { return err }
        if !sync.cloudKitEnabled {
            return L(
                "Your tasks stay on this Mac. Turn on iCloud below to sync them to your other devices.",
                "任务仅保存在本机。在下方开启 iCloud 即可与其他设备同步。"
            )
        }
        if sync.lastSyncedAt == nil {
            return L("Click Sync Now below to start syncing.",
                     "点击下方「立即同步」开始第一次同步。")
        }
        return lastSyncedLabel
    }

    private var lastSyncedLabel: String {
        guard let last = sync.lastSyncedAt else { return "" }
        _ = nowTick
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        return L("Last synced ", "上次同步 ")
            + f.localizedString(for: last, relativeTo: Date())
    }
}

// MARK: - Sync Now row

/// Manual sync button + live last-synced label, side by side. Same
/// behaviour as the iOS Settings → Sync row: tap fires
/// `AppCommands.syncNow`, the spinner runs for 1.2s while the actor
/// performs the local save + CloudKit reachability probe, then the
/// "Last synced" label updates from `SyncSettings.shared`.
private struct SyncNowRow: View {
    @ObservedObject private var sync = SyncSettings.shared
    @ObservedObject private var lang = LanguageSettings.shared
    @State private var isSyncing = false
    @State private var nowTick = Date()
    private let tickTimer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack {
            Button { runManualSync() } label: {
                HStack(spacing: 6) {
                    if isSyncing {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                    Text(isSyncing
                         ? L("Syncing…", "同步中…")
                         : L("Sync Now", "立即同步"))
                }
            }
            .disabled(isSyncing)
            Spacer()
            Text(lastSyncedLabel)
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .onReceive(tickTimer) { nowTick = $0 }
    }

    private var lastSyncedLabel: String {
        guard let last = sync.lastSyncedAt else {
            return L("Never synced", "尚未同步")
        }
        _ = nowTick
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        return L("Last synced ", "上次同步 ")
            + f.localizedString(for: last, relativeTo: Date())
    }

    private func runManualSync() {
        isSyncing = true
        AppCommands.syncNow()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            isSyncing = false
        }
    }
}

/// A soft tint behind a section that was just jumped to.
private struct FocusHighlight: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        content
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(CyberPalette.neonCyan.opacity(on ? 0.10 : 0))
                    .padding(.horizontal, -8)
            )
    }
}
