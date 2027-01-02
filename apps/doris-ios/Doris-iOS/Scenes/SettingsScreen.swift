import SwiftUI
import SwiftData
import DorisCore
import DorisUI

/// iOS Settings tab — Theme, Language, Sync, About.
/// Now hosted as a top-level RootTabView tab (was previously a sheet
/// triggered from the NotesScreen toolbar gear button).
struct SettingsScreen: View {
    @ObservedObject private var lang = LanguageSettings.shared
    @ObservedObject private var theme = ThemeSettings.shared
    @ObservedObject private var sync = SyncSettings.shared

    var body: some View {
        NavigationStack {
            Form {
                themeSection
                languageSection
                captureSection
                syncSection
                aboutSection
            }
            // Otherwise each row is one long line with its value an iPad's
            // width away from its label.
            .readableContentWidth(700)
            .scrollContentBackground(.hidden)
            .background {
                CyberBackground().ignoresSafeArea()
            }
            .navigationTitle(L("Settings", "设置"))
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var themeSection: some View {
        Section {
            Picker(selection: $theme.mode) {
                ForEach(ThemeSettings.Mode.allCases) { m in
                    Label(m.displayName, systemImage: m.iconName).tag(m)
                }
            } label: {
                Text(L("Theme", "主题"))
                    .foregroundStyle(.primary)
            }
        } header: {
            Text(L("Appearance", "外观"))
                .foregroundStyle(.primary.opacity(0.7))
        } footer: {
            Text(L("Dark is the neon cyber look. Light is a bright version: white cards, deeper accents that stay readable.",
                   "深色是霓虹赛博风格；浅色是明亮版本，白色卡片，强调色加深以保证清晰可读。"))
                .foregroundStyle(.primary.opacity(0.5))
        }
        .listRowBackground(CyberPalette.listRowFill)
    }

    private var languageSection: some View {
        Section {
            Picker(selection: $lang.mode) {
                ForEach(LanguageSettings.Mode.allCases) { m in
                    Text(m.displayName).tag(m)
                }
            } label: {
                Text(L("Display", "显示"))
                    .foregroundStyle(.primary)
            }
        } header: {
            Text(L("Language", "语言"))
                .foregroundStyle(.primary.opacity(0.7))
        } footer: {
            Text(L("Switch the interface between English and Chinese.",
                   "在英文和中文之间切换界面。"))
                .foregroundStyle(.primary.opacity(0.5))
        }
        .listRowBackground(CyberPalette.listRowFill)
    }

    /// How to put 记待办 on the Action button. Only the user can do that, and
    /// nothing in iOS points them to it.
    private var captureSection: some View {
        Section {
            NavigationLink {
                QuickCaptureGuide()
            } label: {
                Text(L("One-press to-do", "一键记待办"))
                    .foregroundStyle(.primary)
            }
        } header: {
            Text(L("Quick capture", "快速记录"))
                .foregroundStyle(.primary.opacity(0.7))
        } footer: {
            Text(L("Put it on the Action button, Lock Screen or Control Center, and add a to-do from any app.",
                   "放到操作按钮、锁屏或控制中心，在任何界面都能马上记一条。"))
                .foregroundStyle(.primary.opacity(0.5))
        }
        .listRowBackground(CyberPalette.listRowFill)
    }

    /// Sync section — mirrors the Mac Settings → Sync tab. CloudKit
    /// toggle, auto-sync toggle, manual "Sync Now" with last-synced
    /// timestamp updated live.
    private var syncSection: some View {
        Section {
            Toggle(isOn: $sync.cloudKitEnabled) {
                Text(L("Use iCloud sync", "使用 iCloud 同步"))
                    .foregroundStyle(.primary)
            }
            Toggle(isOn: $sync.autoSyncEnabled) {
                Text(L("Auto-sync every minute", "每分钟自动同步"))
                    .foregroundStyle(.primary)
            }
            IOSSyncNowRow()
        } header: {
            Text(L("Sync", "同步"))
                .foregroundStyle(.primary.opacity(0.7))
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if sync.cloudKitEnabled {
                    // Name the database this build actually mirrors into.
                    // Silence here is what let a Development-signed Mac build
                    // diverge for three months while reporting "synced".
                    Text(CloudKitEnvironmentProbe.summary)
                        .monospaced()
                    if CloudKitEnvironmentProbe.current == .development {
                        Text(L("Not the Production database — this build syncs with a separate dataset your other devices don't read.",
                               "不是 Production 数据库 —— 此构建同步到一份独立数据，其他设备读不到。"))
                            .foregroundStyle(.orange)
                    }
                    Text(L("Restart Doris after turning iCloud on or off.",
                           "开关 iCloud 后需重启 Doris 才能生效。"))
                } else {
                    Text(L("Local only. Your tasks stay on this device.",
                           "仅本地存储，任务不会离开本机。"))
                }
            }
            .foregroundStyle(.primary.opacity(0.5))
        }
        .listRowBackground(CyberPalette.listRowFill)
    }

    private var aboutSection: some View {
        Section {
            HStack {
                Text(L("Version", "版本"))
                    .foregroundStyle(.primary)
                Spacer()
                Text(Self.appVersionString)
                    .foregroundStyle(.primary.opacity(0.6))
                    .monospacedDigit()
            }
        } header: {
            Text(L("About", "关于"))
                .foregroundStyle(.primary.opacity(0.7))
        }
        .listRowBackground(CyberPalette.listRowFill)
    }

    /// "1.0.0 (2)" style — reads MARKETING_VERSION and
    /// CURRENT_PROJECT_VERSION via the standard Info.plist keys, so
    /// the Settings row tracks `project.yml` without manual edits.
    /// Earlier we hardcoded "0.7.0" and it drifted three releases out
    /// of date before anyone noticed.
    private static var appVersionString: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let short = (info["CFBundleShortVersionString"] as? String) ?? "?"
        let build = (info["CFBundleVersion"] as? String) ?? "?"
        return "\(short) (\(build))"
    }
}

/// "Sync Now" row — button + live last-synced timestamp + error display.
private struct IOSSyncNowRow: View {
    @ObservedObject private var sync = SyncSettings.shared
    @State private var isSyncing: Bool = false
    @State private var nowTick: Date = Date()
    private let tickTimer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Button {
                    tap()
                } label: {
                    HStack(spacing: 8) {
                        if isSyncing {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .foregroundStyle(CyberPalette.neonCyan)
                        }
                        Text(isSyncing
                             ? L("Syncing…", "同步中…")
                             : L("Sync Now", "立即同步"))
                            .foregroundStyle(.primary)
                    }
                }
                .buttonStyle(.plain)
                .disabled(isSyncing)
                Spacer()
                Text(lastSyncedLabel)
                    .font(.caption)
                    .foregroundStyle(.primary.opacity(0.55))
                    .monospacedDigit()
            }
            // Error row — only shown when there's an active sync error
            if let err = sync.lastSyncError {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                }
            }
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
        return f.localizedString(for: last, relativeTo: Date())
    }

    private func tap() {
        isSyncing = true
        AppCommands.syncNow()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            isSyncing = false
        }
    }
}

// IOSRecentlyDeletedSection removed in 1.0.0 — the section header
// said "Recently Deleted" but the @Query was `note.archived &&
// !note.deleted`, surfacing the *archived* list (which the Notes-tab
// "已归档" sheet already covers via the top-right archivebox icon).
// Two surfaces for the same data confused users about what each one
// actually did. If a real Trash UI for `note.deleted == true` is
// ever wanted, build it as a new section / sheet with the correct
// predicate and header — don't revive this struct.
