import AppKit
import Combine
import SwiftUI
import UserNotifications

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store: NVBeaconStore
    let appUpdater = AppUpdater()
    let launchAtLoginManager = LaunchAtLoginManager()
    private let demoOptions = PanelDemoLaunchOptions()
    private let settingsOpenBridge = SettingsOpenBridge()
    private var statusItemController: StatusItemController?
    private var panelDemoRunner: PanelDemoRunner?
    private var historyWindow: NSWindow?
    private var cancellables = Set<AnyCancellable>()
    private var lastPresentedUpdateFailureID: UUID?
    private var didFlushBeforeUpdateTermination = false

    override init() {
        let isDemo = PanelDemoLaunchOptions().isPanelDemo
        self.store = NVBeaconStore(isOfflineDemo: isDemo)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if demoOptions.isPanelDemo {
            NSApp.setActivationPolicy(.accessory)
            applyAppearance(for: demoOptions.appearance)
            let runner = PanelDemoRunner(options: demoOptions)
            self.panelDemoRunner = runner
            runner.start()
            return
        }

        applyActivationPolicy(showsDockIcon: store.settings.showsDockIcon)
        bindAppearance()
        bindActivationPolicy()
        bindSystemWakeNotifications()
        applyAppearance(for: store.settings.appearanceMode)
        configureNotificationPresentation()
        bindUpdater()
        appUpdater.setTerminator { [weak self] in
            guard let self else {
                NSApp.terminate(nil)
                return
            }
            // Flush history before asking AppKit to quit so the termination
            // delegate can answer .terminateNow instead of blocking the main
            // actor in a .terminateLater reply deadlock.
            await self.store.flushGPUHistory()
            self.didFlushBeforeUpdateTermination = true
            NSApp.terminate(nil)
        }
        appUpdater.startIfPossible()

        let statusItemController = StatusItemController(
            store: store,
            settingsOpenBridge: settingsOpenBridge
        )
        statusItemController.showSettingsAction = { [weak self] in
            self?.showSettingsWindow()
        }
        statusItemController.showHistoryAction = { [weak self] in
            self?.showHistoryWindow()
        }
        statusItemController.checkForUpdatesAction = { [weak self] in
            NSApplication.shared.activate(ignoringOtherApps: true)
            self?.appUpdater.checkForUpdates()
            self?.showSettingsWindow()
        }
        statusItemController.canCheckForUpdates = { [weak self] in
            self?.appUpdater.canCheckForUpdates ?? false
        }
        self.statusItemController = statusItemController

        if !store.settings.isConfigured {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                self?.showSettingsWindow()
            }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if demoOptions.isPanelDemo || didFlushBeforeUpdateTermination {
            return .terminateNow
        }
        Task {
            await store.flushGPUHistory()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    private func showHistoryWindow() {
        NSApplication.shared.activate(ignoringOtherApps: true)
        if historyWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: GPUHistoryWindowView(store: store)))
            window.title = store.settings.resolvedLanguage.text("GPU History", "GPU 기록", "GPU 使用记录")
            window.setContentSize(NSSize(width: 640, height: 520))
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.setFrameAutosaveName("GPULanternGPUHistory")
            historyWindow = window
        }
        historyWindow?.makeKeyAndOrderFront(nil)
    }

    private func bindAppearance() {
        store.$settings
            .map(\.appearanceMode)
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] mode in
                self?.applyAppearance(for: mode)
            }
            .store(in: &cancellables)
    }

    private func bindActivationPolicy() {
        store.$settings
            .map(\.showsDockIcon)
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] showsDockIcon in
                self?.applyActivationPolicy(showsDockIcon: showsDockIcon)
            }
            .store(in: &cancellables)
    }

    private func bindSystemWakeNotifications() {
        let notificationCenter = NSWorkspace.shared.notificationCenter

        notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
            .merge(with: notificationCenter.publisher(for: NSWorkspace.screensDidWakeNotification))
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.store.handleSystemWake()
            }
            .store(in: &cancellables)
    }

    private func bindUpdater() {
        appUpdater.$state
            .receive(on: RunLoop.main)
            .sink { [weak self] state in
                self?.handleUpdaterState(state)
            }
            .store(in: &cancellables)
    }

    private func handleUpdaterState(_ state: AppUpdaterState) {
        switch state {
        case .updateAvailable(let release):
            guard appUpdater.shouldPromptForUpdate(release) else { return }
            appUpdater.markUpdatePromptPresented(for: release)
            presentUpdatePrompt(for: release)
        case .updateFailed(let failure):
            guard lastPresentedUpdateFailureID != failure.id else { return }
            lastPresentedUpdateFailureID = failure.id
            presentUpdateFailure(failure)
        default:
            break
        }
    }

    private func presentUpdatePrompt(for release: GPULanternReleaseInfo) {
        let language = store.settings.resolvedLanguage
        let currentVersion = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0.0"
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = language.text(
            "GPU Lantern \(release.version.description) is available",
            "GPU Lantern \(release.version.description) 사용 가능",
            "GPU Lantern \(release.version.description) 可用"
        )
        alert.informativeText = language.text(
            "You're running \(currentVersion). Download and install the update now? GPU Lantern will quit and reopen after installation.",
            "현재 \(currentVersion)을(를) 사용 중입니다. 지금 업데이트를 다운로드하고 설치할까요? 설치 후 GPU Lantern이 종료되고 다시 열립니다.",
            "当前版本为 \(currentVersion)。要现在下载并安装更新吗？安装完成后 GPU Lantern 会退出并重新打开。"
        )
        alert.addButton(withTitle: language.text("Download & Install", "다운로드 및 설치", "下载并安装"))
        alert.addButton(withTitle: language.text("Later", "나중에", "稍后"))
        alert.addButton(withTitle: language.text("Open Releases", "릴리스 열기", "打开发布页"))
        NSApplication.shared.activate(ignoringOtherApps: true)
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            showSettingsWindow()
            appUpdater.downloadAndInstallAvailableUpdate()
        case .alertThirdButtonReturn:
            appUpdater.openReleasePage(for: release)
        default:
            break
        }
    }

    private func presentUpdateFailure(_ failure: GPULanternUpdateFailure) {
        let language = store.settings.resolvedLanguage
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = failure.title(in: language)
        alert.informativeText = failure.message(in: language)
        alert.addButton(withTitle: language.text("OK", "확인", "好"))
        if appUpdater.availableUpdate != nil {
            alert.addButton(withTitle: language.text("Retry", "다시 시도", "重试"))
            alert.addButton(withTitle: language.text("Open Releases", "릴리스 열기", "打开发布页"))
        } else {
            alert.addButton(withTitle: language.text("Open Releases", "릴리스 열기", "打开发布页"))
        }
        NSApplication.shared.activate(ignoringOtherApps: true)
        switch alert.runModal() {
        case .alertSecondButtonReturn:
            if appUpdater.availableUpdate != nil {
                appUpdater.retryAvailableUpdate()
            } else {
                appUpdater.openReleasesPage()
            }
        case .alertThirdButtonReturn:
            appUpdater.openReleasesPage()
        default:
            break
        }
    }

    private func applyAppearance(for mode: AppAppearanceMode) {
        switch mode {
        case .system:
            NSApp.appearance = nil
        case .light:
            NSApp.appearance = NSAppearance(named: .aqua)
        case .dark:
            NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    private func applyActivationPolicy(showsDockIcon: Bool) {
        let policy: NSApplication.ActivationPolicy = showsDockIcon ? .regular : .accessory
        NSApp.setActivationPolicy(policy)

        if showsDockIcon {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func configureNotificationPresentation() {
        guard Bundle.main.bundleURL.pathExtension == "app", Bundle.main.bundleIdentifier != nil else {
            return
        }

        UNUserNotificationCenter.current().delegate = self
    }

    private func showSettingsWindow() {
        NSApplication.shared.activate(ignoringOtherApps: true)

        if let openSettings = settingsOpenBridge.open {
            openSettings()
            return
        }

        if !NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil) {
            _ = NSApp.sendAction(Selector(("showPreferencesWindow:")), to: nil, from: nil)
        }
    }
}

extension AppDelegate: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        if (notification.object as? NSWindow) === historyWindow {
            historyWindow = nil
        }
    }
}

extension AppDelegate: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}
