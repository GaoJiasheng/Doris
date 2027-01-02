import AppKit
import SwiftUI
import SwiftData
import Combine
import DorisCore
import DorisIPC
import DorisMacChrome
import DorisUI

@MainActor
final class AnchorController: NSObject, NotificationPresenter, NSWindowDelegate {
    private let model = AnchorModel()
    private var panel: DorisAnchorPanel?
    private var avatarWindow: MenuBarAvatarWindow?
    /// Free-floating desktop pet — the detached counterpart to the edge
    /// avatar. Shown when `AvatarSettings.placement == .desktop`.
    private var desktopPet: DesktopPetController?
    /// Dashed drop-preview shown while dragging the logo / pet between
    /// edge-dock and free-desktop.
    private let snapPreview = SnapPreviewWindow()
    private var avatarSettingsSinks: Set<AnyCancellable> = []
    private var screenObserver: NSObjectProtocol?
    private var bannerDismissTask: Task<Void, Never>?
    private let modelContainer: ModelContainer
    /// Global click monitor while the panel is expanded — fires for any
    /// mouse-down outside Doris's own windows, so we can collapse the
    /// panel popover-style. Nil when not expanded.
    private var outsideClickMonitor: Any?
    /// Second "logo": the focus countdown ring, shown opposite the avatar
    /// while a focus session runs (mirrored across a real notch, or beside
    /// the avatar on a non-notch edge).
    private var focusPip: FocusPipWindow?
    private var focusSink: AnyCancellable?
    /// Activity-number tabs docked on the logo's start / end side.
    private var statsStart: NotchStatsWindow?
    private var statsEnd: NotchStatsWindow?
    private var statsSettingsSink: AnyCancellable?

    /// Expanded panel size when user clicks the anchor (no notification active).
    /// Wider than v0.1 to give the cyber-girl scene a proper hero column on the left.
    static let expandedWidth: CGFloat = 560
    static let expandedHeight: CGFloat = 380

    /// What the cat or a number last opened the popup on.
    private var popupPage: NotchPage?

    init(modelContainer: ModelContainer) {
        self.modelContainer = modelContainer
        super.init()
    }

    func show() {
        if avatarWindow == nil {
            avatarWindow = MenuBarAvatarWindow(
                // The CAT keeps its original behavior — click opens the
                // panel, focus session or not. Only the ring jumps to a task.
                onClick: { [weak self] in self?.togglePopup(on: .tasks) },
                onRingClick: { [weak self] in self?.toggleFocusedTask() },
                onDragMove: { [weak self] cursor, center in self?.previewAvatarDrag(cursor: cursor, windowCenter: center) },
                onDragEnded: { [weak self] cursor, center in self?.commitEdgeDrag(cursor: cursor, windowCenter: center) ?? false }
            )
            // Reposition / hide the notch pip whenever the avatar re-lays-out
            // (drag re-dock, edge change) — otherwise a pip could be left
            // stranded on an old edge.
            avatarWindow?.onRelayout = { [weak self] in self?.updateFocusPip() }
        }
        if screenObserver == nil {
            screenObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                // Hot-plug / lid-close fires this notification immediately,
                // but `NSScreen.auxiliaryTopLeftArea` and `safeAreaInsets`
                // are populated lazily by the window server — for a few
                // hundred ms after the notification they can still report
                // stale or zeroed geometry, which causes the notch-
                // extension math to land the avatar at the screen's far
                // left corner. Fire relayout at 0 / 300 / 1000 ms so the
                // late-arriving geometry gets a chance to be picked up.
                self?.scheduleAvatarRelayoutsAfterScreenChange()
            }
        }
        if focusPip == nil {
            // The pip IS the focus ring → clicking it jumps to the task.
            focusPip = FocusPipWindow(onClick: { [weak self] in self?.toggleFocusedTask() })
        }
        if focusSink == nil {
            focusSink = FocusTimer.shared.$session
                .receive(on: RunLoop.main)
                .sink { [weak self] _ in self?.updateFocusPip() }
        }
        if statsStart == nil {
            let onClick: (ActivityMetric) -> Void = { [weak self] in self?.togglePopup(on: .stats($0)) }
            let onRightClick: (ActivityMetric) -> Void = { [weak self] in self?.showNumberMenu(for: $0) }
            statsStart = NotchStatsWindow(container: modelContainer, onClick: onClick, onRightClick: onRightClick)
            statsEnd = NotchStatsWindow(container: modelContainer, onClick: onClick, onRightClick: onRightClick)
            statsSettingsSink = NotchStatsSettings.shared.objectWillChange
                .receive(on: RunLoop.main)
                .sink { [weak self] _ in
                    // objectWillChange fires before the new value lands.
                    DispatchQueue.main.async { self?.updateStatsWings() }
                }
        }
        if desktopPet == nil {
            desktopPet = DesktopPetController(
                onClick: { [weak self] in self?.togglePopup(on: .tasks) },
                onDragMove: { [weak self] cursor, center in self?.previewAvatarDrag(cursor: cursor, windowCenter: center) },
                onDragEnded: { [weak self] cursor, center in self?.commitPetDrag(cursor: cursor, windowCenter: center) ?? false }
            )
        }
        if avatarSettingsSinks.isEmpty {
            // Switch logo ↔ pet when the user changes placement; rebuild the
            // pet on size change.
            AvatarSettings.shared.$placement
                .receive(on: RunLoop.main)
                .sink { [weak self] _ in self?.applyPlacement() }
                .store(in: &avatarSettingsSinks)
            AvatarSettings.shared.$petSize
                .receive(on: RunLoop.main)
                .sink { [weak self] _ in self?.desktopPet?.reloadSize() }
                .store(in: &avatarSettingsSinks)
        }
        if panel == nil {
            buildPanel()
        }
        applyPlacement()
        // No zoom observer needed at the controller level. The panel
        // window's size is decoupled from zoom — Cmd-+ / Cmd-− only
        // changes font/icon scale (via `.dorisZoom()` inside the
        // SwiftUI tree); the panel window stays at whatever size the
        // user dragged it to (or the baseline).
    }

    // MARK: - NSWindowDelegate (resize)

    /// AppKit fires this when the user finishes dragging an edge of
    /// the panel to resize it. We:
    ///   1. Persist the new size as a *logical* size (divided by the
    ///      current zoom) so changing zoom afterwards still scales
    ///      the panel predictably.
    ///   2. Re-snap the panel back into its notch-anchored position
    ///      (`computeRect()`). Edge-dragging can move the panel off
    ///      the notch — dragging the bottom edge keeps the top
    ///      pinned, but dragging the left or right edge does not.
    ///      Recomputing pulls it back so the popup stays glued to
    ///      the menu bar with horizontal centering on the
    ///      (avatar + notch) span.
    nonisolated func windowDidEndLiveResize(_ notification: Notification) {
        Task { @MainActor [weak self] in
            self?.handleResizeFinished()
        }
    }

    private func handleResizeFinished() {
        guard let panel else { return }
        // Save the panel's pixel dimensions directly — no zoom
        // division. The popup window size is decoupled from zoom;
        // Cmd-+ / Cmd-− only changes font/icon scale via
        // `.dorisZoom()` inside the SwiftUI tree.
        AnchorScreenStore.save(expandedSize: panel.frame.size)
        // Re-anchor to the notch with the new size baked in.
        let snapped = computeRect()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            ctx.allowsImplicitAnimation = true
            panel.animator().setFrame(snapped, display: true)
        }
    }

    func hide() {
        panel?.orderOut(nil)
    }

    /// Three-shot relayout in response to a screen-parameters change.
    /// Fires now, again at 300 ms, and again at 1000 ms — covers the
    /// macOS window-server's lazy population of notch/auxiliary-area
    /// geometry after hot-plug. Each call is cheap (computes a frame,
    /// sets the window's origin/size); the redundancy is what makes
    /// the binding stable across plug-in / unplug events.
    private func scheduleAvatarRelayoutsAfterScreenChange() {
        avatarWindow?.relayout()
        for delayMs in [300, 1000] {
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(delayMs) * 1_000_000)
                self?.avatarWindow?.relayout()
            }
        }
    }

    /// Screen the dropdown panel (or, if not visible, the menu-bar
    /// avatar) currently lives on. Used by the "open main window"
    /// command to land the main window on the same display the user
    /// just clicked from, instead of forcing it onto NSScreen.main.
    var currentScreen: NSScreen? {
        // The hidden panel is kept around, and still reports the screen it
        // was last on.
        (panel?.isVisible == true ? panel?.screen : nil) ?? avatarWindow?.screen
    }

    /// Collapse the expanded dropdown (no-op if already idle). Used as
    /// a precondition when opening the main window — the user shouldn't
    /// have two parallel surfaces visible for the same content.
    func collapse() {
        guard case .expanded = model.state else { return }
        model.state = .idle
        hidePanel()
    }

    /// Public entry for the launch path — open the dropdown panel at app
    /// start so the user immediately sees their inbox / notes / today
    /// instead of staring at an empty menu bar. Idempotent: a second call
    /// while already expanded does nothing (vs. `toggleExpanded` which
    /// would collapse it).
    func expand() {
        guard model.state != .expanded else { return }
        model.state = .expanded
        showPanel()
        HeroEvents.shared.greet()
    }

    // Auto-collapse used to fire 8 seconds after expand to keep idle CPU
    // down. With inline note editing in the dropdown that became
    // user-hostile — the panel would disappear out from under whatever
    // they were typing. We've since moved to "panel stays open until the
    // user clicks the avatar (or 'X') to close", and rely on dropping the
    // panel's content on close (`tearDownPanelContent`) to flush all
    // SwiftUI animators when they're done.

    private func buildPanel() {
        let model = self.model
        let container = self.modelContainer
        // Banner click semantics:
        //   - If the message carries an explicit `clickAction` (e.g. the
        //     Claude Code / Codex / ChatGPT integrations always include
        //     `.openURL("claude://")` etc.), execute that action and
        //     dismiss the banner. The user lands straight in the source
        //     app, with Doris staying in its idle menu-bar state.
        //   - If there's no clickAction (CLI calls without `--click-url`,
        //     legacy events), keep the historical "dismiss banner + open
        //     the dropdown" behavior so the click isn't a dead-end.
        //
        // The avatar / logo idle-click path (handled separately, in
        // `onTapIdle`) keeps opening the dropdown — that's the user's
        // single explicit gesture to enter Doris itself.
        let onTapMessage: (AnchorMessage) -> Void = { [weak self] message in
            self?.dismissActiveMessage()
            if let action = message.clickAction {
                Task { @MainActor in ClickActionRouter.execute(action) }
            } else {
                self?.toggleExpanded()
            }
        }
        let onDismissMessage: (AnchorMessage) -> Void = { [weak self] _ in
            self?.dismissActiveMessage()
        }
        let onClose: () -> Void = { [weak self] in
            self?.dismissActiveMessage()
        }
        // Drag is no longer used (the status item lives where macOS puts it). We pass
        // no-op handlers to satisfy AnchorView's API.
        let noopDrag: (CGSize) -> Void = { _ in }
        let rootView = AnyView(
            AnchorView(
                model: model,
                position: .notchAdjacent,
                screenHasNotch: true,
                onTapIdle: { /* status item handles this */ },
                onTapMessage: onTapMessage,
                onDismissMessage: onDismissMessage,
                onCloseExpanded: onClose,
                onDragChanged: noopDrag,
                onDragEnded: noopDrag
            )
            .modelContainer(container)
        )

        if let existing = panel {
            // Reuse the existing NSPanel chrome and just remount the
            // SwiftUI host. We tear `contentViewController` down on hide
            // (so animations stop) and put a fresh one back here on next
            // show.
            existing.contentViewController = NSHostingController(rootView: rootView)
        } else {
            panel = AnchorPanelLayout.makeFloating(initialSize: NSSize(width: 1, height: 1)) {
                rootView
            }
            // Become the panel's window delegate so `windowDidEndLiveResize`
            // (fired when the user finishes dragging an edge to resize)
            // lands on `self.windowDidEndLiveResize(_:)` below, where we
            // persist the new size and re-snap the panel into its
            // notch-anchored position.
            panel?.delegate = self
        }
    }

    // MARK: - Expand / collapse

    /// Clicking the RING behaves exactly like clicking the cat — same window,
    /// same placement, and a second click collapses it again — except that it
    /// also opens the task being focused: the note itself for a main-task
    /// focus, or the parent note with the caret dropped on the matching
    /// checklist line for a sub-task focus.
    private func toggleFocusedTask() {
        let willOpen = !MainWindowController.popup.isMainWindowVisible
        toggleExpanded()
        guard willOpen,
              let s = FocusTimer.shared.session,
              let noteID = s.noteID else { return }
        let info: [AnyHashable: Any] = s.subtaskText.map { ["subtask": $0] } ?? [:]
        // Post now (the editor may already be mounted) AND after a beat (the
        // window is mounting fresh and its subscriber isn't attached yet).
        // Idempotent — re-selecting the same note is a no-op.
        let post = {
            NotificationCenter.default.post(
                name: .dorisOpenNote, object: noteID, userInfo: info)
        }
        post()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: post)
    }

    /// Left click on the cat or a notch number: opens the popup on that page.
    /// Clicking the same one again closes it; clicking another switches page.
    private func togglePopup(on page: NotchPage) {
        let popup = MainWindowController.popup
        if popup.isMainWindowVisible, popupPage == page {
            toggleExpanded()
            return
        }
        if !popup.isMainWindowVisible { toggleExpanded() }
        popupPage = page
        show(page, in: popup.windowID)
    }

    /// Right click on a notch number: the cat's menu, item for item, where
    /// 打开主窗口 lands on that number's Stats tab.
    private func showNumberMenu(for metric: ActivityMetric) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ action: @escaping () -> Void) {
            let item = NSMenuItem(title: title, action: #selector(MenuAction.run), keyEquivalent: "")
            let target = MenuAction(action)
            item.target = target
            item.representedObject = target   // NSMenuItem.target is weak
            menu.addItem(item)
        }
        add(L("Open Main Window", "打开主窗口")) { [weak self] in
            AppCommands.openMainWindow()
            self?.show(.stats(metric), in: MainWindowController.shared.windowID)
        }
        menu.addItem(.separator())
        add(L("Sync Now", "立即同步")) { AppCommands.syncNow() }
        add(L("Settings…", "设置…")) { SettingsWindowController.shared.show() }
        menu.addItem(.separator())
        add(L("Quit Doris", "退出 Doris")) { NSApp.terminate(nil) }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    private func show(_ page: NotchPage, in windowID: String) {
        // Now (the window may already be mounted) and after a beat (it's
        // mounting fresh and its subscriber isn't attached yet).
        let post = {
            NotificationCenter.default.post(name: .dorisShowPage, object: windowID, userInfo: ["page": page])
        }
        post()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: post)
    }

    private func toggleExpanded() {
        // The notch/pet click toggles the POPUP — MainWindowView in its own
        // transient (focus-loss-close) window. It never touches the main
        // window, which stays until the user closes it. Notification
        // banners still use the AnchorView panel via showPanel() /
        // dismissActiveMessage() — only this user-click path is redirected.
        let popup = MainWindowController.popup
        if popup.isMainWindowVisible {
            popup.closeMainWindow()
        } else {
            // Hide any AnchorView panel (e.g. a live banner) first so we
            // never show two surfaces at once, then open the main window
            // BESIDE the pet/avatar at the saved expanded size — the old
            // dropdown's position/size — but transiently (focus-loss closes).
            model.state = .idle
            hidePanel()
            let rect = computeRect(for: .expanded)
            popup.show(frame: rect == .zero ? nil : rect)
            HeroEvents.shared.greet()
        }
    }

    private func dismissActiveMessage() {
        bannerDismissTask?.cancel()
        bannerDismissTask = nil
        model.state = .idle
        hidePanel()
    }

    private func showPanel() {
        // (Re)build the SwiftUI host so the AnchorView tree is freshly
        // mounted. We tear it down on hide to stop animations,
        // so on show we have to put it back.
        if panel == nil || panel?.contentViewController == nil {
            buildPanel()
        }
        guard let panel else { return }
        let target = computeRect()

        // Pin the panel's NSAppearance to Doris's in-app theme so
        // any `Color(light:dark:)` lookups inside the SwiftUI tree
        // resolve against the SAME appearance the rest of the app
        // is using. Without this the panel inherits the system
        // appearance; if the system is in Auto / a different mode
        // than Doris's theme, the SwiftUI `.preferredColorScheme`
        // and the NSAppearance disagree, and dynamic NSColors
        // resolved during render can flicker between the two —
        // showing up as backdrop / text "changing color."
        panel.appearance = NSAppearance(
            named: ThemeSettings.shared.mode == .dark ? .darkAqua : .aqua
        )

        // Instant show — no frame grow, no alpha fade. Snap-on / snap-off
        // avoids any blend with the menu bar / desktop behind it.
        panel.setFrame(target, display: false)
        panel.alphaValue = 1
        panel.orderFrontRegardless()

        // Outside-click auto-dismiss is a popover affordance — only
        // attach it for the expanded panel. Banners auto-dismiss on a
        // timer and fix messages have their own X / tap-to-act paths.
        if case .expanded = model.state {
            installOutsideClickMonitor()
        }
    }

    /// Install a global mouse-down monitor that collapses the panel on
    /// any click outside Doris's own windows. Replaces the dedicated X
    /// close button — the panel now behaves like a popover (clicking
    /// the desktop, another app, or the menu bar dismisses it).
    /// Idempotent — uninstalls any prior monitor first.
    private func installOutsideClickMonitor() {
        if let existing = outsideClickMonitor {
            NSEvent.removeMonitor(existing)
            outsideClickMonitor = nil
        }
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] _ in
            // Global monitors only fire for events outside our own
            // windows, so reaching here already means "click landed
            // somewhere else." Collapse the panel.
            Task { @MainActor [weak self] in
                self?.dismissActiveMessage()
            }
        }
    }

    private func uninstallOutsideClickMonitor() {
        if let monitor = outsideClickMonitor {
            NSEvent.removeMonitor(monitor)
            outsideClickMonitor = nil
        }
    }

    private func hidePanel() {
        uninstallOutsideClickMonitor()
        guard let panel else {
            tearDownPanelContent()
            return
        }
        // Instant hide — matches the snap-on `showPanel`. Earlier
        // we animated alpha 1 → 0 over 0.18s, but during the fade
        // the half-opaque card mixed with the menu bar / desktop
        // colors behind it and read as the backdrop / text shifting.
        // Snap-off avoids the blend.
        //
        // `tearDownPanelContent` still releases the SwiftUI host so
        // any internal `TimelineView` / Canvas inside the dropped
        // view tree stops burning CPU — that's the real reason hide
        // is split into "ordered-out + content-torn-down" rather
        // than just `orderOut(nil)`.
        //
        // Alpha 0 is a backstop: should the window server keep the panel
        // on screen anyway, it draws nothing. `showPanel` sets it back to 1.
        panel.alphaValue = 0
        panel.orderOut(nil)
        tearDownPanelContent()
    }

    private func tearDownPanelContent() {
        // Empty the SwiftUI tree before dropping its host, so nothing in it
        // keeps animating (and burning CPU) should the host outlive us.
        //
        // The panel itself is kept and reused. Closing it and building a new
        // one per banner leaked: AppKit can keep a closed panel alive, and a
        // Mac left running collected hundreds of them under the menu bar.
        (panel?.contentViewController as? NSHostingController<AnyView>)?.rootView = AnyView(EmptyView())
        panel?.contentViewController = nil
    }

    /// A 2-point rect at the bottom-center of the avatar — the panel scales out from
    /// here on show, and back into here on hide.
    private func collapsedRect() -> NSRect {
        if let avatar = avatarWindow {
            let f = avatar.screenFrame
            return NSRect(x: f.midX - 1, y: f.minY - 1, width: 2, height: 2)
        }
        // Avoid `NSScreen.screens.first!` — the force-unwrap embeds the
        // source file path into the runtime trap message, leaking the
        // build-tree path into the .dylib's `__cstring` section. The
        // `guard let` form has the same behavior in practice (we only
        // reach this branch when there's no avatar window, which itself
        // requires a screen) but doesn't bake any path metadata.
        guard let s = NSScreen.screens.first(where: { $0.frame.origin == .zero })
                    ?? NSScreen.main
                    ?? NSScreen.screens.first else {
            return .zero
        }
        return NSRect(x: s.frame.maxX - 16, y: s.frame.maxY - 16, width: 2, height: 2)
    }

    // MARK: - Frame placement

    private func applyFrame(animated: Bool) {
        guard let panel = panel else { return }
        let rect = computeRect()
        if animated {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.28
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 0.92, 0.34, 1.04)
                ctx.allowsImplicitAnimation = true
                panel.animator().setFrame(rect, display: true)
            })
        } else {
            panel.setFrame(rect, display: true)
        }
    }

    /// Compute the panel rect anchored to the avatar window. The panel grows AWAY from
    /// the screen edge: down for top, up for bottom, left for right edge, right for left.
    /// Show the edge avatar or the desktop pet per the current settings.
    /// The edge `avatarWindow` always exists (it anchors banners + provides
    /// the notch layout), but is hidden while the pet is active.
    private func applyPlacement() {
        // The menu-bar avatar (notch logo OR desktop pet) is the app's
        // anchor / launcher — ALWAYS exactly one of the two, chosen by
        // `placement`.
        switch AvatarSettings.shared.placement {
        case .desktop:
            avatarWindow?.hide()
            desktopPet?.show()
        case .edge:
            desktopPet?.hide()
            avatarWindow?.show()
        }
        updateFocusPip()
    }

    // MARK: - Focus pip (the second countdown-ring logo)

    /// Show the focus pip beside/opposite the edge avatar while a session is
    /// running. Hidden in desktop-pet mode (the pet shows the focus overlay on
    /// the character itself) and when finished/idle.
    private func updateFocusPip() {
        // The number tabs dock against the pip, so they follow it.
        defer { updateStatsWings() }
        // Any session shows the ring — running, paused (`II`), or finished
        // (green check). It clears only when the session itself is cleared.
        let hasSession = FocusTimer.shared.session != nil
        // The separate pip is ONLY for a physical notch (its ring can't share
        // the avatar's window across the camera cutout). Every other edge draws
        // the ring inline in the avatar window (`MenuBarModel.focusRing`), so
        // the two are mutually exclusive and never double-render.
        let shouldShow = AvatarSettings.shared.placement == .edge
            && hasSession
            && (avatarWindow?.isRealNotch ?? false)
        guard shouldShow else { focusPip?.hide(); return }
        positionFocusPip()
        focusPip?.show()
    }

    /// Mirror the avatar's notch-extension tab across the screen center, so
    /// the ring hugs the RIGHT of the camera cutout exactly as the cat hugs
    /// the left — identical size, symmetric position.
    ///
    /// Only ever called for a real notch (`updateFocusPip` gates on
    /// `isRealNotch`). `avatar.screenFrame` is the tab's TARGET frame, not
    /// the live window frame: during a drag re-dock the window animates for
    /// 0.22s, and reading the in-flight rect here used to size the pip off
    /// the previous edge tab (44×96) and paint a giant misplaced slab.
    private func positionFocusPip() {
        guard let pip = focusPip, let avatar = avatarWindow, let screen = avatar.screen else { return }
        let c = avatar.screenFrame
        let sf = screen.frame
        guard c.width > 0, c.height > 0 else { return }
        pip.update(frame: NSRect(x: 2 * sf.midX - c.maxX, y: c.minY, width: c.width, height: c.height))
    }

    // MARK: - Activity numbers beside the logo

    /// Lay out the number tabs from the logo's frame and shape:
    /// - real notch: start side left of the logo, end side right of the
    ///   camera cutout (after the focus pip while one runs);
    /// - fake notch / bottom edge: either side of the tab;
    /// - side edges: above (start) and below (end), numbers stacked.
    private func updateStatsWings() {
        guard let startWin = statsStart, let endWin = statsEnd else { return }
        guard AvatarSettings.shared.placement == .edge,
              let avatar = avatarWindow, let screen = avatar.screen,
              avatar.screenFrame.width > 0 else {
            startWin.hide(); endWin.hide()
            avatarWindow?.setJoined(start: false, end: false)
            focusPip?.setJoinedEnd(false)
            return
        }
        let (start, end) = NotchStatsSettings.shared.sides
        let shape = avatar.shape
        let vertical = shape == .edgeLeft || shape == .edgeRight
        // The menu bar beside a real notch is the tightest spot: stack the numbers.
        let stacked = shape == .notchExtension
        let lenStart = stacked ? NotchStatsWindow.stackedLength(start.count)
                               : NotchStatsWindow.length(start.count, vertical: vertical)
        let lenEnd = stacked ? NotchStatsWindow.stackedLength(end.count)
                             : NotchStatsWindow.length(end.count, vertical: vertical)
        // Before reading its frame: joining tightens and re-centres the tab.
        if shape == .notchExtension {
            avatar.setJoined(start: !start.isEmpty, end: false)
            // The pip mirrors the cat's frame, which joining just narrowed.
            if focusPip?.isVisible == true { positionFocusPip() }
        } else {
            avatar.setJoined(start: !start.isEmpty, end: !end.isEmpty, shift: (lenStart - lenEnd) / 2)
        }
        let c = avatar.screenFrame
        let mid = screen.frame.midX
        var pipJoined = false

        func place(_ win: NotchStatsWindow, _ metrics: [ActivityMetric], _ frame: NSRect,
                   _ corners: TabCorners, _ inset: EdgeInsets = EdgeInsets()) {
            guard frame.width > 0, frame.height > 0 else { win.hide(); return }
            win.model.metrics = metrics
            win.model.vertical = vertical
            win.model.stacked = stacked
            win.model.corners = corners
            win.model.inset = inset
            win.show(frame: frame)
        }

        switch shape {
        case .notchExtension:
            // Each side of the cutout takes only the room its numbers need:
            // menu-bar space matters more here than symmetry.
            place(startWin, start, NSRect(x: c.minX - lenStart, y: c.minY, width: lenStart, height: c.height),
                  TabCorners(bottomLeft: true))
            let ov = FocusPipWindow.overshoot
            if let pip = focusPip, pip.isVisible {
                place(endWin, end, NSRect(x: pip.frame.maxX, y: c.minY, width: lenEnd, height: c.height),
                      TabCorners(bottomRight: true))
                pipJoined = lenEnd > 0
            } else {
                // Mirror of the logo's notch side: pokes `ov` into the cutout.
                place(endWin, end, NSRect(x: 2 * mid - c.maxX, y: c.minY, width: lenEnd > 0 ? lenEnd + ov : 0, height: c.height),
                      TabCorners(bottomRight: true), EdgeInsets(top: 0, leading: ov, bottom: 0, trailing: 0))
            }
        case .fakeNotch, .edgeBottom:
            let top = shape == .fakeNotch
            // Same 2 pt nudge as the cat, so numbers and cat share a centre line.
            let nudge = top ? EdgeInsets(top: 0, leading: 0, bottom: 2, trailing: 0)
                            : EdgeInsets(top: 2, leading: 0, bottom: 0, trailing: 0)
            place(startWin, start, NSRect(x: c.minX - lenStart, y: c.minY, width: lenStart, height: c.height),
                  top ? TabCorners(bottomLeft: true) : TabCorners(topLeft: true), nudge)
            place(endWin, end, NSRect(x: c.maxX, y: c.minY, width: lenEnd, height: c.height),
                  top ? TabCorners(bottomRight: true) : TabCorners(topRight: true), nudge)
        case .edgeRight, .edgeLeft:
            // The logo tab overshoots 10 pt off-screen; keep the numbers on
            // the visible part.
            let right = shape == .edgeRight
            let leading: CGFloat = right ? 0 : 10
            let trailing: CGFloat = right ? 10 : 0
            // The padding is uneven (tighter facing the cat): the extra goes on the outer end.
            let extra = NotchStatsWindow.padding - NotchStatsWindow.verticalCatPadding
            place(startWin, start, NSRect(x: c.minX, y: c.maxY, width: c.width, height: lenStart),
                  right ? TabCorners(topLeft: true) : TabCorners(topRight: true),
                  EdgeInsets(top: extra, leading: leading, bottom: 0, trailing: trailing))
            place(endWin, end, NSRect(x: c.minX, y: c.minY - lenEnd, width: c.width, height: lenEnd),
                  right ? TabCorners(bottomLeft: true) : TabCorners(bottomRight: true),
                  EdgeInsets(top: 0, leading: leading, bottom: extra, trailing: trailing))
        }
        focusPip?.setJoinedEnd(pipJoined)
        var pill = c
        for win in [startWin, endWin] where win.isVisible { pill = pill.union(win.frame) }
        startWin.pillFrame = pill
        endWin.pillFrame = pill
    }

    // MARK: - Drag dock / detach (logo ↔ desktop pet)

    /// Live during a drag of either the edge logo or the pet: show the dashed
    /// drop-preview where it would land if released now.
    private func previewAvatarDrag(cursor: CGPoint, windowCenter: CGPoint) {
        // The number tabs re-dock when the logo lands (relayout → updateFocusPip).
        statsStart?.hide(); statsEnd?.hide()
        guard let screen = AvatarSnap.screen(containing: cursor) else { snapPreview.hide(); return }
        let target = AvatarSnap.evaluate(center: cursor, screen: screen)
        let w = AvatarSettings.shared.petSize.width
        // Desktop preview is centered on the dragged WINDOW (so the dashed
        // frame tracks the pet/logo); edge preview uses the real logo frame.
        let frame = AvatarSnap.previewFrame(for: target, center: windowCenter, screen: screen,
                                            petSize: CGSize(width: w, height: w * 1.5))
        snapPreview.show(frame: frame)
    }

    /// Edge logo released at `center`. Returns true if it detached to the
    /// desktop (placement switched to pet); false → the edge window snaps to
    /// the nearest edge itself.
    private func commitEdgeDrag(cursor: CGPoint, windowCenter: CGPoint) -> Bool {
        snapPreview.hide()
        guard let screen = AvatarSnap.screen(containing: cursor) else { return false }
        if case .desktop = AvatarSnap.evaluate(center: cursor, screen: screen) {
            let w = AvatarSettings.shared.petSize.width
            // Land the pet where the preview was (around the logo center).
            AvatarSettings.shared.petPosition = CGPoint(x: windowCenter.x - w / 2, y: windowCenter.y - (w * 1.5) / 2)
            AvatarSettings.shared.placement = .desktop   // → applyPlacement shows the pet
            return true
        }
        return false
    }

    /// Pet released at `center`. Returns true if it docked to an edge
    /// (placement switched to edge); false → it stays a free pet.
    private func commitPetDrag(cursor: CGPoint, windowCenter: CGPoint) -> Bool {
        _ = windowCenter   // docking uses the cursor; center kept for symmetry
        snapPreview.hide()
        guard let screen = AvatarSnap.screen(containing: cursor) else { return false }
        if case .edge(let edge) = AvatarSnap.evaluate(center: cursor, screen: screen) {
            AnchorScreenStore.save(screen: screen)
            AnchorScreenStore.save(edge: edge)
            AvatarSettings.shared.placement = .edge      // → applyPlacement shows the edge logo
            return true
        }
        return false
    }

    /// Panel rect when the avatar is a free desktop pet: centered on the pet,
    /// below it (or above if there's no room), clamped to the screen.
    private func petAnchoredRect(petFrame: NSRect, size: CGSize, screen: NSScreen) -> NSRect {
        let vf = screen.visibleFrame
        var x = petFrame.midX - size.width / 2
        var y = petFrame.minY - 6 - size.height          // below the pet
        if y < vf.minY + 8 { y = petFrame.maxY + 6 }      // flip above
        x = min(max(x, vf.minX + 8), vf.maxX - size.width - 8)
        y = min(max(y, vf.minY + 8), vf.maxY - size.height - 8)
        return NSRect(x: x, y: y, width: size.width, height: size.height)
    }

    /// Notification rect dropping from the top-center (camera-notch) of a
    /// display — used for banners / fixes while the avatar is a desktop pet,
    /// so notifications appear at the notch regardless of where the pet (or
    /// the hidden edge logo's saved edge) happens to be.
    private func topNotchRect(size: CGSize, screen: NSScreen) -> NSRect {
        let s = screen.frame
        let vf = screen.visibleFrame
        let x = min(max(s.midX - size.width / 2, s.minX + 6), s.maxX - size.width - 6)
        let y = vf.maxY - size.height        // flush under the menu bar / notch
        return NSRect(x: x, y: y, width: size.width, height: size.height)
    }

    private func computeRect() -> NSRect { computeRect(for: model.state) }

    /// Same as `computeRect()` but for an explicit state — lets callers
    /// (e.g. opening the transient main window from the notch/pet click)
    /// request the EXPANDED rect (beside the pet/avatar at the saved
    /// expanded size) without having to mutate `model.state`.
    private func computeRect(for state: AnchorState) -> NSRect {
        let (width, height): (CGFloat, CGFloat)
        switch state {
        case .idle:
            return .zero
        case .banner:
            width = AnchorPanelLayout.bannerWidth
            height = AnchorPanelLayout.bannerHeight
        case .fix:
            width = AnchorPanelLayout.fixWidth
            height = AnchorPanelLayout.fixHeight
        case .expanded:
            // Saved size wins if the user has manually resized — kept
            // in raw pixels (no zoom multiplication). Zoom affects
            // font / icon scale inside the panel via `.dorisZoom()`,
            // NOT the panel window's outer dimensions. Drag the
            // border to resize the window; press Cmd-+ to scale
            // content within whatever size you chose.
            let saved = AnchorScreenStore.savedExpandedSize()
                ?? CGSize(width: Self.expandedWidth, height: Self.expandedHeight)
            width = saved.width
            height = saved.height
        }

        // Desktop-pet mode placement:
        //  • expanded dropdown → beside the pet (click-me → menu beside me)
        //  • banner / fix notifications → drop from the TOP NOTCH of the pet's
        //    display. NOT from the pet, and NOT from the hidden edge logo
        //    (whose saved edge may be bottom/left/right — which is why
        //    notifications were appearing mid-screen-bottom). They shouldn't
        //    chase the pet around either.
        if AvatarSettings.shared.placement == .desktop,
           let petScreen = desktopPet?.screen {
            let size = CGSize(width: width, height: height)
            if state == .expanded, let petFrame = desktopPet?.frame {
                return petAnchoredRect(petFrame: petFrame, size: size, screen: petScreen)
            }
            return topNotchRect(size: size, screen: petScreen)
        }

        if let avatar = avatarWindow, let screen = avatar.screen {
            let aFrame = avatar.screenFrame
            let s = screen.frame
            // Zero-gap on the `.top` edge so the dropdown's flat top
            // edge sits flush against the bottom of the avatar / menu
            // bar — gives the "growing out of the notch" illusion. Side
            // edges still use a small visual gap because there's no
            // notch-merge story there.
            let gap: CGFloat = (avatar.edge == .top) ? 0 : 6

            // The panel anchors to the screen edge the avatar lives on, but the
            // horizontal centering rule differs for the `.top` edge: on a notched
            // display where the avatar parks beside the notch, "screen-centered"
            // looks visually off because the (avatar + notch) span is not centered
            // on the screen — the avatar is to the left of center. Centering the
            // panel under the visual group (avatar's outer edge → notch's far
            // edge) makes the dropdown read as belonging to the logo.
            switch avatar.edge {
            case .top:
                let panelX: CGFloat
                if #available(macOS 12.0, *),
                   screen.safeAreaInsets.top > 0,
                   let leftArea = screen.auxiliaryTopLeftArea,
                   let rightArea = screen.auxiliaryTopRightArea {
                    // Combined span = from whichever of (avatar.minX, leftArea.maxX)
                    // is further left, to whichever of (avatar.maxX, rightArea.minX)
                    // is further right. Currently the avatar parks left of the
                    // notch so `combinedLeft = aFrame.minX` and `combinedRight =
                    // rightArea.minX` (the notch's right edge); but doing it via
                    // min/max keeps the math correct if the avatar ever lands
                    // right of the notch.
                    _ = leftArea  // referenced for symmetry / future right-of-notch case
                    let combinedLeft = min(aFrame.minX, leftArea.maxX)
                    let combinedRight = max(aFrame.maxX, rightArea.minX)
                    let combinedMid = (combinedLeft + combinedRight) / 2
                    // Clamp so the panel never overflows the screen with a small
                    // visual inset on whichever side it bumps into.
                    let inset: CGFloat = 6
                    let unclamped = combinedMid - width / 2
                    panelX = min(max(unclamped, s.minX + inset), s.maxX - width - inset)
                } else {
                    // No notch — fall back to screen-centered, which matches the
                    // fake-notch idle placement at midX.
                    panelX = s.midX - width / 2
                }
                let y = aFrame.minY - gap - height
                return NSRect(x: panelX, y: y, width: width, height: height)
            case .bottom:
                // Grow upward from the screen's bottom edge, horizontally centered.
                let x = s.midX - width / 2
                let y = aFrame.maxY + gap
                return NSRect(x: x, y: y, width: width, height: height)
            case .right:
                // Grow leftward from the right edge, vertically centered.
                let x = aFrame.minX - gap - width
                let y = s.midY - height / 2
                return NSRect(x: x, y: y, width: width, height: height)
            case .left:
                // Grow rightward from the left edge, vertically centered.
                let x = aFrame.maxX + gap
                let y = s.midY - height / 2
                return NSRect(x: x, y: y, width: width, height: height)
            }
        }

        // Fallback: top-right of the primary screen. (See `collapsedRect`
        // for why we don't `force-unwrap NSScreen.screens.first` here —
        // the trap message would leak the source path.)
        guard let s = NSScreen.screens.first(where: { $0.frame.origin == .zero })
                    ?? NSScreen.main
                    ?? NSScreen.screens.first else {
            return .zero
        }
        let pad: CGFloat = 6
        return NSRect(
            x: s.frame.maxX - width - pad,
            y: s.frame.maxY - height - 32,
            width: width,
            height: height
        )
    }

    // MARK: - NotificationPresenter

    nonisolated func presentBanner(_ message: PresentableMessage) {
        let m = AnchorMessage(
            id: message.id,
            title: message.title,
            body: message.body,
            iconName: message.iconName ?? message.source.sfSymbol,
            source: message.source,
            level: message.level,
            displayMode: .banner,
            receivedAt: message.receivedAt,
            clickAction: message.clickAction
        )
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.model.flashNotifyReaction()
            HeroEvents.shared.alert()
            self.model.state = .banner(message: m)
            self.showPanel()
            self.bannerDismissTask?.cancel()
            // Level-driven duration (info 1.5s, reminder 4s) plus a
            // +2s bump for agent-completion sources (Claude Code /
            // Codex) so their banner is easier to catch — see
            // AnchorMessage.bannerDuration. Critical would be .infinity
            // but routes through `presentFix` and never reaches here.
            let duration = m.bannerDuration
            self.bannerDismissTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
                guard !Task.isCancelled else { return }
                if case .banner(let current) = self?.model.state, current.id == m.id {
                    self?.dismissActiveMessage()
                }
            }
        }
    }

    nonisolated func presentFix(_ message: PresentableMessage) {
        let m = AnchorMessage(
            id: message.id,
            title: message.title,
            body: message.body,
            iconName: message.iconName ?? message.source.sfSymbol,
            source: message.source,
            level: message.level,
            displayMode: .fix,
            receivedAt: message.receivedAt,
            clickAction: message.clickAction
        )
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.bannerDismissTask?.cancel()
            self.bannerDismissTask = nil
            self.model.flashNotifyReaction()
            HeroEvents.shared.alert()
            self.model.state = .fix(message: m)
            self.showPanel()
        }
    }

    nonisolated func dismiss(messageID: UUID) {
        Task { @MainActor [weak self] in
            self?.dismissActiveMessage()
        }
    }
}

/// Block target for the notch numbers' NSMenu items.
private final class MenuAction: NSObject {
    private let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @objc func run() { action() }
}
