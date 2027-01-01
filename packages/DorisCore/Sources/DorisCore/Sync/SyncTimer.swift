import Foundation
import DorisIPC
import SwiftData
import CloudKit
#if canImport(WidgetKit)
import WidgetKit
#endif

/// Periodically calls `ModelContext.save()` to flush pending writes and let
/// SwiftData's CloudKit mirror push them upstream — then verifies CloudKit
/// is actually reachable before declaring success. Local `context.save()`
/// only writes to the SQLite store; SwiftData's CloudKit mirror is
/// asynchronous and ignorant of failures (no Apple ID, no network, account
/// restricted). Earlier the "Sync Now" button cheerfully reported success
/// in any of those cases. Now we do a real `CKContainer.accountStatus()`
/// plus a `userRecordID()` roundtrip after the local save; only if that
/// roundtrip succeeds do we stamp `lastSyncedAt`.
///
/// On failure, `SyncSettings.shared.lastSyncError` carries a human-readable
/// reason (e.g. "未登录 iCloud 账号" / "No iCloud account signed in") so
/// both iOS and Mac sync UIs can surface a red alert without digging into
/// logs. `lastSyncedAt` is NOT updated on failure — the "Last synced N
/// minutes ago" label stays anchored to the last verified-good sync.
///
/// Also purges the trash on each poke: notes trashed (`deletedAt` set, last
/// touched more than `trashRetention` ago) are hard-deleted. Archived notes are never
/// purged — see `purgeTombstones`.
public actor SyncTimer {
    private let container: ModelContainer
    private let interval: TimeInterval
    private var task: Task<Void, Never>?

    public init(container: ModelContainer, interval: TimeInterval = 60) {
        self.container = container
        self.interval = interval
    }

    public func start() async {
        guard task == nil else { return }
        let auto = await MainActor.run { SyncSettings.shared.autoSyncEnabled }
        guard auto else {
            DorisLog.sync.debug("auto-sync disabled by user; timer not started")
            return
        }
        let interval = self.interval
        let containerRef = container
        task = Task.detached { [weak self] in
            while let self, !Task.isCancelled {
                await self.poke(container: containerRef)
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
            }
        }
    }

    public func stop() {
        task?.cancel()
        task = nil
    }

    /// Explicit user-driven sync. Always runs regardless of the auto-sync
    /// setting; this is the path the "Sync Now" button takes. `force: true`
    /// reloads the widgets unconditionally (the user asked for a refresh)
    /// rather than only when the widget-visible data changed.
    public func pokeNow() async {
        await poke(container: container, force: true)
    }

    private func poke(container: ModelContainer, force: Bool = false) async {
        // 1. Local save (SwiftData ops must run on MainActor).
        let saveError: String? = await MainActor.run {
            // Save the LIVE main context — the one the UI's edits live in.
            // A throwaway `ModelContext(container)` has no pending changes,
            // so saving it was a no-op; UI edits only reached disk via
            // SwiftData autosave. Saving `mainContext` guarantees the shared
            // SQLite is current before we push to CloudKit and reload the
            // widgets (which read that same file from another process).
            let context = container.mainContext
            do {
                try context.save()
            } catch {
                let msg = error.localizedDescription
                DorisLog.sync.error("local save failed: \(msg, privacy: .public)")
                // Still try to purge tombstones — they don't depend on the
                // dirty write that just failed.
                Self.purgeTombstones(context: context)
                Self.purgeOrphanImagesIfDue(context: context)
                return Self.localized(
                    en: "Local save failed: \(msg)",
                    zh: "本地保存失败:\(msg)"
                )
            }
            Self.purgeTombstones(context: context)
            Self.purgeOrphanImagesIfDue(context: context)
            return nil
        }
        if let saveError {
            await MainActor.run { SyncSettings.shared.lastSyncError = saveError }
            return
        }

        // 2. If CloudKit is on, verify it's actually reachable. Without
        //    this, `context.save()` returning success means **nothing**
        //    about the cloud round-trip — SwiftData's CloudKit mirror is
        //    asynchronous and silent on failure.
        let cloudKitEnabled = await MainActor.run { SyncSettings.shared.cloudKitEnabled }
        if cloudKitEnabled {
            // 2a. The user asked for iCloud, but did the live container
            //     actually get it? `DorisRuntime`'s fallback chain can quietly
            //     hand back a local-only store; reporting "synced" for that is
            //     how a store can sit arbitrarily stale behind a green label.
            if await MainActor.run { SyncSettings.shared.cloudKitDegraded } {
                let msg = Self.localized(
                    en: "iCloud is on, but this app is running on a local-only store — nothing is syncing. Restart Doris; if it persists, check the app's signing / iCloud entitlements.",
                    zh: "iCloud 已开启,但当前运行的是纯本地存储 —— 实际没有在同步。请重启 Doris;若仍如此,检查签名 / iCloud 权限。"
                )
                await MainActor.run { SyncSettings.shared.lastSyncError = msg }
                DorisLog.sync.error("poke: cloudKitEnabled but container is local-only")
                return
            }
            if let cloudError = await Self.verifyCloudKit() {
                await MainActor.run { SyncSettings.shared.lastSyncError = cloudError }
                DorisLog.sync.error("cloud verify failed: \(cloudError, privacy: .public)")
                return
            }
            // 2b. Inbound changes arrive via CloudKit subscription pushes. If
            //     APNs registration failed we can still push our own edits, so
            //     this isn't a hard failure — but it must not read as "synced",
            //     because remote edits will never land.
            if await MainActor.run { !SyncSettings.shared.inboundPushReady } {
                // Deliberately does NOT tell the user to check their
                // notification permissions. CloudKit rides on SILENT pushes,
                // which don't need that permission at all — the first version
                // of this message said to check it and sent the user chasing
                // a setting that was already correct. The realistic causes are
                // a build whose App ID lacks the Push Notifications capability
                // (the entitlement then gets stripped at signing, silently) or
                // no network at launch.
                let msg = Self.localized(
                    en: "This device can't register for push, so changes from your other devices won't arrive (sending still works). This is a build/entitlement problem, not a permissions one — nothing to change in Settings.",
                    zh: "本机无法注册推送,因此其他设备上的改动不会同步过来(本机的改动仍能发出去)。这是构建/权限配置(entitlement)问题,不是通知权限问题 —— 系统设置里无需改动。"
                )
                await MainActor.run { SyncSettings.shared.lastSyncError = msg }
                DorisLog.sync.error("poke: inbound push unavailable — import will not happen")
                return
            }
        }

        // 3. Success path — only here do we update lastSyncedAt, and only when
        //    iCloud is actually on. With sync off, all that happened is a local
        //    save; stamping "last synced" for that made the Settings row read
        //    as though data had reached the cloud.
        await MainActor.run {
            if cloudKitEnabled {
                SyncSettings.shared.markSyncedNow()
            }
            SyncSettings.shared.lastSyncError = nil
            DorisLog.sync.debug("sync poke ok (cloudKit=\(cloudKitEnabled))")
            // 4. Kick the home-screen widgets. SQLite just got fresh data
            //    (local edits we flushed above, or CloudKit inbound rows the
            //    mirror applied). A manual "Sync Now" forces a reload; the
            //    60-second auto tick only reloads when the widget-visible
            //    data actually changed, so we don't burn WidgetKit's reload
            //    budget on no-op ticks (which would get the *meaningful*
            //    reload throttled away).
            if force {
                WidgetReloadCoordinator.forceReload(container: container)
            } else {
                WidgetReloadCoordinator.reloadIfChanged(container: container)
            }
        }
    }

    /// Reachability probe for the private CloudKit container. Two cheap
    /// async calls: `accountStatus()` to learn whether there's an Apple
    /// ID signed in at all, then `userRecordID()` as an actual network
    /// roundtrip — together they catch every realistic failure mode
    /// (no account, restricted, no network, server unreachable).
    /// Returns `nil` on success or a localized error string otherwise.
    private static func verifyCloudKit() async -> String? {
        // Refuse to even instantiate CKContainer on unsigned dev builds —
        // `CKContainer.init(identifier:)` itself traps the process with
        // brk 1 when the running binary declares iCloud entitlements but
        // wasn't signed with a Development Team. Same root cause as
        // SwiftData's mirror crash on launch; we keep one check here so
        // tapping "Sync Now" stays safe even when the user has the
        // CloudKit toggle on.
        guard CodeSigningCheck.hasTeamIdentifier else {
            return localized(
                en: "App is not signed with a Development Team — iCloud sync disabled.",
                zh: "App 没有用开发证书签名 — iCloud 同步已禁用。"
            )
        }
        let container = CKContainer(identifier: DorisIdentifiers.cloudKitContainer)
        do {
            let status = try await container.accountStatus()
            switch status {
            case .available:
                _ = try await container.userRecordID()
                return nil
            case .noAccount:
                return localized(
                    en: "No iCloud account signed in on this device",
                    zh: "此设备未登录 iCloud 账号"
                )
            case .restricted:
                return localized(
                    en: "iCloud is restricted on this device",
                    zh: "iCloud 在此设备上被限制"
                )
            case .couldNotDetermine:
                return localized(
                    en: "Couldn't reach iCloud",
                    zh: "无法连接 iCloud"
                )
            case .temporarilyUnavailable:
                return localized(
                    en: "iCloud temporarily unavailable",
                    zh: "iCloud 暂时不可用"
                )
            @unknown default:
                return localized(
                    en: "Unknown iCloud account state",
                    zh: "未知 iCloud 账号状态"
                )
            }
        } catch {
            return localized(
                en: "iCloud: \(error.localizedDescription)",
                zh: "iCloud:\(error.localizedDescription)"
            )
        }
    }

    /// Tiny EN/ZH switcher. `DorisCore` doesn't depend on `DorisUI`, so we
    /// read the same UserDefaults key the `L()` helper in DorisUI writes
    /// to. Default is Chinese to match `LanguageSettings`'s default.
    private static func localized(en: String, zh: String) -> String {
        let mode = UserDefaults.standard.string(forKey: "doris.language.mode") ?? "zh"
        return mode == "en" ? en : zh
    }

    /// Images whose line was removed from every note body. Hourly, not every
    /// poke: it reads every note's body to find what's still referenced.
    @MainActor private static var lastImageSweep = Date.distantPast

    @MainActor
    private static func purgeOrphanImagesIfDue(context: ModelContext, now: Date = Date()) {
        guard now.timeIntervalSince(lastImageSweep) > 3600 else { return }
        lastImageSweep = now
        NoteImageStore.purgeOrphans(context: context, now: now)
    }

    /// How long a trashed note stays restorable before the purge.
    public static let trashRetention: TimeInterval = 30 * 24 * 60 * 60

    /// Hard-deletes notes that were put in the trash (`deletedAt` set) more
    /// than `trashRetention` ago — long enough that every active device has pulled
    /// the soft-delete on a sync cycle and won't resurrect the record via a
    /// CloudKit mirror race.
    ///
    /// Archived notes are kept for good. This used to hard-delete them too,
    /// 30 days after their last edit, from back when `archived` meant
    /// "Recently Deleted". It has meant "archive — keep this" since 1.0.0
    /// (「归档已完成」, the 已归档 list), and the purge quietly wiped every
    /// archive older than a month on every device.
    ///
    /// Must be called on the main actor (`ModelContext` is main-bound).
    @MainActor
    static func purgeTombstones(context: ModelContext, now: Date = Date(),
                                defaults: UserDefaults = .standard) {
        // Never purge by the new trash rule before notes the old trash bug
        // brought back are sorted out (normally done at launch already).
        TrashRepair.runOnce(context: context, defaults: defaults, now: now)
        let trashCutoff = now.addingTimeInterval(-trashRetention)
        let stale = (try? context.fetch(FetchDescriptor<Note>(
            predicate: #Predicate<Note> { $0.deletedAt != nil && $0.updatedAt < trashCutoff }
        ))) ?? []
        guard !stale.isEmpty else { return }
        NoteImageStore.detachSharedImages(from: stale, context: context)
        // Save what the user is doing first, so it isn't logged as ours.
        if context.hasChanges { try? context.save() }
        HistoryRecorder.$actor.withValue(.system) {
            for note in stale {
                context.delete(note)
            }
            try? context.save()
        }
        DorisLog.sync.debug("purged \(stale.count) trashed note(s)")
    }
}
