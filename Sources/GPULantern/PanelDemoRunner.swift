import AppKit
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

struct PanelDemoLaunchOptions {
    let isPanelDemo: Bool
    let isScriptedAudit: Bool
    let metricsJSONPath: String?
    let captureDirectory: String?
    let width: Int
    let gpuCount: Int
    let language: AppLanguagePreference
    let appearance: AppAppearanceMode
    let material: PanelMaterialStyle

    init(arguments: [String] = ProcessInfo.processInfo.arguments) {
        self.isPanelDemo = arguments.contains("--panel-demo")
        self.isScriptedAudit = arguments.contains("--scripted-audit")
        self.metricsJSONPath = Self.value(after: "--metrics-json", in: arguments)
        self.captureDirectory = Self.value(after: "--capture-dir", in: arguments)
        self.width = Self.value(after: "--width", in: arguments).flatMap(Int.init) ?? AppSettings.defaultPopoverWidth
        self.gpuCount = Self.value(after: "--gpus", in: arguments).flatMap(Int.init) ?? 8
        switch Self.value(after: "--language", in: arguments)?.lowercased() {
        case "en", "english":
            self.language = .english
        case "ko", "korean":
            self.language = .korean
        case "zh", "zh-hans", "chinese":
            self.language = .simplifiedChinese
        default:
            self.language = .simplifiedChinese
        }
        switch Self.value(after: "--appearance", in: arguments)?.lowercased() {
        case "light":
            self.appearance = .light
        case "system":
            self.appearance = .system
        default:
            self.appearance = .dark
        }
        switch Self.value(after: "--material", in: arguments)?.lowercased() {
        case "frosted", "frostedglass":
            self.material = .frostedGlass
        default:
            self.material = .liquidGlass
        }
    }

    private static func value(after flag: String, in arguments: [String]) -> String? {
        guard let idx = arguments.firstIndex(of: flag), arguments.indices.contains(idx + 1) else { return nil }
        let value = arguments[idx + 1]
        return value.hasPrefix("--") ? nil : value
    }
}

/// 100% synthetic offline GPU cluster fixture for demo and automated regression checks.
/// Never touches `~/.ssh`, Keychain, `UserDefaults.standard`, or network sockets.
enum SyntheticDemoCluster {
    @MainActor
    static func populate(
        store: NVBeaconStore,
        width: Int = AppSettings.defaultPopoverWidth,
        gpuCount: Int = 8,
        language: AppLanguagePreference = .simplifiedChinese,
        appearance: AppAppearanceMode = .dark,
        material: PanelMaterialStyle = .liquidGlass,
        tick: Int = 0
    ) {
        let now = Date()
        let alphaServer = ServerConfig(
            id: "synth-alpha",
            name: "synth-train-alpha",
            sshTarget: "trainer@synth-alpha.invalid",
            isEnabled: true
        )
        let betaServer = ServerConfig(
            id: "synth-beta",
            name: "synth-infer-beta",
            sshTarget: "trainer@synth-beta.invalid",
            isEnabled: true
        )

        let alphaGPUs: [GPUReading] = [
            GPUReading(
                index: 0,
                name: "NVIDIA H100 80GB HBM3 PCIe Enterprise Edition",
                uuid: "GPU-SYNTH-A000-H100-0000",
                utilization: min(99, 86 + (tick % 4) * 3),
                memoryUsedMB: 68_420 + (tick % 3) * 512,
                memoryTotalMB: 81_920,
                temperatureCelsius: 71 + (tick % 2),
                processes: [
                    GPUProcessReading(
                        gpuUUID: "GPU-SYNTH-A000-H100-0000",
                        pid: 41_820,
                        processName: "python3",
                        usedGPUMemoryMB: 52_100,
                        userID: 1001,
                        user: "trainer",
                        commandLine: "python3 -m torch.distributed.run --nproc_per_node=4 train_lantern_llm.py --bf16 --seq-len 8192"
                    ),
                    GPUProcessReading(
                        gpuUUID: "GPU-SYNTH-A000-H100-0000",
                        pid: 41_905,
                        processName: "eval_worker",
                        usedGPUMemoryMB: 16_320,
                        userID: 1002,
                        user: "alice",
                        commandLine: "python3 eval_worker.py --checkpoint step-42000 --batch 32"
                    ),
                ]
            ),
            GPUReading(
                index: 1,
                name: "NVIDIA H100 80GB HBM3 PCIe Enterprise Edition",
                uuid: "GPU-SYNTH-A001-H100-0001",
                utilization: max(60, 94 - (tick % 3) * 4),
                memoryUsedMB: 78_900,
                memoryTotalMB: 81_920,
                temperatureCelsius: 76,
                processes: [
                    GPUProcessReading(
                        gpuUUID: "GPU-SYNTH-A001-H100-0001",
                        pid: 41_821,
                        processName: "python3",
                        usedGPUMemoryMB: 78_900,
                        userID: 1001,
                        user: "trainer",
                        commandLine: "python3 -m torch.distributed.run --local-rank=1 train_lantern_llm.py --bf16"
                    ),
                ]
            ),
            GPUReading(
                index: 2,
                name: "NVIDIA H100 80GB HBM3",
                uuid: "GPU-SYNTH-A002-H100-0002",
                utilization: 52 + (tick % 5) * 2,
                memoryUsedMB: 38_400,
                memoryTotalMB: 81_920,
                temperatureCelsius: 58,
                processes: [
                    GPUProcessReading(
                        gpuUUID: "GPU-SYNTH-A002-H100-0002",
                        pid: 42_110,
                        processName: "vllm-engine",
                        usedGPUMemoryMB: 38_400,
                        userID: 1003,
                        user: "bob",
                        commandLine: "vllm serve synth-model-70b --tensor-parallel-size 1 --port 8000"
                    ),
                ]
            ),
            GPUReading(
                index: 3,
                name: "NVIDIA H100 80GB HBM3",
                uuid: "GPU-SYNTH-A003-H100-0003",
                utilization: 0,
                memoryUsedMB: 12,
                memoryTotalMB: 81_920,
                temperatureCelsius: 34,
                processes: []
            ),
        ]

        let alphaSnapshot = GPUSnapshot(
            takenAt: now.addingTimeInterval(-3),
            gpus: alphaGPUs,
            hostMemory: HostMemoryReading(
                totalKiB: 268_435_456,
                availableKiB: 82_100_000,
                swapTotalKiB: 33_554_432,
                swapFreeKiB: 29_100_000
            ),
            hostCPU: 64 + (tick % 4),
            disks: [
                DiskReading(
                    device: "/dev/nvme0n1p1",
                    fileSystemType: "ext4",
                    mountPoint: "/",
                    totalKiB: 960_000_000,
                    usedKiB: 412_000_000,
                    availableKiB: 548_000_000,
                    owner: "root",
                    ownerUID: 0,
                    containsHomeDirectory: false
                ),
                DiskReading(
                    device: "/dev/nvme1n1",
                    fileSystemType: "xfs",
                    mountPoint: "/data/trainer",
                    totalKiB: 3_800_000_000,
                    usedKiB: 2_660_000_000,
                    availableKiB: 1_140_000_000,
                    owner: "trainer",
                    ownerUID: 1001,
                    containsHomeDirectory: true
                ),
            ]
        )
        let alphaNetwork = NetworkUsageEvaluator.usage(
            previous: NetworkSample(
                takenAt: now.addingTimeInterval(-13),
                interfaces: [NetworkInterfaceReading(name: "eth0", receivedBytes: 979_752_000_000, transmittedBytes: 309_938_000_000)]
            ),
            current: NetworkSample(
                takenAt: now.addingTimeInterval(-3),
                interfaces: [NetworkInterfaceReading(name: "eth0", receivedBytes: 980_000_000_000, transmittedBytes: 310_000_000_000)]
            ),
            maximumInterval: 60
        )
        let alphaState = ServerRuntimeState(
            server: alphaServer,
            snapshot: alphaSnapshot,
            networkUsage: alphaNetwork,
            isRefreshing: false,
            lastErrorMessage: nil,
            passwordSessionState: .notRequired,
            detectedSSHUsername: "trainer",
            detectedSSHUserID: 1001
        )

        var servers = [alphaServer]
        var states = [alphaState]

        if gpuCount > 4 {
            let betaGPUs: [GPUReading] = (0..<4).map { idx in
                let util = [72, 38, 91, 4][idx]
                let memUsed = [31_200, 18_600, 44_100, 24][idx]
                let temp = [63, 49, 73, 31][idx]
                let uuid = "GPU-SYNTH-B00\(idx)-L40S-000\(idx)"
                let procs: [GPUProcessReading] = idx == 3 ? [] : [
                    GPUProcessReading(
                        gpuUUID: uuid,
                        pid: 51_200 + idx,
                        processName: idx == 2 ? "diffusers_srv" : "tritonserver",
                        usedGPUMemoryMB: memUsed,
                        userID: idx == 0 ? 1001 : 1004,
                        user: idx == 0 ? "trainer" : "carol",
                        commandLine: "tritonserver --model-repository=/models/synth-v\(idx)"
                    ),
                ]
                return GPUReading(
                    index: idx,
                    name: "NVIDIA L40S 48GB GDDR6",
                    uuid: uuid,
                    utilization: util,
                    memoryUsedMB: memUsed,
                    memoryTotalMB: 49_152,
                    temperatureCelsius: temp,
                    processes: procs
                )
            }
            let betaSnapshot = GPUSnapshot(
                takenAt: now.addingTimeInterval(-5),
                gpus: betaGPUs,
                hostMemory: HostMemoryReading(
                    totalKiB: 134_217_728,
                    availableKiB: 54_000_000,
                    swapTotalKiB: 16_777_216,
                    swapFreeKiB: 16_777_216
                ),
                hostCPU: 41,
                disks: [
                    DiskReading(
                        device: "/dev/sda1",
                        fileSystemType: "ext4",
                        mountPoint: "/",
                        totalKiB: 480_000_000,
                        usedKiB: 210_000_000,
                        availableKiB: 270_000_000,
                        owner: "root",
                        ownerUID: 0,
                        containsHomeDirectory: false
                    ),
                    DiskReading(
                        device: "10.0.0.8:/exports/shared",
                        fileSystemType: "nfs",
                        mountPoint: "/mnt/shared",
                        totalKiB: 7_600_000_000,
                        usedKiB: 5_700_000_000,
                        availableKiB: 1_900_000_000,
                        owner: "root",
                        ownerUID: 0,
                        containsHomeDirectory: false
                    ),
                ]
            )
            let betaNetwork = NetworkUsageEvaluator.usage(
                previous: NetworkSample(
                    takenAt: now.addingTimeInterval(-15),
                    interfaces: [NetworkInterfaceReading(name: "eth0", receivedBytes: 419_906_000_000, transmittedBytes: 614_859_000_000)]
                ),
                current: NetworkSample(
                    takenAt: now.addingTimeInterval(-5),
                    interfaces: [NetworkInterfaceReading(name: "eth0", receivedBytes: 420_000_000_000, transmittedBytes: 615_000_000_000)]
                ),
                maximumInterval: 60
            )
            let betaState = ServerRuntimeState(
                server: betaServer,
                snapshot: betaSnapshot,
                networkUsage: betaNetwork,
                isRefreshing: false,
                lastErrorMessage: nil,
                passwordSessionState: .notRequired,
                detectedSSHUsername: "trainer",
                detectedSSHUserID: 1001
            )
            servers.append(betaServer)
            states.append(betaState)
        }

        let settings = AppSettings(
            servers: servers,
            languagePreference: language,
            appearanceMode: appearance,
            panelMaterialStyle: material,
            compactMetricsMode: true,
            closesPopoverOnOutsideClick: false,
            popoverWidth: width
        )

        let watchedIdle = [GPUIdleWatch(server: alphaServer, gpu: alphaGPUs[3])]
        let watchedExit = [ProcessExitWatch(server: alphaServer, gpu: alphaGPUs[0], process: alphaGPUs[0].processes[0])]

        store.applySyntheticState(
            settings: settings,
            serverStates: states,
            watchedProcesses: watchedExit,
            watchedIdleGPUs: watchedIdle,
            collapsedHostServerIDs: Set(servers.map(\.id))
        )
    }
}

struct PanelAuditStepRecord: Codable, Equatable {
    let step: String
    let x: Double
    let y: Double
    let maxY: Double
    let width: Double
    let height: Double
    let expectedMenuBarBottomY: Double
    let topGap: Double
    let expectedWidth: Double
    let widthDelta: Double
    let leftDeltaFromBaseline: Double
    let insideVisibleFrame: Bool
    let drifted: Bool
    let captureFile: String?
}

struct PanelAuditReport: Codable, Equatable {
    let bundleIdentifier: String
    let targetWidth: Double
    let baselineX: Double
    let baselineMaxY: Double
    let totalSteps: Int
    let driftCount: Int
    let displayReclampVerified: Bool
    let steps: [PanelAuditStepRecord]
}

/// Runs a standalone real `NSPanel` demo or scripted geometry audit using purely
/// offline synthetic data. Captures ONLY our own panel window view — never the
/// desktop, wallpaper, or any other application.
@MainActor
final class PanelDemoRunner {
    private let options: PanelDemoLaunchOptions
    private let store: NVBeaconStore
    private let controller: StatusItemController
    private var tick = 0
    private var mockGeometry: (screenFrame: CGRect, visibleFrame: CGRect, anchorFrame: CGRect?)

    init(options: PanelDemoLaunchOptions) {
        self.options = options
        let ephemeralSuite = "com.jqbuilds.GPULantern.demo.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: ephemeralSuite) ?? .standard
        self.store = NVBeaconStore(userDefaults: defaults, isOfflineDemo: true)
        SyntheticDemoCluster.populate(
            store: store,
            width: options.width,
            gpuCount: options.gpuCount,
            language: options.language,
            appearance: options.appearance,
            material: options.material
        )

        let screen = NSScreen.main ?? NSScreen.screens.first
        let screenFrame = screen?.frame ?? CGRect(x: 0, y: 0, width: 1_512, height: 982)
        let visibleFrame = screen?.visibleFrame ?? CGRect(x: 0, y: 74, width: 1_512, height: 870)
        // Place synthetic anchor left-of-right-edge so the panel expands down and right cleanly.
        let anchorX = max(visibleFrame.minX + 40, visibleFrame.maxX - CGFloat(options.width) - 80)
        let anchorFrame = CGRect(
            x: anchorX,
            y: visibleFrame.maxY,
            width: 84,
            height: max(24, screenFrame.maxY - visibleFrame.maxY)
        )
        self.mockGeometry = (screenFrame, visibleFrame, anchorFrame)

        self.controller = StatusItemController(
            store: store,
            settingsOpenBridge: SettingsOpenBridge(),
            createsStatusItem: !options.isScriptedAudit
        )
        // Scripted display geometry fixtures must never affect the interactive
        // preview; its real menu-bar item is the same anchor production uses.
        if options.isScriptedAudit {
            self.controller.anchorOverrideProvider = { [weak self] in
                self?.mockGeometry
            }
        }

        self.store.syntheticRefreshHandler = { [weak self] store, _ in
            guard let self else { return }
            self.tick += 1
            let current = store.settings
            let collapsedServers = store.collapsedServerIDs
            let collapsedHost = store.collapsedHostServerIDs
            let selected = store.selectedGPUDetail
            SyntheticDemoCluster.populate(
                store: store,
                width: current.popoverWidth,
                gpuCount: self.options.gpuCount,
                language: current.languagePreference,
                appearance: current.appearanceMode,
                material: current.panelMaterialStyle,
                tick: self.tick
            )
            store.setCompactMetricsMode(current.compactMetricsMode)
            for id in collapsedServers { store.setServerExpanded(false, for: id) }
            for id in collapsedHost { store.setHostInfoExpanded(false, for: id) }
            store.selectedGPUDetail = selected
        }
    }

    func start() {
        if options.isScriptedAudit {
            controller.openPanel(skipFade: true)
            Task { @MainActor [weak self] in
                await self?.runScriptedAuditAndExit()
            }
        } else {
            controller.openPanelWhenAnchorReady(skipFade: true)
            if let path = options.metricsJSONPath {
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(650))
                    guard let self, let session = controller.anchorSession, let anchor = session.anchorFrame else {
                        return
                    }
                    let f = controller.panel.frame
                    let payload: [String: Any] = [
                        "usesRealStatusItem": true,
                        "anchorLeft": anchor.minX, "anchorRight": anchor.maxX,
                        "panelLeft": f.minX, "panelRight": f.maxX, "panelTop": f.maxY,
                        "menuBarBottom": session.menuBarBottomY,
                        "panelWidth": f.width,
                    ]
                    if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]) {
                        try? data.write(to: URL(filePath: path), options: .atomic)
                    }
                }
            }
        }
    }

    private func pumpRunLoop(milliseconds: Int = 80) async {
        try? await Task.sleep(for: .milliseconds(milliseconds))
        controller.syncPanelAndStatusItemFromStore()
        controller.settleLayoutSynchronously()
        try? await Task.sleep(for: .milliseconds(30))
        controller.settleLayoutSynchronously()
    }

    private func runScriptedAuditAndExit() async {
        if let captureDir = options.captureDirectory {
            try? FileManager.default.createDirectory(atPath: captureDir, withIntermediateDirectories: true)
        }

        await pumpRunLoop(milliseconds: 120)

        let baselineFrame = controller.panel.frame
        let baselineX = Double(baselineFrame.origin.x)
        let baselineMaxY = Double(baselineFrame.maxY)
        let expectedWidth = Double(store.settings.resolvedPopoverWidth)

        var records: [PanelAuditStepRecord] = []
        var driftCount = 0

        func recordStep(
            _ name: String,
            capture: Bool = false,
            expectLockedBaseline: Bool = true
        ) {
            let frame = controller.panel.frame
            let visible = mockGeometry.visibleFrame
            let screen = mockGeometry.screenFrame
            let expectedTopY = GPULanternFloatingPanelLayout.menuBarBottomY(
                anchorFrame: controller.anchorSession?.anchorFrame,
                visibleFrame: visible,
                screenFrame: screen
            )
            let topGap = Double(expectedTopY - frame.maxY)
            let targetW = min(expectedWidth, Double(visible.width))
            let widthDelta = Double(frame.width) - targetW
            let leftDelta = Double(frame.origin.x) - baselineX
            let inside = visible.insetBy(dx: -0.5, dy: -0.5).contains(frame)
            let drifted: Bool
            if expectLockedBaseline {
                drifted = abs(topGap) > 0.5 || abs(widthDelta) > 0.5 || abs(leftDelta) > 0.5 || !inside
            } else {
                drifted = abs(topGap) > 0.5 || abs(widthDelta) > 0.5 || !inside
            }
            if drifted { driftCount += 1 }

            var savedPath: String?
            if capture, let captureDir = options.captureDirectory {
                let fileURL = URL(filePath: captureDir).appending(path: "\(name).png")
                if captureOwnWindowOnly(to: fileURL) {
                    savedPath = fileURL.path
                }
            }

            records.append(PanelAuditStepRecord(
                step: name,
                x: Double(frame.origin.x),
                y: Double(frame.origin.y),
                maxY: Double(frame.maxY),
                width: Double(frame.width),
                height: Double(frame.height),
                expectedMenuBarBottomY: Double(expectedTopY),
                topGap: topGap,
                expectedWidth: targetW,
                widthDelta: widthDelta,
                leftDeltaFromBaseline: leftDelta,
                insideVisibleFrame: inside,
                drifted: drifted,
                captureFile: savedPath
            ))
        }

        // 1. Initial Overview (Liquid Glass, Dark, Compact 372pt, 8 GPUs)
        recordStep("01_overview_liquid_dark_compact", capture: true)

        // 2. Toggle to standard rows (with second inline meter)
        store.setCompactMetricsMode(false)
        await pumpRunLoop()
        recordStep("02_overview_standard_rows", capture: false)

        // 3. Back to compact mode
        store.setCompactMetricsMode(true)
        await pumpRunLoop()
        recordStep("03_overview_compact_restored", capture: false)

        // 4. Switch in-place to GPU 0 Detail view
        store.selectGPUDetail(serverID: "synth-alpha", gpuID: 0)
        await pumpRunLoop()
        recordStep("04_detail_gpu0_dark", capture: true)

        // 5. Return to Overview
        store.clearGPUDetail()
        await pumpRunLoop()
        recordStep("05_back_to_overview", capture: false)

        // 6. Synthetic live refresh
        store.refreshNow()
        await pumpRunLoop()
        recordStep("06_after_refresh", capture: false)

        // 7. Collapse second server (height shrinks)
        store.setServerExpanded(false, for: "synth-beta")
        await pumpRunLoop()
        recordStep("07_collapse_server_beta", capture: false)

        // 8. Expand second server (height grows back)
        store.setServerExpanded(true, for: "synth-beta")
        await pumpRunLoop()
        recordStep("08_expand_server_beta", capture: false)

        // 9. Switch to Light appearance (Liquid Glass)
        store.setAppearanceMode(.light)
        NSApp.appearance = GPULanternPresentation.windowAppearance(for: .light)
        await pumpRunLoop()
        recordStep("09_overview_liquid_light", capture: true)

        // 10. Switch to Frosted Glass (Light)
        store.setPanelMaterialStyle(.frostedGlass)
        await pumpRunLoop()
        recordStep("10_overview_frosted_light", capture: false)

        // 11. Switch to Dark appearance (Frosted Glass)
        store.setAppearanceMode(.dark)
        NSApp.appearance = GPULanternPresentation.windowAppearance(for: .dark)
        await pumpRunLoop()
        recordStep("11_overview_frosted_dark", capture: true)

        // 12. Simulate brief status-item anchor loss + spurious screen notification -> 0pt drift!
        let savedGeometry = mockGeometry
        mockGeometry = (savedGeometry.screenFrame, savedGeometry.visibleFrame, nil)
        controller.handleTransientAnchorLoss(nil)
        controller.screenParametersDidChange()
        await pumpRunLoop()
        recordStep("12_transient_anchor_loss", capture: false)

        // 13. Simulate genuine display change to narrow screen (width 360) -> must re-clamp!
        let narrowScreen = CGRect(x: 0, y: 0, width: 360, height: 680)
        let narrowVisible = CGRect(x: 0, y: 40, width: 360, height: 616) // menuBarBottomY = 656
        let narrowAnchor = CGRect(x: 260, y: 656, width: 80, height: 24)
        mockGeometry = (narrowScreen, narrowVisible, narrowAnchor)
        controller.screenParametersDidChange()
        await pumpRunLoop()
        recordStep("13_display_change_narrow_360", capture: false, expectLockedBaseline: false)

        let narrowRecord = records.last
        let reclampOK = (narrowRecord?.insideVisibleFrame == true)
            && abs((narrowRecord?.topGap ?? 99)) <= 0.5
            && abs((narrowRecord?.width ?? 0) - 360) <= 0.5

        let report = PanelAuditReport(
            bundleIdentifier: GPULanternRuntime.effectiveBundleIdentifier,
            targetWidth: expectedWidth,
            baselineX: baselineX,
            baselineMaxY: baselineMaxY,
            totalSteps: records.count,
            driftCount: driftCount,
            displayReclampVerified: reclampOK,
            steps: records
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(report) {
            if let path = options.metricsJSONPath {
                let url = URL(filePath: path)
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: url, options: .atomic)
            }
            if let json = String(data: data, encoding: .utf8) {
                print(json)
            }
        }

        controller.closePanel()
        exit(driftCount == 0 && reclampOK ? 0 : 2)
    }

    /// Renders ONLY our own panel's SwiftUI content at the live `panel.frame.size`
    /// onto a clean solid neutral canvas (100% isolated from real desktop, wallpaper,
    /// or any other app, and avoiding `NSGlassEffectView`'s offscreen `cacheDisplay`
    /// vibrancy-mask inversion).
    private func captureOwnWindowOnly(to url: URL) -> Bool {
        let size = controller.panel.frame.size
        guard size.width > 1, size.height > 1 else { return false }

        let appearance = GPULanternPresentation.windowAppearance(for: store.settings.appearanceMode)
            ?? controller.panel.effectiveAppearance
        let snapshotView = NSHostingView(
            rootView: StatusMenuView(
                store: store,
                onContentHeightChange: { _ in },
                presentation: .popover
            )
        )
        snapshotView.appearance = appearance
        snapshotView.frame = NSRect(origin: .zero, size: size)
        snapshotView.layoutSubtreeIfNeeded()

        let bounds = NSRect(origin: .zero, size: size)
        let scale: CGFloat = 2.0
        let pad: CGFloat = 16
        let canvasW = Int(((size.width + pad * 2) * scale).rounded())
        let canvasH = Int(((size.height + pad * 2) * scale).rounded())

        var renderedImage: CGImage?
        appearance.performAsCurrentDrawingAppearance {
            if let rep = snapshotView.bitmapImageRepForCachingDisplay(in: bounds) {
                snapshotView.cacheDisplay(in: bounds, to: rep)
                renderedImage = rep.cgImage
            }
        }
        guard let viewCG = renderedImage else { return false }

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(
            data: nil, width: canvasW, height: canvasH, bitsPerComponent: 8, bytesPerRow: 0,
            space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return false }

        let isDark = store.settings.appearanceMode == .dark
        let isFrosted = store.settings.panelMaterialStyle == .frostedGlass
        let bgGray: CGFloat = isDark ? 0.08 : 0.87
        ctx.setFillColor(CGColor(gray: bgGray, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: canvasW, height: canvasH))

        let drawRect = CGRect(
            x: pad * scale,
            y: pad * scale,
            width: size.width * scale,
            height: size.height * scale
        )
        let corner = GPULanternPresentation.floatingPanelCornerRadius * scale
        let clipPath = CGPath(roundedRect: drawRect, cornerWidth: corner, cornerHeight: corner, transform: nil)
        ctx.saveGState()
        ctx.addPath(clipPath)
        ctx.clip()
        let panelFillGray: CGFloat = isDark
            ? (isFrosted ? 0.17 : 0.14)
            : (isFrosted ? 0.94 : 0.97)
        ctx.setFillColor(CGColor(gray: panelFillGray, alpha: 1.0))
        ctx.fill(drawRect)
        ctx.draw(viewCG, in: drawRect)
        ctx.restoreGState()

        ctx.setStrokeColor(CGColor(gray: isDark ? 1.0 : 0.0, alpha: isDark ? 0.18 : 0.14))
        ctx.setLineWidth(1.5)
        ctx.addPath(clipPath)
        ctx.strokePath()

        guard let finalImage = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { return false }
        CGImageDestinationAddImage(dest, finalImage, nil)
        return CGImageDestinationFinalize(dest)
    }
}
