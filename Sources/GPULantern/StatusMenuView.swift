import AppKit
import SwiftUI

/// Reference-type height reporter living outside SwiftUI `@State` so geometry
/// measurement never invalidates the panel tree during scrolling or resizing.
@MainActor
final class GPULanternHeightReportCoordinator {
    private let maximumTrackedHeight: CGFloat
    private let onContentHeightChange: (@MainActor (CGFloat) -> Void)?
    private var headerHeight: CGFloat = 0
    private var scrollContentHeight: CGFloat = 0
    private var lastReportedHeight: CGFloat?

    init(
        maximumTrackedHeight: CGFloat = GPULanternPresentation.defaultMaximumHeight + 32,
        onContentHeightChange: (@MainActor (CGFloat) -> Void)? = nil
    ) {
        self.maximumTrackedHeight = maximumTrackedHeight
        self.onContentHeightChange = onContentHeightChange
    }

    func updateHeaderHeight(_ height: CGFloat) {
        guard height.isFinite, height >= 0 else { return }
        headerHeight = height
        reportIfNeeded()
    }

    func updateScrollContentHeight(_ height: CGFloat) {
        guard height.isFinite, height >= 0 else { return }
        scrollContentHeight = height
        reportIfNeeded()
    }

    private func reportIfNeeded() {
        guard headerHeight > 0, scrollContentHeight > 0 else { return }
        let clamped = min(headerHeight + scrollContentHeight, maximumTrackedHeight)
        if let lastReportedHeight, abs(clamped - lastReportedHeight) <= 0.5 { return }
        lastReportedHeight = clamped
        onContentHeightChange?(clamped)
    }
}

struct StatusMenuView: View {
    @ObservedObject var store: NVBeaconStore
    let onContentHeightChange: @MainActor (CGFloat) -> Void
    var onOpenHistory: () -> Void = {}
    var onOpenSettings: () -> Void = {}
    /// The same view fills the arrow-less floating panel and the monitor window.
    var presentation: MonitorDisplayMode = .popover

    private let heightReporter: GPULanternHeightReportCoordinator
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        store: NVBeaconStore,
        onContentHeightChange: @escaping @MainActor (CGFloat) -> Void,
        onOpenHistory: @escaping () -> Void = {},
        onOpenSettings: @escaping () -> Void = {},
        presentation: MonitorDisplayMode = .popover
    ) {
        self.store = store
        self.onContentHeightChange = onContentHeightChange
        self.onOpenHistory = onOpenHistory
        self.onOpenSettings = onOpenSettings
        self.presentation = presentation
        self.heightReporter = GPULanternHeightReportCoordinator(onContentHeightChange: onContentHeightChange)
    }

    private var language: AppInterfaceLanguage {
        store.settings.resolvedLanguage
    }

    private var panelWidth: CGFloat {
        CGFloat(store.settings.resolvedPopoverWidth)
    }

    private func t(_ english: String, _ korean: String, _ simplifiedChinese: String) -> String {
        language.text(english, korean, simplifiedChinese)
    }

    private var activeDetailTarget: (state: ServerRuntimeState, gpu: GPUReading)? {
        guard let selected = store.selectedGPUDetail,
              let state = store.serverStates.first(where: { $0.id == selected.serverID }),
              let gpu = state.snapshot?.gpus.first(where: { $0.id == selected.gpuID })
        else { return nil }
        return (state, gpu)
    }

    var body: some View {
        VStack(spacing: 0) {
            pinnedHeader
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height in
                    MainActor.assumeIsolated { heightReporter.updateHeaderHeight(height) }
                }

            hairline

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let target = activeDetailTarget {
                        GPUDetailPageView(
                            store: store,
                            state: target.state,
                            gpu: target.gpu,
                            language: language
                        )
                    } else {
                        overviewContent
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 10)
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height in
                    MainActor.assumeIsolated { heightReporter.updateScrollContentHeight(height) }
                }
            }
            .scrollIndicators(.automatic)
        }
        .frame(
            minWidth: presentation == .window ? GPULanternPresentation.minimumPanelWidth : panelWidth,
            idealWidth: panelWidth,
            maxWidth: presentation == .window ? .infinity : panelWidth,
            maxHeight: .infinity,
            alignment: .top
        )
        .background {
            if presentation == .window || reduceTransparency {
                Color(nsColor: .windowBackgroundColor)
            }
        }
        .preferredColorScheme(GPULanternPresentation.colorScheme(for: store.settings.appearanceMode))
        .onChange(of: store.serverStates) { _, _ in
            if store.selectedGPUDetail != nil && activeDetailTarget == nil {
                store.clearGPUDetail()
            }
        }
        .transaction {
            if reduceMotion {
                $0.animation = nil
                $0.disablesAnimations = true
            }
        }
    }

    // MARK: - Pinned Header

    @ViewBuilder
    private var pinnedHeader: some View {
        if let target = activeDetailTarget {
            detailHeader(state: target.state, gpu: target.gpu)
        } else {
            overviewHeader
        }
    }

    private var overviewHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            if store.isOfflineDemo {
                HStack(spacing: 5) {
                    Image(systemName: "eye")
                        .font(.system(size: 11, weight: .medium))
                    Text(t("Synthetic Offline Demo", "오프라인 가상 데모", "离线合成演示"))
                        .font(.system(size: 11.5, weight: .medium))
                }
                .foregroundStyle(.secondary)
            }

            HStack(alignment: .center, spacing: 8) {
                GPULanternBrandGlyph(size: 18)
                    .foregroundStyle(.primary)

                Text(headerTitle)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .accessibilityAddTraits(.isHeader)

                Spacer(minLength: 4)

                if store.isRefreshing {
                    ProgressView()
                        .controlSize(.small)
                }

                HStack(spacing: 4) {
                    headerIconButton(
                        store.settings.compactMetricsMode ? "rectangle.compress.vertical" : "rectangle.expand.vertical",
                        help: store.settings.compactMetricsMode
                            ? t("Compact key metrics (click for detailed rows)", "컴팩트 지표 모드(클릭하여 확장)", "紧凑关键指标（点击切换标准行）")
                            : t("Standard rows (click for compact key metrics)", "표준 행(클릭하여 컴팩트 지표)", "标准行（点击切换紧凑关键指标）"),
                        tint: store.settings.compactMetricsMode ? .accentColor : .primary
                    ) {
                        store.setCompactMetricsMode(!store.settings.compactMetricsMode)
                    }

                    headerIconButton(
                        store.settings.panelMaterialStyle == .liquidGlass ? "drop.halffull" : "square.on.square.dashed",
                        help: store.settings.panelMaterialStyle == .liquidGlass
                            ? t("Surface: Liquid Glass (click for Frosted)", "재질: 리퀴드 글래스(반투명 유리로 전환)", "材质：液态玻璃（点击切换毛玻璃）")
                            : t("Surface: Frosted Glass (click for Liquid Glass)", "재질: 반투명 유리(리퀴드 글래스로 전환)", "材质：毛玻璃（点击切换液态玻璃）")
                    ) {
                        store.setPanelMaterialStyle(store.settings.panelMaterialStyle.toggled)
                    }

                    if store.settings.recordsGPUHistory {
                        headerIconButton("chart.xyaxis.line", help: t("Open GPU history", "GPU 기록 열기", "打开 GPU 使用记录"), action: onOpenHistory)
                    }

                    if store.settings.isConfigured {
                        headerIconButton(
                            "arrow.clockwise",
                            help: t("Refresh now", "지금 새로고침", "立即刷新")
                        ) {
                            store.refreshNow()
                        }
                        .keyboardShortcut("r", modifiers: .command)
                    }

                    displayModeButtons

                    headerIconButton("gearshape", help: t("Settings", "설정", "设置"), action: onOpenSettings)
                        .keyboardShortcut(",", modifiers: .command)
                }
            }

            singleLineSummaryStrip
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 9)
    }

    private func detailHeader(state: ServerRuntimeState, gpu: GPUReading) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Button {
                store.clearGPUDetail()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .semibold))
                    Text(t("Back", "뒤로", "返回"))
                        .font(.system(size: 13.5, weight: .medium))
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(Color.primary.opacity(0.07), in: Capsule())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel(t("Back to overview", "개요로 돌아가기", "返回概览"))

            VStack(alignment: .leading, spacing: 1) {
                Text("GPU \(gpu.index)")
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                Text(state.server.displayName)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if state.isRefreshing {
                ProgressView()
                    .controlSize(.small)
            }

            if state.server.isPollable {
                headerIconButton("arrow.clockwise", help: t("Refresh this server", "이 서버 새로고침", "刷新此服务器")) {
                    store.refreshNow(serverID: state.id)
                }
                .keyboardShortcut("r", modifiers: .command)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    /// Replaces the three tall summary cards with one compact, readable single-line summary.
    @ViewBuilder
    private var singleLineSummaryStrip: some View {
        if store.totalGPUCount > 0 {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(t("Avg \(store.fleetAverageUtilization)%", "평균 \(store.fleetAverageUtilization)%", "均值 \(store.fleetAverageUtilization)%"))
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
                summaryDot
                Text(t("Busy \(store.fleetBusyCount)/\(store.totalGPUCount)", "사용 \(store.fleetBusyCount)/\(store.totalGPUCount)", "占用 \(store.fleetBusyCount)/\(store.totalGPUCount)"))
                    .font(.system(size: 13, weight: .medium))
                    .monospacedDigit()
                summaryDot
                Text(t("\(store.totalProcessCount) proc", "\(store.totalProcessCount) 프로세스", "\(store.totalProcessCount) 进程"))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer(minLength: 4)
                if let oldest = store.oldestSnapshotDate {
                    CompactFreshnessText(date: oldest, language: language)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.86)
            .accessibilityElement(children: .combine)
        } else {
            Text(headerEmptyStateText)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }

        if store.watchedNotificationCount > 0 || (store.shouldHighlightMyProcesses && store.configuredServerCount == 1 && store.detectedSSHUsername != nil) {
            HStack(spacing: 8) {
                if store.shouldHighlightMyProcesses, store.configuredServerCount == 1, let user = store.detectedSSHUsername {
                    Label(t("Mine: \(user)", "내 프로세스: \(user)", "我的：\(user)"), systemImage: "person.crop.circle.badge.checkmark")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.green)
                        .lineLimit(1)
                }
                if store.watchedNotificationCount > 0 {
                    Label(watchSummaryText, systemImage: "bell.badge.fill")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private var summaryDot: some View {
        Text("·")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.tertiary)
    }

    // MARK: - Overview Content

    private var overviewContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            if store.serverStates.isEmpty {
                Text(t("No GPU data is available yet.", "표시할 GPU 데이터가 아직 없습니다.", "暂无 GPU 数据。"))
                    .font(.system(size: 13.5))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 14)
            } else {
                ForEach(Array(store.serverStates.enumerated()), id: \.element.id) { index, state in
                    if index > 0 {
                        hairline
                            .padding(.vertical, 4)
                    }
                    serverSection(state)
                }
            }

            if let noticeMessage = store.noticeMessage, store.settings.isConfigured {
                Label(noticeMessage, systemImage: "info.circle")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
            }

            if let lastErrorMessage = store.lastErrorMessage, store.settings.isConfigured {
                Text(lastErrorMessage)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.orange)
                    .padding(.top, 2)
            }
        }
    }

    private func serverSection(_ state: ServerRuntimeState) -> some View {
        let isExpanded = store.isServerExpanded(for: state.id)
        let showHeaderRow = store.configuredServerCount > 1 || !isExpanded || !state.server.isEnabled || state.lastErrorMessage != nil

        return VStack(alignment: .leading, spacing: 4) {
            if showHeaderRow {
                HStack(alignment: .center, spacing: 6) {
                    Button {
                        store.setServerExpanded(!isExpanded, for: state.id)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                            Text(state.server.displayName)
                                .font(.system(size: 13.5, weight: .semibold))
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(serverToggleHelp(state))
                    .accessibilityValue(isExpanded ? t("Expanded", "펼침", "已展开") : t("Collapsed", "접힘", "已收起"))

                    if !state.server.isEnabled {
                        Text(t("Disabled", "비활성", "已停用"))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                    }

                    Spacer(minLength: 4)

                    if state.isRefreshing {
                        ProgressView()
                            .controlSize(.mini)
                    }

                    if let snapshot = state.snapshot {
                        Text("\(snapshot.busyCount(using: store.settings))/\(snapshot.gpus.count) · \(snapshot.averageUtilization)%")
                            .font(.system(size: 12.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    if state.server.isEnabled, let error = state.lastErrorMessage {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.orange)
                            .help(error)
                    }

                    if state.server.isPollable {
                        Button {
                            store.refreshNow(serverID: state.id)
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 20, height: 20)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(t("Refresh this server now", "이 서버를 지금 새로고침", "立即刷新此服务器"))
                        .accessibilityLabel(t("Refresh \(state.server.displayName)", "\(state.server.displayName) 새로고침", "刷新 \(state.server.displayName)"))
                    }
                }
                .padding(.vertical, 2)
            }

            staleDataLabel(state)

            if isExpanded {
                if let snapshot = state.snapshot {
                    if !store.settings.hostMetricsOptions.isEmpty {
                        CompactHostInfoRow(
                            snapshot: snapshot,
                            networkUsage: state.networkUsage,
                            options: store.settings.hostMetricsOptions,
                            isExpanded: Binding(
                                get: { store.isHostInfoExpanded(for: state.id) },
                                set: { store.setHostInfoExpanded($0, for: state.id) }
                            ),
                            language: language
                        )
                    }

                    if store.settings.hostMetricsOptions.disk {
                        CompactDiskSection(
                            disks: snapshot.disks,
                            isCompact: store.settings.compactMetricsMode,
                            isCurrentUserDisk: { disk in
                                store.isCurrentUserDisk(disk, on: state.id)
                            },
                            isOtherExpanded: Binding(
                                get: { store.isOtherDisksExpanded(for: state.id) },
                                set: { store.setOtherDisksExpanded($0, for: state.id) }
                            ),
                            language: language
                        )
                    }

                    VStack(spacing: 0) {
                        ForEach(Array(snapshot.gpus.enumerated()), id: \.element.id) { idx, gpu in
                            if idx > 0 {
                                hairline
                                    .padding(.leading, 26)
                            }
                            CompactGPURow(
                                gpu: gpu,
                                language: language,
                                isCompact: store.settings.compactMetricsMode,
                                hasCurrentUserProcess: store.hasCurrentUserProcess(on: gpu, on: state.id),
                                isWatchingIdle: store.isWatchingIdle(for: gpu, on: state.id),
                                toggleIdleWatch: {
                                    store.toggleIdleWatch(for: gpu, serverID: state.id)
                                },
                                openDetail: {
                                    store.selectGPUDetail(serverID: state.id, gpuID: gpu.id)
                                }
                            )
                        }
                    }
                } else if state.server.isEnabled {
                    Text(state.lastErrorMessage ?? t("Waiting for the first polling result.", "첫 polling 결과를 기다리는 중입니다.", "正在等待首次采集结果。"))
                        .font(.system(size: 13))
                        .foregroundStyle(state.lastErrorMessage == nil ? Color.secondary : Color.orange)
                        .padding(.vertical, 6)
                } else {
                    Text(t("This server is disabled in Settings.", "이 서버는 Settings에서 비활성화되어 있습니다.", "此服务器已在设置中停用。"))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 4)
                }

                if state.snapshot != nil, let lastErrorMessage = state.lastErrorMessage {
                    Text(lastErrorMessage)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.orange)
                        .padding(.top, 4)
                }
            }
        }
    }

    // MARK: - Helpers

    private var hairline: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.09))
            .frame(height: 0.5)
    }

    @ViewBuilder
    private var displayModeButtons: some View {
        switch presentation {
        case .popover:
            headerIconButton("macwindow", help: t("Show as Window", "창으로 보기", "显示为窗口")) {
                store.setDisplayMode(.window)
            }
        case .window:
            let pinned = store.settings.keepsWindowOnTop
            headerIconButton(
                pinned ? "pin.fill" : "pin",
                help: pinned
                    ? t("Stop keeping the window on top", "항상 위에 표시 끄기", "取消窗口置顶")
                    : t("Keep Window on Top", "항상 위에 표시", "窗口置顶"),
                tint: pinned ? .accentColor : .primary
            ) {
                store.setKeepsWindowOnTop(!pinned)
            }
            headerIconButton("menubar.arrow.up.rectangle", help: t("Show as Popover", "팝오버로 보기", "显示为弹出面板")) {
                store.setDisplayMode(.popover)
            }
        }
    }

    private func headerIconButton(
        _ systemImage: String,
        help: String,
        tint: Color = .primary,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12.5, weight: .medium))
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(tint)
        .help(help)
        .accessibilityLabel(help)
    }

    private var headerTitle: String {
        guard store.settings.isConfigured else {
            return "GPU Lantern"
        }
        if store.configuredServerCount == 1, let server = store.serverStates.first?.server {
            return server.displayName
        }
        return "GPU Lantern"
    }

    private var headerEmptyStateText: String {
        if !store.settings.isConfigured {
            return t("Open Settings to add a GPU server.", "설정을 열어 GPU 서버를 추가하세요.", "打开设置以添加 GPU 服务器。")
        }
        if store.pollableServerCount == 0 {
            return t("No enabled server is ready for polling.", "Polling할 활성 서버가 없습니다.", "没有可监控的已启用服务器。")
        }
        return t("Waiting for the first polling result.", "첫 polling 결과를 기다리는 중입니다.", "正在等待首次采集结果。")
    }

    private func serverToggleHelp(_ state: ServerRuntimeState) -> String {
        let action = store.isServerExpanded(for: state.id)
            ? t("Collapse this server", "이 서버 접기", "收起此服务器")
            : t("Expand this server", "이 서버 펼치기", "展开此服务器")
        guard let takenAt = state.snapshot?.takenAt else { return action }
        let time = takenAt.formatted(date: .omitted, time: .standard)
        return action + "\n" + t("Last update: \(time)", "마지막 업데이트: \(time)", "上次更新：\(time)")
    }

    @ViewBuilder
    private func staleDataLabel(_ state: ServerRuntimeState) -> some View {
        if state.server.isEnabled, let takenAt = state.snapshot?.takenAt,
           NVBeaconStore.isSnapshotStale(takenAt: takenAt, pollIntervalSeconds: store.settings.pollIntervalSeconds) {
            TimelineView(.periodic(from: .now, by: 5)) { context in
                let age = Self.ageText(context.date.timeIntervalSince(takenAt), language: language)
                Label(t("Last update \(age) ago", "마지막 업데이트 \(age) 전", "\(age)前更新"), systemImage: "clock.badge.exclamationmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.orange)
                    .help(state.lastErrorMessage ?? "")
            }
        }
    }

    nonisolated static func ageText(_ seconds: TimeInterval, language: AppInterfaceLanguage) -> String {
        let seconds = max(Int(seconds), 0)
        if seconds < 60 { return language.text("\(seconds)s", "\(seconds)초", "\(seconds) 秒") }
        if seconds < 3_600 { return language.text("\(seconds / 60)m", "\(seconds / 60)분", "\(seconds / 60) 分钟") }
        return language.text(
            "\(seconds / 3_600)h \(seconds % 3_600 / 60)m",
            "\(seconds / 3_600)시간 \(seconds % 3_600 / 60)분",
            "\(seconds / 3_600) 小时 \(seconds % 3_600 / 60) 分钟"
        )
    }

    private var watchSummaryText: String {
        let processCount = store.watchedProcessCount
        let idleCount = store.watchedIdleGPUCount
        var parts = [String]()
        if processCount > 0 {
            parts.append(t("\(processCount) exit", "\(processCount) 종료", "\(processCount) 退出"))
        }
        if idleCount > 0 {
            parts.append(t("\(idleCount) idle", "\(idleCount) 유휴", "\(idleCount) 空闲"))
        }
        return t("Alerts: ", "알림: ", "监视：") + parts.joined(separator: " · ")
    }
}

// MARK: - Compact GPU Divider Row (Overview)

private struct CompactGPURow: View {
    let gpu: GPUReading
    let language: AppInterfaceLanguage
    let isCompact: Bool
    let hasCurrentUserProcess: Bool
    let isWatchingIdle: Bool
    let toggleIdleWatch: () -> Void
    let openDetail: () -> Void

    @State private var isHovered = false

    private func t(_ english: String, _ korean: String, _ simplifiedChinese: String) -> String {
        language.text(english, korean, simplifiedChinese)
    }

    private var conciseGPUName: String {
        gpu.name
            .replacingOccurrences(of: "NVIDIA ", with: "")
            .replacingOccurrences(of: "GeForce ", with: "")
            .replacingOccurrences(of: "Tesla ", with: "")
            .trimmingCharacters(in: .whitespaces)
    }

    private var vramShortText: String {
        if gpu.memoryTotalMB >= 1024 {
            let usedG = Double(gpu.memoryUsedMB) / 1024.0
            let totalG = Double(gpu.memoryTotalMB) / 1024.0
            let usedStr = usedG >= 10 ? String(format: "%.0f", usedG) : String(format: "%.1f", usedG)
            let totalStr = totalG >= 10 ? String(format: "%.0f", totalG) : String(format: "%.1f", totalG)
            return "\(usedStr)/\(totalStr)G"
        }
        return "\(gpu.memoryUsedMB)/\(gpu.memoryTotalMB)M"
    }

    var body: some View {
        HStack(alignment: .center, spacing: 6) {
            Button(action: toggleIdleWatch) {
                Image(systemName: isWatchingIdle ? "star.fill" : "star")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isWatchingIdle ? Color.yellow : Color.secondary.opacity(0.7))
                    .frame(width: 22, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isWatchingIdle
                  ? t("Disable GPU idle alert", "GPU idle 알림 해제", "关闭 GPU 空闲通知")
                  : t("Enable GPU idle alert", "GPU idle 알림 받기", "开启 GPU 空闲通知"))
            .accessibilityLabel(isWatchingIdle
                                ? t("Disable idle alert for GPU \(gpu.index)", "GPU \(gpu.index) 유휴 알림 해제", "关闭 GPU \(gpu.index) 空闲通知")
                                : t("Enable idle alert for GPU \(gpu.index)", "GPU \(gpu.index) 유휴 알림 켜기", "开启 GPU \(gpu.index) 空闲通知"))

            Button(action: openDetail) {
                VStack(alignment: .leading, spacing: isCompact ? 4 : 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Text("GPU \(gpu.index)")
                                .font(.system(size: 13.5, weight: .semibold))
                                .monospacedDigit()
                                .fixedSize()

                            Text(conciseGPUName)
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)

                            if hasCurrentUserProcess {
                                Circle()
                                    .fill(Color.green)
                                    .frame(width: 6, height: 6)
                                    .help(t("Contains your process", "내 프로세스 실행 중", "包含我的进程"))
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        // Right-aligned tabular readings: Util% and VRAM%
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("\(gpu.utilization)%")
                                .font(.system(size: 13.5, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(utilizationTint(gpu.utilization))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                                .frame(width: 44, alignment: .trailing)

                            Text("\(gpu.memoryUsagePercent)%")
                                .font(.system(size: 13, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(memoryTint(ratio: gpu.memoryUsageRatio))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                                .frame(width: 40, alignment: .trailing)

                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.tertiary)
                                .frame(width: 10)
                        }
                        .fixedSize()
                    }

                    // Quick visual meter + concise status line
                    HStack(alignment: .center, spacing: 8) {
                        QuickMeterBar(
                            ratio: gpu.utilizationRatio,
                            tint: utilizationTint(gpu.utilization)
                        )

                        Text("\(vramShortText) · \(gpu.temperatureSummary) · \(gpu.processes.count)p")
                            .font(.system(size: 12))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .fixedSize()
                    }

                    if !isCompact {
                        // Standard expanded row also shows the quick VRAM bar inline
                        QuickMeterBar(
                            ratio: gpu.memoryUsageRatio,
                            tint: memoryTint(ratio: gpu.memoryUsageRatio)
                        )
                    }
                }
                .padding(.vertical, isCompact ? 6 : 7)
                .padding(.horizontal, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("GPU \(gpu.index), \(gpu.name)")
            .accessibilityValue(
                t(
                    "Utilization \(gpu.utilization) percent, VRAM \(gpu.memoryUsagePercent) percent, \(gpu.temperatureSummary), \(gpu.processes.count) processes",
                    "사용률 \(gpu.utilization)퍼센트, 메모리 \(gpu.memoryUsagePercent)퍼센트, \(gpu.temperatureSummary), 프로세스 \(gpu.processes.count)개",
                    "使用率 \(gpu.utilization)%，显存 \(gpu.memoryUsagePercent)%，\(gpu.temperatureSummary)，\(gpu.processes.count) 个进程"
                )
            )
            .accessibilityHint(t("Open GPU details and process list", "GPU 상세 정보와 프로세스 목록 열기", "打开 GPU 详情与进程列表"))
        }
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isHovered ? Color.primary.opacity(0.06) : Color.clear)
                .padding(.horizontal, -4)
        )
        .onHover { isHovered = $0 }
    }
}

private struct QuickMeterBar: View {
    let ratio: Double
    let tint: Color

    private var clamped: Double {
        min(max(ratio, 0), 1)
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(Color.primary.opacity(0.10))
                if clamped > 0 {
                    Capsule(style: .continuous)
                        .fill(tint)
                        .frame(width: max(4, proxy.size.width * clamped))
                }
            }
        }
        .frame(height: 4.5)
    }
}

// MARK: - Same-Panel GPU Detail View (Unified 372pt Width)

private struct GPUDetailPageView: View {
    @ObservedObject var store: NVBeaconStore
    let state: ServerRuntimeState
    let gpu: GPUReading
    let language: AppInterfaceLanguage

    private func t(_ english: String, _ korean: String, _ simplifiedChinese: String) -> String {
        language.text(english, korean, simplifiedChinese)
    }

    private var isWatchingIdle: Bool {
        store.isWatchingIdle(for: gpu, on: state.id)
    }

    private var hasMine: Bool {
        store.hasCurrentUserProcess(on: gpu, on: state.id)
    }

    private var isLoadingDetails: Bool {
        store.isLoadingProcessDetails(for: gpu.id, on: state.id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Full GPU identity (no truncation of long GPU names in detail)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .top, spacing: 6) {
                    Text(gpu.name)
                        .font(.system(size: 14, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    if hasMine {
                        Text(t("Mine", "내 프로세스", "我的进程"))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.green)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.green.opacity(0.14), in: Capsule())
                    }
                }

                HStack(spacing: 8) {
                    Text(gpu.temperatureSummary)
                    Text("·").foregroundStyle(.tertiary)
                    Text(t("\(gpu.processes.count) processes", "프로세스 \(gpu.processes.count)개", "\(gpu.processes.count) 个进程"))
                    if let uuid = gpu.uuid, !uuid.isEmpty {
                        Text("·").foregroundStyle(.tertiary)
                        Text(String(uuid.prefix(16)))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .font(.system(size: 12.5))
                .monospacedDigit()
                .foregroundStyle(.secondary)
            }

            // Full dual progress bars with exact values
            VStack(alignment: .leading, spacing: 10) {
                DetailProgressBar(
                    title: t("Utilization", "사용률", "GPU 使用率"),
                    valueText: "\(gpu.utilization)%",
                    ratio: gpu.utilizationRatio,
                    tint: utilizationTint(gpu.utilization)
                )

                DetailProgressBar(
                    title: t("VRAM", "VRAM", "显存"),
                    valueText: "\(gpu.memoryUsagePercent)% · \(gpu.memoryUsedMB) / \(gpu.memoryTotalMB) MB",
                    ratio: gpu.memoryUsageRatio,
                    tint: memoryTint(ratio: gpu.memoryUsageRatio)
                )
            }

            Rectangle()
                .fill(Color.primary.opacity(0.09))
                .frame(height: 0.5)

            // Idle Alert control row
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(t("GPU Idle Alert", "GPU 유휴 알림", "GPU 空闲提醒"))
                        .font(.system(size: 13.5, weight: .medium))
                    Text(
                        t(
                            "Notify after \(store.settings.idleNotificationSeconds)s at ≤ \(store.settings.idleMemoryThresholdMB) MB",
                            "\(store.settings.idleNotificationSeconds)초 동안 \(store.settings.idleMemoryThresholdMB) MB 이하일 때 알림",
                            "空闲满 \(store.settings.idleNotificationSeconds) 秒且显存 ≤ \(store.settings.idleMemoryThresholdMB) MB 时通知"
                        )
                    )
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                }

                Spacer(minLength: 4)

                Button {
                    store.toggleIdleWatch(for: gpu, serverID: state.id)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isWatchingIdle ? "star.fill" : "star")
                            .font(.system(size: 12, weight: .semibold))
                        Text(isWatchingIdle ? t("Armed", "감시 중", "已开启") : t("Arm", "켜기", "开启"))
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .foregroundStyle(isWatchingIdle ? Color.yellow : Color.primary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(
                        Capsule(style: .continuous)
                            .fill((isWatchingIdle ? Color.yellow : Color.primary).opacity(isWatchingIdle ? 0.16 : 0.08))
                    )
                }
                .buttonStyle(.plain)
            }

            Rectangle()
                .fill(Color.primary.opacity(0.09))
                .frame(height: 0.5)

            // Full Process List
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(t("Compute Processes", "연산 프로세스", "计算进程"))
                        .font(.system(size: 13.5, weight: .semibold))
                    Spacer()
                    if isLoadingDetails {
                        ProgressView()
                            .controlSize(.small)
                    }
                }

                if gpu.processes.isEmpty {
                    Text(t("No active compute processes on this GPU.", "이 GPU에서 실행 중인 프로세스가 없습니다.", "此 GPU 暂无运行中的计算进程。"))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(gpu.processes.enumerated()), id: \.element.id) { idx, process in
                            if idx > 0 {
                                Rectangle()
                                    .fill(Color.primary.opacity(0.08))
                                    .frame(height: 0.5)
                                    .padding(.vertical, 6)
                            }
                            DetailProcessRow(
                                process: process,
                                language: language,
                                isCurrentUserProcess: store.isCurrentUserProcess(process, on: state.id),
                                isWatched: store.isWatchingExit(for: process, on: state.id),
                                toggleWatch: {
                                    store.toggleExitWatch(for: process, on: gpu, serverID: state.id)
                                }
                            )
                        }
                    }
                }
            }
        }
    }
}

private struct DetailProgressBar: View {
    let title: String
    let valueText: String
    let ratio: Double
    let tint: Color

    private var clamped: Double {
        min(max(ratio, 0), 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 6)
                Text(valueText)
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.88)
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule(style: .continuous)
                        .fill(Color.primary.opacity(0.10))
                    if clamped > 0 {
                        Capsule(style: .continuous)
                            .fill(tint)
                            .frame(width: max(6, proxy.size.width * clamped))
                    }
                }
            }
            .frame(height: 6.5)
        }
    }
}

private struct DetailProcessRow: View {
    let process: GPUProcessReading
    let language: AppInterfaceLanguage
    let isCurrentUserProcess: Bool
    let isWatched: Bool
    let toggleWatch: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(process.displayProcessName)
                            .font(.system(size: 13.5, weight: .semibold))
                            .lineLimit(1)
                            .truncationMode(.tail)

                        if isCurrentUserProcess {
                            Text(language.text("Mine", "내 프로세스", "我的"))
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.green)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.green.opacity(0.14), in: Capsule())
                        }
                    }

                    Text("\(process.userSummary) · PID \(process.pid) · \(process.memorySummary)")
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                Button(action: toggleWatch) {
                    HStack(spacing: 4) {
                        Image(systemName: isWatched ? "bell.fill" : "bell")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(isWatched
                             ? language.text("Watching", "감시 중", "监视中")
                             : language.text("Notify", "알림", "通知"))
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(isWatched ? Color.orange : Color.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        Capsule(style: .continuous)
                            .fill((isWatched ? Color.orange : Color.primary).opacity(isWatched ? 0.16 : 0.08))
                    )
                }
                .buttonStyle(.plain)
                .help(isWatched
                      ? language.text("Disable process exit alert", "프로세스 종료 알림 해제", "关闭进程退出通知")
                      : language.text("Enable process exit alert", "프로세스 종료 알림 받기", "开启进程退出通知"))
            }

            if process.showsSeparateCommandSummary {
                Text(process.commandSummary)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .help(process.commandSummary)
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Always-Visible Disk Space Rows

private struct CompactDiskSection: View {
    let disks: [DiskReading]
    let isCompact: Bool
    let isCurrentUserDisk: (DiskReading) -> Bool
    @Binding var isOtherExpanded: Bool
    let language: AppInterfaceLanguage

    private func t(_ english: String, _ korean: String, _ simplifiedChinese: String) -> String {
        language.text(english, korean, simplifiedChinese)
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.09))
            .frame(height: 0.5)
            .padding(.leading, 26)
    }

    var body: some View {
        let mineDisks = disks.filter { isCurrentUserDisk($0) }
        let otherDisks = disks.filter { !isCurrentUserDisk($0) }
        if disks.isEmpty {
            Text(t("Disk: Unavailable", "디스크: 확인 불가", "磁盘数据不可用"))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .padding(.vertical, 3)
        } else {
            VStack(spacing: 0) {
                ForEach(Array(mineDisks.enumerated()), id: \.element.id) { idx, disk in
                    if idx > 0 { divider }
                    CompactDiskRow(
                        disk: disk,
                        isCompact: isCompact,
                        isMine: true,
                        language: language
                    )
                }

                if !otherDisks.isEmpty {
                    if !mineDisks.isEmpty { divider }
                    Button {
                        isOtherExpanded.toggle()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .rotationEffect(.degrees(isOtherExpanded ? 90 : 0))
                                .frame(width: 22, height: 26)
                            Text(t("Other disks", "기타 디스크", "其他磁盘"))
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(.secondary)
                            Text("\(otherDisks.count)")
                                .font(.system(size: 11.5, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Color.primary.opacity(0.08), in: Capsule())
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 4)
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(isOtherExpanded
                          ? t("Collapse other disks", "기타 디스크 접기", "折叠其他磁盘")
                          : t("Expand other disks", "기타 디스크 펼치기", "展开其他磁盘"))
                    .accessibilityLabel(t("Other disks", "기타 디스크", "其他磁盘"))
                    .accessibilityValue(isOtherExpanded
                                        ? t("Expanded", "펼침", "已展开")
                                        : t("Collapsed", "접힘", "已收起"))

                    if isOtherExpanded {
                        ForEach(Array(otherDisks.enumerated()), id: \.element.id) { _, disk in
                            divider
                            CompactDiskRow(
                                disk: disk,
                                isCompact: isCompact,
                                isMine: false,
                                language: language
                            )
                        }
                    }
                }
            }
        }
    }
}

private struct CompactDiskRow: View {
    let disk: DiskReading
    let isCompact: Bool
    let isMine: Bool
    let language: AppInterfaceLanguage

    private func t(_ english: String, _ korean: String, _ simplifiedChinese: String) -> String {
        language.text(english, korean, simplifiedChinese)
    }

    private var availableText: String {
        t(
            "\(disk.availableSummary) free",
            "\(disk.availableSummary) 사용 가능",
            "可用 \(disk.availableSummary)"
        )
    }

    private var availableTint: Color {
        let availableRatio = disk.totalKiB > 0 ? Double(disk.availableKiB) / Double(disk.totalKiB) : 0
        if availableRatio <= 0.05 { return .red }
        if availableRatio <= 0.15 { return .orange }
        return .primary
    }

    var body: some View {
        HStack(alignment: .center, spacing: 6) {
            Image(systemName: "internaldrive")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(isMine ? Color.green : Color.secondary)
                .frame(width: 22, height: 26)

            VStack(alignment: .leading, spacing: isCompact ? 4 : 6) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    if isMine {
                        Text(t("Mine", "내 디스크", "我的"))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.green)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.green.opacity(0.14), in: Capsule())
                    }

                    Text(disk.mountPoint)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(isMine ? Color.green : Color.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .layoutPriority(1)

                    Spacer(minLength: 4)

                    Text(availableText)
                        .font(.system(size: 13, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(availableTint)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)

                    Text("\(disk.usagePercent)%")
                        .font(.system(size: 12.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(memoryTint(ratio: disk.usageRatio))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }

                QuickMeterBar(ratio: disk.usageRatio, tint: memoryTint(ratio: disk.usageRatio))

                HStack(spacing: 4) {
                    Text(t(
                        "Used \(disk.usedSummary) / \(disk.totalSummary)",
                        "사용 \(disk.usedSummary) / \(disk.totalSummary)",
                        "已用 \(disk.usedSummary) / \(disk.totalSummary)"
                    ))
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                    Text("·")
                        .foregroundStyle(.tertiary)

                    Text("\(disk.device) · \(disk.fileSystemType)")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Spacer(minLength: 0)
                }
            }
            .padding(.vertical, isCompact ? 6 : 7)
            .padding(.horizontal, 4)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(disk.mountPoint), \(disk.usagePercent)% used, \(availableText)")
    }
}

// MARK: - Compact Host Information Row (No Thick Card)

private struct CompactHostInfoRow: View {
    let snapshot: GPUSnapshot
    let networkUsage: NetworkUsage?
    let options: HostMetricsOptions
    @Binding var isExpanded: Bool
    let language: AppInterfaceLanguage

    private func t(_ english: String, _ korean: String, _ simplifiedChinese: String) -> String {
        language.text(english, korean, simplifiedChinese)
    }

    private var summaryLine: String {
        var parts = [String]()
        if options.cpu, let cpu = snapshot.hostCPU {
            parts.append("CPU \(cpu)%")
        }
        if options.memory, let memory = snapshot.hostMemory {
            parts.append("\(t("RAM", "RAM", "内存")) \(memory.usagePercent)%")
        }
        if options.network, let networkUsage {
            parts.append("↓\(NetworkUsageFormatter.rateText(networkUsage.receivedBytesPerSecond))")
        }
        return parts.isEmpty ? t("Host metrics", "호스트 정보", "主机指标") : parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                isExpanded.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    Text(summaryLine)
                        .font(.system(size: 12.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(t("Host Information", "호스트 정보", "主机信息"))
            .accessibilityValue(isExpanded ? t("Expanded", "펼침", "已展开") : t("Collapsed", "접힘", "已收起"))

            if isExpanded {
                VStack(alignment: .leading, spacing: 7) {
                    if options.cpu {
                        if let cpu = snapshot.hostCPU {
                            DetailProgressBar(title: "CPU", valueText: "\(cpu)%", ratio: Double(cpu) / 100.0, tint: .orange)
                        } else {
                            Text(snapshot.hostCPUSample != nil
                                 ? t("CPU: Measuring…", "CPU: 측정 중…", "CPU 正在测量…")
                                 : t("CPU: Unavailable", "CPU: 확인 불가", "CPU 数据不可用"))
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                    }

                    if options.memory {
                        if let memory = snapshot.hostMemory {
                            DetailProgressBar(
                                title: t("RAM", "RAM", "内存"),
                                valueText: "\(memory.usagePercent)% · \(HostMemoryReading.capacityText(kibibytes: memory.usedKiB)) / \(HostMemoryReading.capacityText(kibibytes: memory.totalKiB))",
                                ratio: memory.usageRatio,
                                tint: memoryTint(ratio: memory.usageRatio)
                            )
                            if let swapTotal = memory.swapTotalKiB, let swapUsed = memory.swapUsedKiB,
                               let swapRatio = memory.swapUsageRatio, swapTotal > 0 {
                                DetailProgressBar(
                                    title: t("Swap", "Swap", "交换空间"),
                                    valueText: "\(HostMemoryReading.capacityText(kibibytes: swapUsed)) / \(HostMemoryReading.capacityText(kibibytes: swapTotal))",
                                    ratio: swapRatio,
                                    tint: memoryTint(ratio: swapRatio)
                                )
                            }
                        } else {
                            Text(t("RAM: Unavailable", "RAM: 확인 불가", "内存数据不可用"))
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                    }

                    if options.network {
                        if let networkUsage {
                            HStack(spacing: 8) {
                                Text(t("Network", "네트워크", "网络"))
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text("↓ \(NetworkUsageFormatter.rateText(networkUsage.receivedBytesPerSecond))")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .monospacedDigit()
                                Text("↑ \(NetworkUsageFormatter.rateText(networkUsage.transmittedBytesPerSecond))")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .monospacedDigit()
                            }
                        } else {
                            Text(t("Network: Unavailable", "네트워크: 확인 불가", "网络不可用"))
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.leading, 14)
                .padding(.bottom, 4)
            }
        }
    }
}

private struct CompactFreshnessText: View {
    let date: Date
    let language: AppInterfaceLanguage

    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { context in
            let seconds = max(Int(context.date.timeIntervalSince(date)), 0)
            let text: String = if seconds < 60 {
                language.text("\(seconds)s", "\(seconds)초", "\(seconds)s")
            } else {
                language.text("\(seconds / 60)m", "\(seconds / 60)분", "\(seconds / 60)m")
            }
            Text(text)
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .help(date.formatted(date: .omitted, time: .standard))
        }
    }
}

private func utilizationTint(_ util: Int) -> Color {
    if util >= 85 { return Color(red: 0.94, green: 0.42, blue: 0.14) }
    if util >= 1 { return Color(red: 0.90, green: 0.56, blue: 0.18) }
    return Color.secondary
}

private func memoryTint(ratio: Double) -> Color {
    if ratio >= 0.95 { return .red }
    if ratio >= 0.85 { return .orange }
    return Color(red: 0.12, green: 0.54, blue: 0.94)
}
