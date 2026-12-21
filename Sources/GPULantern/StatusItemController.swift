import AppKit
import Combine
import SwiftUI

private struct StatusItemContent: Equatable {
    let iconOnly: Bool
    let title: String
    let accessibilityDescription: String
    let toolTip: String
}

/// Manages the menu bar status item and the arrow-less, zero-gap floating panel.
///
/// Key geometry invariants:
/// - No `NSPopover` arrow; borderless `GPULanternFloatingPanel` (`NSPanel`).
/// - Top edge sits flush against the menu bar bottom (`topGap == 0`), expanding
///   down and right from the status item's leading edge and clamping inside
///   `visibleFrame`.
/// - An active `GPULanternPanelAnchorSession` locks anchor & display coordinates
///   for the lifetime of an open panel so in-panel navigation (overview ↔ detail),
///   refreshes, expand/collapse, appearance/material toggles, and brief anchor
///   loss never drift; genuine display changes cleanly re-clamp.
@MainActor
final class StatusItemController: NSObject {
    var showSettingsAction: (() -> Void)?
    var showHistoryAction: (() -> Void)?
    var checkForUpdatesAction: (() -> Void)?
    var canCheckForUpdates: () -> Bool = { false }

    private let store: NVBeaconStore
    private let settingsOpenBridge: SettingsOpenBridge
    private let statusItem: NSStatusItem
    let panel: GPULanternFloatingPanel
    private let dismissal = GPULanternPanelDismissalMonitor()
    private let menu = NSMenu()
    private var cancellables = Set<AnyCancellable>()

    private lazy var settingsMenuItem = NSMenuItem(title: "", action: #selector(openSettings), keyEquivalent: ",")
    private lazy var quitMenuItem = NSMenuItem(title: "", action: #selector(quit), keyEquivalent: "q")
    private lazy var refreshMenuItem = NSMenuItem(title: "", action: #selector(refreshNow), keyEquivalent: "r")
    private lazy var historyMenuItem = NSMenuItem(title: "", action: #selector(openHistory), keyEquivalent: "")
    private lazy var checkForUpdatesMenuItem = NSMenuItem(title: "", action: #selector(checkForUpdates), keyEquivalent: "")
    private lazy var displayModeMenuItem = NSMenuItem(title: "", action: #selector(toggleDisplayMode), keyEquivalent: "")
    private lazy var keepOnTopMenuItem = NSMenuItem(title: "", action: #selector(toggleKeepOnTop), keyEquivalent: "")
    private lazy var materialMenuItem = NSMenuItem(title: "", action: #selector(toggleMaterial), keyEquivalent: "")
    private lazy var compactModeMenuItem = NSMenuItem(title: "", action: #selector(toggleCompactMode), keyEquivalent: "")

    private lazy var monitorWindowController = MonitorWindowController(store: store) { [unowned self] in
        NSHostingController(
            rootView: StatusMenuView(
                store: store,
                onContentHeightChange: { _ in },
                onOpenHistory: { [weak self] in self?.showHistoryAction?() },
                onOpenSettings: { [weak self] in self?.showSettingsAction?() },
                presentation: .window
            )
        )
    }

    private var appliedDisplayMode: MonitorDisplayMode
    private var settingsRelayHostingView: NSHostingView<SettingsActionRelayView>?
    private var hosting: NSHostingController<StatusMenuView>?
    private var appliedStatusItemContent: StatusItemContent?
    private var appliedAppearanceMode: AppAppearanceMode?
    private var appliedMaterialStyle: PanelMaterialStyle?
    private var appliedPanelWidth: CGFloat?

    private(set) var isPanelVisible = false
    private(set) var anchorSession: GPULanternPanelAnchorSession?
    private var lastReportedContentHeight: CGFloat = 0
    private var pendingContentHeight: CGFloat?
    private var contentHeightApplyScheduled = false
    private var isSynchronizingPanelContent = false
    private var escapeMonitor: Any?
    private var isStopped = false

    /// Optional overrides for standalone deterministic demo/testing without relying
    /// on host menu bar placement or desktop geometry.
    var anchorOverrideProvider: (() -> (screenFrame: CGRect, visibleFrame: CGRect, anchorFrame: CGRect?)?)?

    init(
        store: NVBeaconStore,
        settingsOpenBridge: SettingsOpenBridge,
        createsStatusItem: Bool = true
    ) {
        self.store = store
        self.settingsOpenBridge = settingsOpenBridge
        self.statusItem = NSStatusBar.system.statusItem(
            withLength: createsStatusItem ? NSStatusItem.variableLength : 0
        )
        self.appliedDisplayMode = store.settings.displayMode
        let initialWidth = CGFloat(store.settings.resolvedPopoverWidth)
        self.panel = GPULanternFloatingPanel(
            contentRect: NSRect(
                x: 0, y: 0,
                width: initialWidth,
                height: GPULanternPresentation.defaultMaximumHeight
            ),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        super.init()

        configurePanel()
        configureMenu()
        if createsStatusItem {
            configureStatusItem()
        } else {
            statusItem.isVisible = false
        }
        bindStore()
        observeSystemDisplayChanges()
        if createsStatusItem {
            updateStatusItemAppearance()
        }

        if appliedDisplayMode == .window && !store.isOfflineDemo {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self else { return }
                monitorWindowController.show(anchor: statusItemScreenFrame)
            }
        }
    }

    var contentHostingView: NSView? {
        hosting?.view
    }

    var isAnchorReady: Bool {
        if let override = anchorOverrideProvider?() {
            return override.anchorFrame != nil
        }
        guard let button = statusItem.button else { return false }
        let screen = anchorScreen(button: button)
        return presentationAnchorFrame(button: button, screen: screen) != nil
    }

    // MARK: - Panel Lifecycle

    /// The real item can have a provisional AppKit frame for a few turns.
    /// Do not open a disconnected right-edge panel while that frame settles.
    func openPanelWhenAnchorReady(skipFade: Bool = false) {
        if isAnchorReady {
            openPanel(skipFade: skipFade)
            return
        }
        Task { @MainActor [weak self] in
            for _ in 0..<16 {
                try? await Task.sleep(for: .milliseconds(25))
                guard let self, !self.isStopped, !self.isPanelVisible else { return }
                if self.isAnchorReady {
                    self.openPanel(skipFade: skipFade)
                    return
                }
            }
        }
    }

    func openPanel(skipFade: Bool = false) {
        guard !isStopped, !isPanelVisible else { return }
        let geometry = resolveCurrentDisplayGeometry()
        let session = GPULanternPanelAnchorSession(
            anchorFrame: geometry.anchorFrame,
            visibleFrame: geometry.visibleFrame,
            screenFrame: geometry.screenFrame
        )
        let panelWidth = CGFloat(store.settings.resolvedPopoverWidth)
        let heightCeiling = configuredHeightCeiling(for: session)

        lastReportedContentHeight = 0
        pendingContentHeight = nil

        let host = NSHostingController(
            rootView: StatusMenuView(
                store: store,
                onContentHeightChange: { [weak self] height in
                    self?.contentHeightChanged(height)
                },
                onOpenHistory: { [weak self] in
                    self?.closePanel()
                    self?.showHistoryAction?()
                },
                onOpenSettings: { [weak self] in
                    self?.openSettings()
                },
                presentation: .popover
            )
        )
        // Single height authority: disable hosting auto-sizing so SwiftUI never
        // fights the floating panel shell or centers vertically on resize.
        host.sizingOptions = []
        host.view.translatesAutoresizingMaskIntoConstraints = true
        host.view.autoresizingMask = []
        hosting = host
        anchorSession = session
        appliedAppearanceMode = store.settings.appearanceMode
        appliedMaterialStyle = store.settings.panelMaterialStyle
        appliedPanelWidth = panelWidth

        let maxH = session.maximumHeight(ceiling: heightCeiling)
        host.view.frame = NSRect(x: 0, y: 0, width: panelWidth, height: maxH)
        host.view.layoutSubtreeIfNeeded()
        let initialHeight = measuredPanelHeight(host: host, session: session, ceiling: heightCeiling)
        let target = session.resolveFrame(
            panelWidth: panelWidth,
            contentHeight: initialHeight,
            ceiling: heightCeiling
        )

        let nativeAppearance = GPULanternPresentation.windowAppearance(for: store.settings.appearanceMode)
        panel.appearance = nativeAppearance
        host.view.appearance = nativeAppearance
        let shell = makeShell(content: host.view, appearance: nativeAppearance)
        panel.contentView = shell
        applyPanelFrame(target, display: false)

        isPanelVisible = true
        statusItem.button?.highlight(true)
        panel.alphaValue = skipFade ? 1 : 0
        panel.makeKeyAndOrderFront(nil)
        panel.displayIfNeeded()
        host.view.layoutSubtreeIfNeeded()

        // One settle pass once on screen (without moving anchor or width).
        let settledHeight = measuredPanelHeight(host: host, session: session, ceiling: heightCeiling)
        let settledTarget = session.resolveFrame(
            panelWidth: panelWidth,
            contentHeight: settledHeight,
            ceiling: heightCeiling
        )
        if abs(settledTarget.height - panel.frame.height) > 0.5 || settledTarget != panel.frame {
            applyPanelFrame(settledTarget, display: false)
        }
        anchorSession = session

        updateDismissalMonitor()
        installEscapeMonitor()
        if skipFade {
            panel.alphaValue = 1
        } else {
            fadeInPanel()
        }
    }

    func closePanel() {
        guard isPanelVisible || hosting != nil else { return }
        isPanelVisible = false
        statusItem.button?.highlight(false)
        pendingContentHeight = nil
        dismissal.stop()
        removeEscapeMonitor()
        panel.orderOut(nil)
        hosting?.view.removeFromSuperview()
        hosting = nil
        panel.contentView = nil
        anchorSession = nil
    }

    /// Re-evaluates display geometry after a screen parameter change notification.
    /// Spurious notifications with identical display geometry leave `panel.frame`
    /// completely untouched (0 pt drift); genuine display changes re-clamp cleanly.
    @objc func screenParametersDidChange() {
        guard isPanelVisible, !isStopped, var session = anchorSession else { return }
        let live = resolveCurrentDisplayGeometry()
        let genuinelyChanged = session.reconcileDisplayChange(
            liveScreenFrame: live.screenFrame,
            liveVisibleFrame: live.visibleFrame,
            liveAnchor: live.anchorFrame
        )
        anchorSession = session
        guard genuinelyChanged else { return }

        let panelWidth = CGFloat(store.settings.resolvedPopoverWidth)
        let ceiling = configuredHeightCeiling(for: session)
        let desiredHeight = lastReportedContentHeight > 1 ? lastReportedContentHeight : panel.frame.height
        let target = session.resolveFrame(
            panelWidth: panelWidth,
            contentHeight: desiredHeight,
            ceiling: ceiling
        )
        if panel.frame != target {
            applyPanelFrame(target, display: true)
        }
    }

    /// Simulates or handles a transient anchor probe while the panel is visible.
    /// Does not drift an already-anchored session if the status item briefly
    /// reports `nil` or a provisional rect.
    func handleTransientAnchorLoss(_ liveAnchor: CGRect? = nil) {
        guard isPanelVisible, var session = anchorSession else { return }
        session.observeAnchorProbe(liveAnchor)
        anchorSession = session
    }

    /// Synchronously flushes any pending height/layout update (useful for
    /// deterministic scripted demo verification).
    func settleLayoutSynchronously() {
        guard isPanelVisible, let host = hosting, let session = anchorSession else { return }
        host.view.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()
        let panelWidth = CGFloat(store.settings.resolvedPopoverWidth)
        let ceiling = configuredHeightCeiling(for: session)
        let height = measuredPanelHeight(host: host, session: session, ceiling: ceiling)
        let target = session.resolveFrame(
            panelWidth: panelWidth,
            contentHeight: height,
            ceiling: ceiling
        )
        if panel.frame != target {
            applyPanelFrame(target, display: true)
        } else {
            synchronizePanelContent(to: panel.frame.size)
        }
    }

    func stop() {
        guard !isStopped else { return }
        isStopped = true
        dismissal.stop()
        removeEscapeMonitor()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        closePanel()
        panel.onCancel = nil
        NSStatusBar.system.removeStatusItem(statusItem)
    }

    // MARK: - Actions

    @objc private func handleStatusItemClick(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp
            || (event?.type == .leftMouseDown && event?.modifierFlags.contains(.control) == true) {
            showContextMenu()
            return
        }
        if store.settings.displayMode == .window {
            monitorWindowController.toggle(anchor: statusItemScreenFrame)
        } else if isPanelVisible {
            closePanel()
        } else {
            openPanelWhenAnchorReady()
        }
    }

    @objc private func openSettings() {
        closePanel()
        showSettingsAction?()
    }

    @objc private func quit() {
        NSApplication.shared.terminate(nil)
    }

    @objc private func refreshNow() {
        store.refreshNow()
    }

    @objc private func openHistory() {
        closePanel()
        showHistoryAction?()
    }

    @objc private func checkForUpdates() {
        closePanel()
        checkForUpdatesAction?()
    }

    @objc private func toggleDisplayMode() {
        store.setDisplayMode(store.settings.displayMode == .window ? .popover : .window)
    }

    @objc private func toggleKeepOnTop() {
        store.setKeepsWindowOnTop(!store.settings.keepsWindowOnTop)
    }

    @objc private func toggleMaterial() {
        store.setPanelMaterialStyle(store.settings.panelMaterialStyle.toggled)
    }

    @objc private func toggleCompactMode() {
        store.setCompactMetricsMode(!store.settings.compactMetricsMode)
    }

    // MARK: - Configuration & Bindings

    private func configurePanel() {
        panel.isFloatingPanel = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.animationBehavior = .none
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.onCancel = { [weak self] in
            guard let self else { return }
            if self.store.selectedGPUDetail != nil {
                self.store.clearGPUDetail()
            } else {
                self.closePanel()
            }
        }
    }

    private func configureMenu() {
        settingsMenuItem.target = self
        quitMenuItem.target = self
        displayModeMenuItem.target = self
        keepOnTopMenuItem.target = self
        refreshMenuItem.target = self
        historyMenuItem.target = self
        checkForUpdatesMenuItem.target = self
        materialMenuItem.target = self
        compactModeMenuItem.target = self
        menu.autoenablesItems = false
        menu.items = [
            refreshMenuItem,
            historyMenuItem,
            .separator(),
            compactModeMenuItem,
            materialMenuItem,
            displayModeMenuItem,
            keepOnTopMenuItem,
            .separator(),
            checkForUpdatesMenuItem,
            settingsMenuItem,
            .separator(),
            quitMenuItem,
        ]
        updateMenuTitles()
    }

    private func configureStatusItem() {
        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(handleStatusItemClick(_:))
        // Left mouse-down matches native macOS menu bar dropdowns and prevents
        // outside-click close-then-reopen double-toggle bugs.
        button.sendAction(on: [.leftMouseDown, .rightMouseUp])
        button.imagePosition = .imageLeft
        button.setAccessibilityTitle("GPU Lantern")

        let relayHostingView = NSHostingView(rootView: SettingsActionRelayView(bridge: settingsOpenBridge))
        relayHostingView.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(relayHostingView)
        NSLayoutConstraint.activate([
            relayHostingView.leadingAnchor.constraint(equalTo: button.leadingAnchor),
            relayHostingView.topAnchor.constraint(equalTo: button.topAnchor),
            relayHostingView.widthAnchor.constraint(equalToConstant: 1),
            relayHostingView.heightAnchor.constraint(equalToConstant: 1),
        ])
        settingsRelayHostingView = relayHostingView
    }

    private func bindStore() {
        store.objectWillChange
            .debounce(for: .milliseconds(30), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                self?.syncPanelAndStatusItemFromStore()
            }
            .store(in: &cancellables)

        store.$settings
            .map { ($0.displayMode, $0.keepsWindowOnTop) }
            .removeDuplicates { $0 == $1 }
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                applyDisplayModeIfNeeded()
                monitorWindowController.applyKeepOnTop()
                updateMenuTitles()
            }
            .store(in: &cancellables)
    }

    private func observeSystemDisplayChanges() {
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(accessibilityDisplayOptionsChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersDidChange),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    func syncPanelAndStatusItemFromStore() {
        if statusItem.isVisible {
            updateStatusItemAppearance()
        }
        updatePanelAppearanceAndMaterialIfNeeded()
        updatePanelWidthOrHeightModeIfNeeded()
        updateDismissalMonitor()
    }

    private func applyDisplayModeIfNeeded() {
        let mode = store.settings.displayMode
        guard mode != appliedDisplayMode else { return }
        appliedDisplayMode = mode
        switch mode {
        case .window:
            closePanel()
            monitorWindowController.show(anchor: statusItemScreenFrame)
        case .popover:
            monitorWindowController.hide()
            if !isPanelVisible {
                openPanel()
            }
        }
    }

    private func updateStatusItemAppearance() {
        guard let button = statusItem.button else { return }
        let content = StatusItemContent(
            iconOnly: store.settings.menuBarDisplayMode == .iconOnly,
            title: store.menuBarTitle,
            accessibilityDescription: store.settings.resolvedLanguage.text("GPU Lantern", "GPU Lantern", "GPU Lantern"),
            toolTip: store.menuBarToolTip
        )
        let applied = appliedStatusItemContent
        guard content != applied else { return }

        if content.iconOnly != applied?.iconOnly {
            statusItem.length = content.iconOnly ? NSStatusItem.squareLength : NSStatusItem.variableLength
            button.imagePosition = content.iconOnly ? .imageOnly : .imageLeft
        }
        if content.title != applied?.title {
            button.title = content.title
        }
        if button.image == nil || content.accessibilityDescription != applied?.accessibilityDescription {
            button.image = GPULanternBrandMark.templateImage(
                size: 16,
                accessibilityDescription: content.accessibilityDescription
            )
        }
        if content.toolTip != applied?.toolTip {
            button.toolTip = content.toolTip
        }
        appliedStatusItemContent = content
    }

    private func updateMenuTitles() {
        let language = store.settings.resolvedLanguage
        settingsMenuItem.title = language.text("Settings…", "설정…", "设置…")
        quitMenuItem.title = language.text("Quit GPU Lantern", "GPU Lantern 종료", "退出 GPU Lantern")
        let windowMode = store.settings.displayMode == .window
        displayModeMenuItem.title = windowMode
            ? language.text("Show as Floating Panel", "패널로 보기", "显示为浮动面板")
            : language.text("Show as Window", "창으로 보기", "显示为窗口")
        keepOnTopMenuItem.title = language.text("Keep Window on Top", "항상 위에 표시", "窗口置顶")
        keepOnTopMenuItem.state = store.settings.keepsWindowOnTop ? .on : .off
        keepOnTopMenuItem.isHidden = !windowMode
        compactModeMenuItem.title = language.text("Compact Key Metrics", "컴팩트 주요 지표", "紧凑关键指标模式")
        compactModeMenuItem.state = store.settings.compactMetricsMode ? .on : .off
        materialMenuItem.title = store.settings.panelMaterialStyle == .liquidGlass
            ? language.text("Switch to Frosted Glass", "반투명 유리로 전환", "切换为毛玻璃材质")
            : language.text("Switch to Liquid Glass", "리퀴드 글래스로 전환", "切换为液态玻璃材质")
        refreshMenuItem.title = language.text("Refresh Now", "지금 새로고침", "立即刷新")
        refreshMenuItem.isEnabled = store.settings.isConfigured
        historyMenuItem.title = language.text("GPU History…", "GPU 기록…", "GPU 使用记录…")
        historyMenuItem.isHidden = !store.settings.recordsGPUHistory
        checkForUpdatesMenuItem.title = language.text("Check for Updates…", "업데이트 확인…", "检查更新…")
        checkForUpdatesMenuItem.isEnabled = canCheckForUpdates()
    }

    private func showContextMenu() {
        closePanel()
        updateMenuTitles()
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    // MARK: - Sizing & Shell Synchronization (Zero Drift)

    private func makeShell(content: NSView, appearance: NSAppearance?) -> GPULanternPanelShellView {
        GPULanternPanelShellView(
            content: content,
            cornerRadius: GPULanternPresentation.floatingPanelCornerRadius,
            material: store.settings.panelMaterialStyle,
            reduceTransparency: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency,
            appearance: appearance
        )
    }

    private func configuredHeightCeiling(for session: GPULanternPanelAnchorSession) -> CGFloat {
        switch store.settings.popoverHeightMode {
        case .automatic:
            return GPULanternPresentation.defaultMaximumHeight
        case .fixed:
            return CGFloat(store.settings.resolvedPopoverHeight)
        }
    }

    private func measuredPanelHeight(
        host: NSHostingController<StatusMenuView>,
        session: GPULanternPanelAnchorSession,
        ceiling: CGFloat
    ) -> CGFloat {
        if store.settings.popoverHeightMode == .fixed {
            return GPULanternFloatingPanelLayout.panelHeight(
                contentHeight: CGFloat(store.settings.resolvedPopoverHeight),
                fitting: session.visibleFrame,
                anchorFrame: session.anchorFrame,
                screenFrame: session.screenFrame,
                ceiling: ceiling
            )
        }
        let maxH = session.maximumHeight(ceiling: ceiling)
        let measured: CGFloat
        if lastReportedContentHeight > 1 {
            measured = lastReportedContentHeight
        } else {
            let fitted = host.sizeThatFits(
                in: NSSize(width: CGFloat(store.settings.resolvedPopoverWidth), height: maxH)
            )
            measured = fitted.height > 1 ? fitted.height : maxH
        }
        return GPULanternFloatingPanelLayout.panelHeight(
            contentHeight: measured,
            fitting: session.visibleFrame,
            anchorFrame: session.anchorFrame,
            screenFrame: session.screenFrame,
            ceiling: ceiling
        )
    }

    private func contentHeightChanged(_ height: CGFloat) {
        guard height.isFinite, height > 0 else { return }
        lastReportedContentHeight = height
        guard isPanelVisible, let session = anchorSession else { return }
        let ceiling = configuredHeightCeiling(for: session)
        let targetHeight = GPULanternFloatingPanelLayout.panelHeight(
            contentHeight: height,
            fitting: session.visibleFrame,
            anchorFrame: session.anchorFrame,
            screenFrame: session.screenFrame,
            ceiling: ceiling
        )
        guard abs(targetHeight - panel.frame.height) > 0.5 else {
            pendingContentHeight = nil
            return
        }
        pendingContentHeight = height
        guard !contentHeightApplyScheduled else { return }
        contentHeightApplyScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.contentHeightApplyScheduled = false
            self.applyPendingContentHeight()
        }
    }

    private func applyPendingContentHeight() {
        guard let height = pendingContentHeight else { return }
        pendingContentHeight = nil
        guard isPanelVisible, let session = anchorSession else { return }
        let panelWidth = CGFloat(store.settings.resolvedPopoverWidth)
        let ceiling = configuredHeightCeiling(for: session)
        let target = session.resolveFrame(
            panelWidth: panelWidth,
            contentHeight: height,
            ceiling: ceiling
        )
        guard abs(target.height - panel.frame.height) > 0.5 || abs(target.maxY - panel.frame.maxY) > 0.5 else { return }
        applyPanelFrame(target, display: true)
    }

    private func updatePanelWidthOrHeightModeIfNeeded() {
        guard isPanelVisible, let session = anchorSession else { return }
        let panelWidth = CGFloat(store.settings.resolvedPopoverWidth)
        let ceiling = configuredHeightCeiling(for: session)
        let desiredHeight = store.settings.popoverHeightMode == .fixed
            ? CGFloat(store.settings.resolvedPopoverHeight)
            : (lastReportedContentHeight > 1 ? lastReportedContentHeight : panel.frame.height)
        let target = session.resolveFrame(
            panelWidth: panelWidth,
            contentHeight: desiredHeight,
            ceiling: ceiling
        )
        if appliedPanelWidth != panelWidth || abs(target.height - panel.frame.height) > 0.5 {
            appliedPanelWidth = panelWidth
            applyPanelFrame(target, display: true)
        }
    }

    private func updatePanelAppearanceAndMaterialIfNeeded() {
        let appearance = store.settings.appearanceMode
        let material = store.settings.panelMaterialStyle
        let appearanceChanged = appearance != appliedAppearanceMode
        let materialChanged = material != appliedMaterialStyle
        guard appearanceChanged || materialChanged else { return }

        appliedAppearanceMode = appearance
        appliedMaterialStyle = material
        let native = GPULanternPresentation.windowAppearance(for: appearance)
        panel.appearance = native
        hosting?.view.appearance = native
        if isPanelVisible {
            rebuildShellInPlace(appearance: native)
        }
    }

    /// Rebuilds the glass/frosted shell while preserving the exact `panel.frame`
    /// so toggling Light/Dark or Liquid Glass/Frosted causes 0 pt drift.
    private func rebuildShellInPlace(appearance: NSAppearance?) {
        guard let host = hosting, isPanelVisible else { return }
        let preservedFrame = panel.frame
        host.view.removeFromSuperview()
        let shell = makeShell(content: host.view, appearance: appearance)
        panel.contentView = shell
        if panel.frame != preservedFrame {
            panel.setFrame(preservedFrame, display: false)
        }
        synchronizePanelContent(to: preservedFrame.size)
        panel.displayIfNeeded()
    }

    @objc private func accessibilityDisplayOptionsChanged() {
        guard isPanelVisible else { return }
        rebuildShellInPlace(appearance: GPULanternPresentation.windowAppearance(for: store.settings.appearanceMode))
    }

    private func applyPanelFrame(_ frame: NSRect, display: Bool) {
        panel.setFrame(frame, display: display)
        synchronizePanelContent(to: frame.size)
    }

    private func synchronizePanelContent(to size: NSSize) {
        guard let shell = panel.contentView as? GPULanternPanelShellView else { return }
        shell.syncFrames(to: size)
        guard !isSynchronizingPanelContent else { return }
        isSynchronizingPanelContent = true
        defer { isSynchronizingPanelContent = false }
        shell.layoutSubtreeIfNeeded()
        hosting?.view.layoutSubtreeIfNeeded()
        panel.layoutIfNeeded()
        shell.syncFrames(to: size)
    }

    private func fadeInPanel() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            panel.alphaValue = 1
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            panel.animator().alphaValue = 1
        }
    }

    private func updateDismissalMonitor() {
        guard isPanelVisible else {
            dismissal.stop()
            return
        }
        if store.settings.closesPopoverOnOutsideClick && !store.isOfflineDemo {
            dismissal.start(
                panel: panel,
                anchorFrameProvider: { [weak self] in self?.statusItemScreenFrame },
                onDismiss: { [weak self] in self?.closePanel() }
            )
        } else {
            dismissal.stop()
        }
    }

    private func installEscapeMonitor() {
        removeEscapeMonitor()
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.keyCode == 53, self.isPanelVisible else { return event }
            if self.store.selectedGPUDetail != nil {
                self.store.clearGPUDetail()
            } else {
                self.closePanel()
            }
            return nil
        }
    }

    private func removeEscapeMonitor() {
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        escapeMonitor = nil
    }

    // MARK: - Display & Anchor Resolution

    private func resolveCurrentDisplayGeometry() -> (screenFrame: CGRect, visibleFrame: CGRect, anchorFrame: CGRect?) {
        if let override = anchorOverrideProvider?() {
            return override
        }
        let button = statusItem.button
        let screen = button.flatMap { anchorScreen(button: $0) } ?? NSScreen.main ?? NSScreen.screens.first
        let screenFrame = screen?.frame ?? CGRect(x: 0, y: 0, width: 1_440, height: 900)
        let visibleFrame = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1_440, height: 876)
        let anchorFrame = button.flatMap { presentationAnchorFrame(button: $0, screen: screen) }
        return (screenFrame, visibleFrame, anchorFrame)
    }

    private var statusItemScreenFrame: NSRect? {
        if let override = anchorOverrideProvider?() {
            return override.anchorFrame
        }
        guard let button = statusItem.button else { return nil }
        let screen = anchorScreen(button: button)
        if let valid = presentationAnchorFrame(button: button, screen: screen) {
            return valid
        }
        let fallback = button.accessibilityFrame()
        return fallback.width >= 1 && fallback.height >= 1 ? fallback : nil
    }

    private func anchorScreen(button: NSStatusBarButton) -> NSScreen? {
        if let window = button.window {
            let frame = window.frame
            if frame.width >= 1, frame.height >= 1 {
                let center = CGPoint(x: frame.midX, y: frame.midY)
                if let containing = NSScreen.screens.first(where: { $0.frame.contains(center) }) {
                    return containing
                }
                if let bestOverlap = NSScreen.screens.max(by: { lhs, rhs in
                    let left = lhs.frame.intersection(frame)
                    let right = rhs.frame.intersection(frame)
                    return (left.isNull ? 0 : left.width * left.height) < (right.isNull ? 0 : right.width * right.height)
                }), !bestOverlap.frame.intersection(frame).isNull {
                    return bestOverlap
                }
            }
            if let windowScreen = window.screen { return windowScreen }
        }
        return NSScreen.main ?? NSScreen.screens.first
    }

    private func presentationAnchorFrame(
        button: NSStatusBarButton,
        screen: NSScreen?
    ) -> CGRect? {
        guard let window = button.window, let screen else { return nil }
        let buttonRect = window.convertToScreen(button.convert(button.bounds, to: nil))
        let candidates = [buttonRect, window.frame, button.accessibilityFrame()]
        return candidates.first {
            GPULanternFloatingPanelLayout.isValidMenuBarAnchor(
                $0, screenFrame: screen.frame, visibleFrame: screen.visibleFrame
            )
        }
    }
}
