import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import GPULantern

private let refScreen = CGRect(x: 0, y: 0, width: 2_048, height: 1_152)
private let refVisible = CGRect(x: 0, y: 67, width: 2_048, height: 1_055) // menu bar bottom = 1122
private let refPanelSize = CGSize(width: GPULanternPresentation.defaultPanelWidth, height: 540)

// MARK: - Zero-gap top edge & down-and-right anchoring

@Test func floatingPanelSitsFlushAgainstMenuBarBottomWithZeroGap() {
    #expect(GPULanternFloatingPanelLayout.topGap == 0)
    #expect(GPULanternPresentation.defaultPanelWidth == 372)

    let screen = CGRect(x: 0, y: 0, width: 1_512, height: 982)
    let visible = CGRect(x: 0, y: 74, width: 1_512, height: 870) // notched 38 pt bar -> bottom = 944

    // Case 1: Status button sits centered higher inside the notched bar.
    let notchedAnchor = CGRect(x: 1_000, y: 951, width: 78, height: 24)
    let notchedFrame = GPULanternFloatingPanelLayout.frame(
        panelSize: refPanelSize,
        anchorFrame: notchedAnchor,
        visibleFrame: visible,
        screenFrame: screen
    )
    #expect(notchedFrame.maxY == visible.maxY)
    #expect(notchedFrame.minX == notchedAnchor.minX)
    #expect(notchedFrame.width == 372)
    #expect(visible.contains(notchedFrame))

    // Case 2: Status bar window overhangs 1 pt below visibleFrame.maxY.
    let overhangAnchor = CGRect(x: 1_000, y: 943, width: 78, height: 39)
    let overhangFrame = GPULanternFloatingPanelLayout.frame(
        panelSize: refPanelSize,
        anchorFrame: overhangAnchor,
        visibleFrame: visible,
        screenFrame: screen
    )
    #expect(overhangFrame.maxY == visible.maxY)
    #expect(overhangFrame.minX == overhangAnchor.minX)
}

@Test func floatingPanelExpandsDownAndRightFromAnchorAndClampsEdges() {
    // Open down and right from status item leading edge.
    let midAnchor = CGRect(x: 1_200, y: 1_122, width: 84, height: 30)
    let midFrame = GPULanternFloatingPanelLayout.frame(
        panelSize: refPanelSize, anchorFrame: midAnchor, visibleFrame: refVisible, screenFrame: refScreen
    )
    #expect(midFrame.minX == midAnchor.minX)
    #expect(midFrame.maxY == refVisible.maxY)
    #expect(midFrame.width == 372)
    #expect(refVisible.contains(midFrame))

    // Near right edge: clamps inside horizontalInset.
    let rightAnchor = CGRect(x: 1_900, y: 1_122, width: 80, height: 30)
    let rightFrame = GPULanternFloatingPanelLayout.frame(
        panelSize: refPanelSize, anchorFrame: rightAnchor, visibleFrame: refVisible, screenFrame: refScreen
    )
    #expect(rightFrame.maxX == rightAnchor.maxX)
    #expect(rightFrame.maxY == refVisible.maxY)
    #expect(refVisible.contains(rightFrame))

    // Near left edge: clamps inside horizontalInset.
    let leftAnchor = CGRect(x: 0, y: 1_122, width: 40, height: 30)
    let leftFrame = GPULanternFloatingPanelLayout.frame(
        panelSize: refPanelSize, anchorFrame: leftAnchor, visibleFrame: refVisible, screenFrame: refScreen
    )
    #expect(leftFrame.minX == refVisible.minX + GPULanternFloatingPanelLayout.horizontalInset)
    #expect(leftFrame.maxY == refVisible.maxY)
    #expect(refVisible.contains(leftFrame))
}

// MARK: - Narrow screen, non-primary screen, hidden menu bar regressions

@Test func narrowAndRotatedDisplaysClampWidthAndEdgesWithoutCrossingMenuBar() {
    // Narrow 350 pt display (narrower than 372 pt default panel) clamps width cleanly.
    let narrowScreen = CGRect(x: 0, y: 0, width: 350, height: 700)
    let narrowVisible = CGRect(x: 0, y: 36, width: 350, height: 640) // maxY = 676
    let narrowAnchor = CGRect(x: 260, y: 676, width: 64, height: 24)
    let narrowFrame = GPULanternFloatingPanelLayout.frame(
        panelSize: refPanelSize, anchorFrame: narrowAnchor, visibleFrame: narrowVisible, screenFrame: narrowScreen
    )
    #expect(narrowFrame.width == 350)
    #expect(narrowFrame.minX == 0)
    #expect(narrowFrame.maxY == narrowVisible.maxY)
    #expect(narrowVisible.contains(narrowFrame))

    // Portrait display (900 x 1440) with anchor near right edge.
    let portraitScreen = CGRect(x: 0, y: 0, width: 900, height: 1_440)
    let portraitVisible = CGRect(x: 0, y: 68, width: 900, height: 1_342) // maxY = 1410
    let portraitAnchor = CGRect(x: 780, y: 1_410, width: 72, height: 30)
    let portraitFrame = GPULanternFloatingPanelLayout.frame(
        panelSize: refPanelSize, anchorFrame: portraitAnchor, visibleFrame: portraitVisible, screenFrame: portraitScreen
    )
    #expect(portraitFrame.width == 372)
    #expect(portraitFrame.maxX == portraitAnchor.maxX)
    #expect(portraitFrame.maxY == portraitVisible.maxY)
    #expect(portraitVisible.contains(portraitFrame))
}

@Test func nonPrimaryScreensWithNegativeAndPositiveOffsetsClampCorrectly() {
    // Secondary display to the left of main (negative X).
    let leftScreen = CGRect(x: -1_920, y: 0, width: 1_920, height: 1_104)
    let leftVisible = CGRect(x: -1_920, y: 0, width: 1_920, height: 1_080)
    let leftAnchor = CGRect(x: -1_600, y: 1_080, width: 80, height: 24)
    let leftFrame = GPULanternFloatingPanelLayout.frame(
        panelSize: refPanelSize, anchorFrame: leftAnchor, visibleFrame: leftVisible, screenFrame: leftScreen
    )
    #expect(leftFrame.minX == leftAnchor.minX)
    #expect(leftFrame.maxY == leftVisible.maxY)
    #expect(leftVisible.contains(leftFrame))

    // Secondary display to the right and vertically offset (negative Y).
    let rightScreen = CGRect(x: 1_512, y: -240, width: 2_560, height: 1_440)
    let rightVisible = CGRect(x: 1_512, y: -240, width: 2_560, height: 1_410) // maxY = 1170
    let rightAnchor = CGRect(x: 3_960, y: 1_170, width: 80, height: 30)
    let rightFrame = GPULanternFloatingPanelLayout.frame(
        panelSize: refPanelSize, anchorFrame: rightAnchor, visibleFrame: rightVisible, screenFrame: rightScreen
    )
    #expect(rightFrame.maxX == rightAnchor.maxX)
    #expect(rightFrame.maxY == rightVisible.maxY)
    #expect(rightVisible.contains(rightFrame))
}

@Test func autoHiddenMenuBarAlignsBelowRevealedAnchorWithoutCrossingIt() {
    let screen = CGRect(x: 0, y: 0, width: 1_280, height: 500)
    let visible = screen // Auto-hidden menu bar and Dock: visible.maxY == screen.maxY
    let revealedAnchor = CGRect(x: 820, y: 476, width: 76, height: 24)
    let height = GPULanternFloatingPanelLayout.panelHeight(
        contentHeight: 640, fitting: visible, anchorFrame: revealedAnchor, screenFrame: screen
    )
    let frame = GPULanternFloatingPanelLayout.frame(
        panelSize: CGSize(width: 372, height: height),
        anchorFrame: revealedAnchor,
        visibleFrame: visible,
        screenFrame: screen
    )
    #expect(frame.maxY == revealedAnchor.minY)
    #expect(frame.minX == revealedAnchor.minX)
    #expect(frame.minY >= visible.minY + GPULanternFloatingPanelLayout.bottomInset)
    #expect(visible.contains(frame))
}

// MARK: - Session anchor lock: zero drift on transitions, brief anchor loss & display change notifications

@Test func anchorSessionDoesNotDriftAcrossViewSwitchesOrTransientAnchorLoss() {
    let anchor = CGRect(x: 1_200, y: 1_122, width: 84, height: 30)
    var session = GPULanternPanelAnchorSession(
        anchorFrame: anchor,
        visibleFrame: refVisible,
        screenFrame: refScreen
    )
    let baseline = session.resolveFrame(panelWidth: 372, contentHeight: 540)
    #expect(baseline.minX == 1_200)
    #expect(baseline.maxY == 1_122)
    #expect(baseline.width == 372)

    // Simulate overview -> detail -> back -> refresh -> collapse -> expand -> theme/material switches.
    for contentHeight in [CGFloat(420), 610, 540, 290, 640, 880, 540] {
        let frame = session.resolveFrame(panelWidth: 372, contentHeight: contentHeight)
        #expect(frame.minX == baseline.minX)
        #expect(frame.maxY == baseline.maxY)
        #expect(frame.width == 372)
    }

    // Transient anchor loss (nil) and provisional (0, 0) status window must not drift the locked anchor.
    session.observeAnchorProbe(nil)
    session.observeAnchorProbe(CGRect(x: 0, y: 0, width: 84, height: 24))
    let afterLoss = session.resolveFrame(panelWidth: 372, contentHeight: 540)
    #expect(afterLoss == baseline)

    // Spurious screen parameters notification with identical screen geometry must not drift even if anchor is nil.
    let changed = session.reconcileDisplayChange(
        liveScreenFrame: refScreen,
        liveVisibleFrame: refVisible,
        liveAnchor: nil
    )
    #expect(!changed)
    #expect(session.resolveFrame(panelWidth: 372, contentHeight: 540) == baseline)

    // Genuine display parameter change (resolution narrows to 360 pt wide) re-clamps cleanly.
    let narrowScreen = CGRect(x: 0, y: 0, width: 360, height: 700)
    let narrowVisible = CGRect(x: 0, y: 36, width: 360, height: 640)
    let genuineChange = session.reconcileDisplayChange(
        liveScreenFrame: narrowScreen,
        liveVisibleFrame: narrowVisible,
        liveAnchor: CGRect(x: 260, y: 676, width: 64, height: 24)
    )
    #expect(genuineChange)
    let reclamped = session.resolveFrame(panelWidth: 372, contentHeight: 540)
    #expect(reclamped.width == 360)
    #expect(reclamped.minX == 0)
    #expect(reclamped.maxY == narrowVisible.maxY)
    #expect(narrowVisible.contains(reclamped))
}

// MARK: - Real NSPanel & GPULanternPanelShellView AppKit resize invariant

@MainActor
private func expectPanelShellPinsToParentBounds(
    material: PanelMaterialStyle,
    reduceTransparency: Bool
) {
    let width = GPULanternPresentation.defaultPanelWidth
    let initialHeight: CGFloat = 460
    let child = NSView(frame: NSRect(x: 0, y: 0, width: width, height: initialHeight))
    let shell = GPULanternPanelShellView(
        content: child,
        cornerRadius: GPULanternPresentation.floatingPanelCornerRadius,
        material: material,
        reduceTransparency: reduceTransparency,
        appearance: NSAppearance(named: .darkAqua)
    )

    let panel = GPULanternFloatingPanel(
        contentRect: NSRect(x: 400, y: 400, width: width, height: initialHeight),
        styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered,
        defer: false
    )
    panel.isReleasedWhenClosed = false
    panel.level = .statusBar
    panel.contentView = shell
    shell.autoresizingMask = [.width, .height]
    panel.setFrame(NSRect(x: 400, y: 400, width: width, height: initialHeight), display: false)
    shell.layoutSubtreeIfNeeded()

    var oldHeight = initialHeight
    for newHeight in [CGFloat(460), 640, 340, 580, 640] {
        let newSize = NSSize(width: width, height: newHeight)
        let expectedLocal = NSRect(origin: .zero, size: newSize)
        panel.setFrame(NSRect(x: 400, y: 860 - newHeight, width: width, height: newHeight), display: false)
        shell.syncFrames(to: newSize)
        // Replay NSNextStepFrame deferred resize with old superview height.
        shell.resize(withOldSuperviewSize: NSSize(width: width, height: oldHeight))
        #expect(shell.frame == expectedLocal)
        #expect(child.frame == expectedLocal)
        shell.layoutSubtreeIfNeeded()
        #expect(shell.frame == expectedLocal)
        #expect(child.frame == expectedLocal)
        #expect(panel.frame.maxY == 860)
        #expect(panel.frame.width == width)
        oldHeight = newHeight
    }
    panel.contentView = nil
}

@MainActor
@Test func panelShellPinsExactBoundsForLiquidGlassFrostedAndOpaqueFallback() {
    expectPanelShellPinsToParentBounds(material: .liquidGlass, reduceTransparency: false)
    expectPanelShellPinsToParentBounds(material: .frostedGlass, reduceTransparency: false)
    expectPanelShellPinsToParentBounds(material: .liquidGlass, reduceTransparency: true)
}

@MainActor
@Test func liveStatusItemControllerMaintainsZeroGapAndZeroDriftAcrossRealNSPanelTransitions() {
    let suite = "com.jqbuilds.GPULantern.test.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    let store = NVBeaconStore(userDefaults: defaults, isOfflineDemo: true)
    SyntheticDemoCluster.populate(store: store, width: 372, gpuCount: 8, appearance: .dark, material: .liquidGlass)

    let controller = StatusItemController(
        store: store,
        settingsOpenBridge: SettingsOpenBridge(),
        createsStatusItem: false
    )
    defer { controller.stop() }

    let screen = CGRect(x: 0, y: 0, width: 1_512, height: 982)
    let visible = CGRect(x: 0, y: 74, width: 1_512, height: 870) // menu bar bottom = 944
    let anchor = CGRect(x: 980, y: 944, width: 84, height: 38)
    var currentGeo: (CGRect, CGRect, CGRect?) = (screen, visible, anchor)
    controller.anchorOverrideProvider = { currentGeo }

    controller.openPanel(skipFade: true)
    controller.settleLayoutSynchronously()

    let base = controller.panel.frame
    #expect(base.width == 372)
    #expect(base.minX == 980)
    #expect(base.maxY == 944)

    // Detail view, back, collapse/expand, light/dark, material toggle, transient anchor loss.
    store.selectGPUDetail(serverID: "synth-alpha", gpuID: 0)
    controller.syncPanelAndStatusItemFromStore()
    controller.settleLayoutSynchronously()
    #expect(controller.panel.frame.minX == base.minX)
    #expect(controller.panel.frame.maxY == base.maxY)
    #expect(controller.panel.frame.width == 372)

    store.clearGPUDetail()
    store.setAppearanceMode(.light)
    store.setPanelMaterialStyle(.frostedGlass)
    controller.syncPanelAndStatusItemFromStore()
    controller.settleLayoutSynchronously()
    #expect(controller.panel.frame.minX == base.minX)
    #expect(controller.panel.frame.maxY == base.maxY)
    #expect(controller.panel.frame.width == 372)

    // Transient anchor loss + spurious screen notification -> 0 pt drift!
    currentGeo = (screen, visible, nil)
    controller.handleTransientAnchorLoss(nil)
    controller.screenParametersDidChange()
    #expect(controller.panel.frame.minX == base.minX)
    #expect(controller.panel.frame.maxY == base.maxY)

    // Genuine display change to narrow 360 pt screen -> cleanly re-clamps!
    let narrowScreen = CGRect(x: 0, y: 0, width: 360, height: 680)
    let narrowVisible = CGRect(x: 0, y: 40, width: 360, height: 616)
    currentGeo = (narrowScreen, narrowVisible, CGRect(x: 260, y: 656, width: 64, height: 24))
    controller.screenParametersDidChange()
    #expect(controller.panel.frame.width == 360)
    #expect(controller.panel.frame.minX == 0)
    #expect(controller.panel.frame.maxY == narrowVisible.maxY)
    #expect(narrowVisible.contains(controller.panel.frame))
}
