import AppKit
import SwiftUI

/// Visual surface material for the arrow-less floating panel.
enum PanelMaterialStyle: String, Codable, CaseIterable, Equatable, Hashable, Identifiable, Sendable {
    case liquidGlass
    case frostedGlass

    var id: String { rawValue }

    func title(in language: AppInterfaceLanguage) -> String {
        switch self {
        case .liquidGlass:
            return language.text("Liquid Glass", "리퀴드 글래스", "液态玻璃")
        case .frostedGlass:
            return language.text("Frosted Glass", "반투명 유리", "毛玻璃")
        }
    }

    func detailText(in language: AppInterfaceLanguage) -> String {
        switch self {
        case .liquidGlass:
            return language.text(
                "Use native macOS Liquid Glass (falls back to frosted glass on older macOS).",
                "네이티브 macOS 리퀴드 글래스를 사용합니다(이전 macOS에서는 반투명 유리로 대체).",
                "使用原生 macOS 液态玻璃材质（旧版 macOS 自动回退为毛玻璃）。"
            )
        case .frostedGlass:
            return language.text(
                "Use classic macOS frosted glass translucency.",
                "클래식 macOS 반투명 유리 재질을 사용합니다.",
                "使用经典 macOS 毛玻璃半透明材质。"
            )
        }
    }

    var toggled: Self {
        self == .liquidGlass ? .frostedGlass : .liquidGlass
    }
}

enum GPULanternPresentation {
    /// Default unified width for both Overview and Detail views (docs/CompactLayout.md).
    static let defaultPanelWidth: CGFloat = 372
    static let minimumPanelWidth: CGFloat = 360
    static let maximumPanelWidth: CGFloat = 384

    /// Hard ceiling for the floating panel height, further clamped by the screen.
    static let defaultMaximumHeight: CGFloat = 640
    static let floatingPanelCornerRadius: CGFloat = 20

    static func windowAppearance(for mode: AppAppearanceMode) -> NSAppearance? {
        switch mode {
        case .system:
            return nil
        case .light:
            return NSAppearance(named: .aqua)
        case .dark:
            return NSAppearance(named: .darkAqua)
        }
    }

    static func colorScheme(for mode: AppAppearanceMode) -> ColorScheme? {
        switch mode {
        case .system:
            return nil
        case .light:
            return .light
        case .dark:
            return .dark
        }
    }

    static var supportsNativeLiquidGlass: Bool {
        if #available(macOS 26.0, *) {
            return true
        }
        return false
    }
}

/// Pure AppKit screen-coordinate geometry (origin bottom-left, +Y upward) for
/// the arrow-less floating panel.
///
/// The glass panel's real top edge sits flush against the menu bar bottom line
/// with `topGap = 0` (window shadow renders outside `panel.frame`), expanding
/// down and right from the status item's leading edge and clamping cleanly
/// inside `visibleFrame`.
enum GPULanternFloatingPanelLayout {
    static let topGap: CGFloat = 0
    static let horizontalInset: CGFloat = 10
    static let bottomInset: CGFloat = 12
    static let fallbackInset: CGFloat = 16
    static let heightMargin: CGFloat = 24
    static let minimumHeight: CGFloat = 220

    /// Resolves the exact AppKit Y coordinate of the menu bar bottom line.
    ///
    /// - Permanently visible menu bar (`screenFrame.maxY - visibleFrame.maxY > 1`):
    ///   `visibleFrame.maxY` is the menu bar bottom line, even on notched displays
    ///   where the status button sits higher or its window overhangs by 1–2 pt.
    /// - Auto-hidden menu bar (`screenFrame.maxY <= visibleFrame.maxY + 1`):
    ///   a revealed status item's `anchorFrame.minY` defines the menu bar bottom line.
    static func menuBarBottomY(
        anchorFrame: CGRect?,
        visibleFrame: CGRect,
        screenFrame: CGRect? = nil
    ) -> CGFloat {
        if let screenFrame, screenFrame.maxY - visibleFrame.maxY > 1 {
            return visibleFrame.maxY
        }
        guard let anchorFrame else { return visibleFrame.maxY }
        if anchorFrame.minY >= visibleFrame.maxY - 2 {
            return visibleFrame.maxY
        }
        return max(visibleFrame.minY, min(anchorFrame.minY, visibleFrame.maxY))
    }

    static func maximumHeight(
        fitting visibleFrame: CGRect,
        anchorFrame: CGRect? = nil,
        screenFrame: CGRect? = nil,
        ceiling: CGFloat = GPULanternPresentation.defaultMaximumHeight
    ) -> CGFloat {
        let topY = menuBarBottomY(anchorFrame: anchorFrame, visibleFrame: visibleFrame, screenFrame: screenFrame) - topGap
        let availableFromTop = topY - (visibleFrame.minY + bottomInset)
        let screenBudget = min(visibleFrame.height - heightMargin, availableFromTop)
        return max(minimumHeight, min(ceiling, screenBudget))
    }

    static func panelHeight(
        contentHeight: CGFloat,
        fitting visibleFrame: CGRect,
        anchorFrame: CGRect? = nil,
        screenFrame: CGRect? = nil,
        ceiling: CGFloat = GPULanternPresentation.defaultMaximumHeight
    ) -> CGFloat {
        let maxH = maximumHeight(
            fitting: visibleFrame,
            anchorFrame: anchorFrame,
            screenFrame: screenFrame,
            ceiling: ceiling
        )
        guard contentHeight.isFinite, contentHeight > 0 else { return maxH }
        return max(minimumHeight, min(contentHeight, maxH))
    }

    static func frame(
        panelSize: CGSize,
        anchorFrame: CGRect?,
        visibleFrame: CGRect,
        screenFrame: CGRect? = nil
    ) -> CGRect {
        let width = min(max(panelSize.width, 1), max(visibleFrame.width, 1))
        let topY = menuBarBottomY(anchorFrame: anchorFrame, visibleFrame: visibleFrame, screenFrame: screenFrame) - topGap
        let maxHeightBelowTop = max(1, topY - visibleFrame.minY)
        let height = min(max(panelSize.height, 1), min(max(visibleFrame.height, 1), maxHeightBelowTop))

        let hasHorizontalRoom = visibleFrame.width >= width + horizontalInset * 2
        let minimumX = hasHorizontalRoom ? visibleFrame.minX + horizontalInset : visibleFrame.minX
        let maximumX = hasHorizontalRoom
            ? visibleFrame.maxX - width - horizontalInset
            : max(visibleFrame.minX, visibleFrame.maxX - width)
        let lastX = max(visibleFrame.minX, visibleFrame.maxX - width)

        let originX: CGFloat
        if let anchorFrame {
            // Prefer the item's leading edge. When space runs out to the
            // right, align the panel's trailing edge to the same item rather
            // than leaving it floating at an unrelated display-edge inset.
            let preferredX = anchorFrame.minX <= maximumX
                ? anchorFrame.minX : anchorFrame.maxX - width
            originX = min(max(preferredX, minimumX), max(minimumX, maximumX))
        } else {
            let fallbackX = visibleFrame.maxX - width - fallbackInset
            originX = min(max(fallbackX, visibleFrame.minX), lastX)
        }

        // Maintain `maxY == topY` whenever the panel fits above the bottom edge.
        let idealY = topY - height
        let minimumY = min(idealY, visibleFrame.minY + bottomInset)
        let originY = max(visibleFrame.minY, max(minimumY, idealY))

        return CGRect(
            x: min(max(originX, visibleFrame.minX), lastX),
            y: min(originY, max(visibleFrame.minY, topY - height)),
            width: width,
            height: height
        )
    }

    /// Validates whether a candidate status-item screen rect genuinely resides
    /// inside the menu bar strip of `screenFrame`. Rejects provisional `(0,0)` or
    /// off-screen frames reported briefly by AppKit during updates.
    static func isValidMenuBarAnchor(
        _ rect: CGRect,
        screenFrame: CGRect,
        visibleFrame: CGRect
    ) -> Bool {
        guard rect.width >= 1, rect.height >= 1 else { return false }
        guard rect.midX >= screenFrame.minX, rect.midX <= screenFrame.maxX else { return false }
        // Must sit inside or immediately adjacent to the top menu bar strip.
        guard rect.minY >= visibleFrame.maxY - 64, rect.maxY <= screenFrame.maxY + 2 else { return false }
        return true
    }
}

/// Quantized display geometry signature so spurious `didChangeScreenParameters`
/// notifications (with unchanged screen/visible bounds) do not disturb a locked
/// panel anchor.
struct GPULanternDisplaySignature: Equatable, Sendable {
    let screenX: Int
    let screenY: Int
    let screenWidth: Int
    let screenHeight: Int
    let visibleX: Int
    let visibleY: Int
    let visibleWidth: Int
    let visibleHeight: Int

    init(screenFrame: CGRect, visibleFrame: CGRect) {
        self.screenX = Int((screenFrame.origin.x * 2).rounded())
        self.screenY = Int((screenFrame.origin.y * 2).rounded())
        self.screenWidth = Int((screenFrame.width * 2).rounded())
        self.screenHeight = Int((screenFrame.height * 2).rounded())
        self.visibleX = Int((visibleFrame.origin.x * 2).rounded())
        self.visibleY = Int((visibleFrame.origin.y * 2).rounded())
        self.visibleWidth = Int((visibleFrame.width * 2).rounded())
        self.visibleHeight = Int((visibleFrame.height * 2).rounded())
    }
}

/// Locks anchor and display geometry for an open panel session so in-panel view
/// transitions (overview <-> detail), live refreshes, expand/collapse, theme or
/// material switches, and transient anchor loss produce 0 pt drift, while a
/// genuine display change cleanly re-clamps the panel.
struct GPULanternPanelAnchorSession: Equatable, Sendable {
    private(set) var anchorFrame: CGRect?
    private(set) var visibleFrame: CGRect
    private(set) var screenFrame: CGRect
    private(set) var displaySignature: GPULanternDisplaySignature

    init(anchorFrame: CGRect?, visibleFrame: CGRect, screenFrame: CGRect) {
        self.screenFrame = screenFrame
        self.visibleFrame = visibleFrame
        self.displaySignature = GPULanternDisplaySignature(screenFrame: screenFrame, visibleFrame: visibleFrame)
        if let anchorFrame,
           GPULanternFloatingPanelLayout.isValidMenuBarAnchor(
               anchorFrame, screenFrame: screenFrame, visibleFrame: visibleFrame
           ) {
            self.anchorFrame = anchorFrame
        } else {
            self.anchorFrame = nil
        }
    }

    var menuBarBottomY: CGFloat {
        GPULanternFloatingPanelLayout.menuBarBottomY(
            anchorFrame: anchorFrame,
            visibleFrame: visibleFrame,
            screenFrame: screenFrame
        )
    }

    func maximumHeight(ceiling: CGFloat = GPULanternPresentation.defaultMaximumHeight) -> CGFloat {
        GPULanternFloatingPanelLayout.maximumHeight(
            fitting: visibleFrame,
            anchorFrame: anchorFrame,
            screenFrame: screenFrame,
            ceiling: ceiling
        )
    }

    func resolveFrame(
        panelWidth: CGFloat,
        contentHeight: CGFloat,
        ceiling: CGFloat = GPULanternPresentation.defaultMaximumHeight
    ) -> CGRect {
        let height = GPULanternFloatingPanelLayout.panelHeight(
            contentHeight: contentHeight,
            fitting: visibleFrame,
            anchorFrame: anchorFrame,
            screenFrame: screenFrame,
            ceiling: ceiling
        )
        return GPULanternFloatingPanelLayout.frame(
            panelSize: CGSize(width: panelWidth, height: height),
            anchorFrame: anchorFrame,
            visibleFrame: visibleFrame,
            screenFrame: screenFrame
        )
    }

    /// Handles a transient status-item anchor probe while the panel is open.
    /// Once anchored on the current display, temporary `nil` or provisional
    /// rects are ignored so the panel never drifts or jumps to top-right.
    mutating func observeAnchorProbe(_ liveAnchor: CGRect?) {
        // Only adopt a first valid anchor if the session opened before the menu
        // bar attached a real window; once locked, preserve it for the session.
        guard anchorFrame == nil, let liveAnchor else { return }
        if GPULanternFloatingPanelLayout.isValidMenuBarAnchor(
            liveAnchor, screenFrame: screenFrame, visibleFrame: visibleFrame
        ) {
            anchorFrame = liveAnchor
        }
    }

    /// Reconciles an `NSApplication.didChangeScreenParametersNotification`.
    /// Returns `true` only when display geometry genuinely changed and the
    /// panel should be re-clamped.
    @discardableResult
    mutating func reconcileDisplayChange(
        liveScreenFrame: CGRect,
        liveVisibleFrame: CGRect,
        liveAnchor: CGRect?
    ) -> Bool {
        let nextSignature = GPULanternDisplaySignature(
            screenFrame: liveScreenFrame,
            visibleFrame: liveVisibleFrame
        )
        guard nextSignature != displaySignature else {
            // Spurious notification with identical screen geometry: keep locked anchor.
            return false
        }

        screenFrame = liveScreenFrame
        visibleFrame = liveVisibleFrame
        displaySignature = nextSignature

        if let liveAnchor,
           GPULanternFloatingPanelLayout.isValidMenuBarAnchor(
               liveAnchor, screenFrame: liveScreenFrame, visibleFrame: liveVisibleFrame
           ) {
            anchorFrame = liveAnchor
        } else if let previous = anchorFrame,
                  previous.midX >= liveScreenFrame.minX,
                  previous.midX <= liveScreenFrame.maxX {
            // Keep horizontal anchor alignment on the updated display if still in range,
            // re-snapped to the new menu bar strip.
            let snappedY = GPULanternFloatingPanelLayout.menuBarBottomY(
                anchorFrame: nil,
                visibleFrame: liveVisibleFrame,
                screenFrame: liveScreenFrame
            )
            anchorFrame = CGRect(
                x: previous.origin.x,
                y: snappedY,
                width: previous.width,
                height: max(previous.height, 24)
            )
        } else {
            // Previous anchor belonged to a disconnected or shifted display.
            anchorFrame = nil
        }

        return true
    }
}

// MARK: - Arrow-less Floating Panel AppKit Shell

/// Borderless non-activating `NSPanel` that replaces `NSPopover` so there is no
/// popover arrow and the panel's real top edge sits at 0 pt gap under the menu bar.
@MainActor
final class GPULanternFloatingPanel: NSPanel {
    var onCancel: (@MainActor () -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}

@MainActor
private final class GPULanternRoundedClipView: NSView {
    private let content: NSView
    private let scrim: NSView?

    init(content: NSView, cornerRadius: CGFloat, scrim: NSView? = nil) {
        self.content = content
        self.scrim = scrim
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.masksToBounds = true
        autoresizesSubviews = false
        translatesAutoresizingMaskIntoConstraints = true
        autoresizingMask = []
        if let scrim {
            scrim.translatesAutoresizingMaskIntoConstraints = true
            scrim.autoresizingMask = []
            addSubview(scrim)
        }
        content.translatesAutoresizingMaskIntoConstraints = true
        content.autoresizingMask = []
        addSubview(content)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        scrim?.frame = bounds
        content.frame = bounds
    }
}

/// Hit-testing-transparent tint layer placed between the glass material and the
/// SwiftUI content. It keeps the panel surface luminance stable regardless of
/// bright windows or wallpaper behind the translucent material, so text
/// contrast and legibility do not change as the backdrop changes.
@MainActor
private final class GPULanternSurfaceScrimView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Single outer surface authority for the floating panel:
/// - `.liquidGlass`: native macOS 26 `NSGlassEffectView` (single layer, no nested glass)
/// - `.frostedGlass`: native AppKit `NSVisualEffectView` (`.hudWindow`, `.behindWindow`)
/// - Reduce Transparency: opaque semantic `NSColor.windowBackgroundColor` with hairline stroke
///
/// Disables automatic subview resizing on every wrapper and overrides
/// `resize(withOldSuperviewSize:)` to pin to live `superview.bounds` so AppKit's
/// `NSNextStepFrame` can never stack a deferred height delta on top of `syncFrames(to:)`.
@MainActor
final class GPULanternPanelShellView: NSView {
    enum SurfaceMode: Equatable {
        case liquidGlass
        case frostedGlass
        case opaqueFallback
    }

    let surfaceMode: SurfaceMode
    private let content: NSView
    private let clip: GPULanternRoundedClipView
    private let backdropView: NSView?
    private let scrimView: GPULanternSurfaceScrimView?
    private let cornerRadius: CGFloat

    init(
        content: NSView,
        cornerRadius: CGFloat = GPULanternPresentation.floatingPanelCornerRadius,
        material: PanelMaterialStyle,
        reduceTransparency: Bool,
        appearance: NSAppearance?
    ) {
        self.content = content
        self.cornerRadius = cornerRadius

        let mode: SurfaceMode
        let backdrop: NSView?
        let scrim: GPULanternSurfaceScrimView?
        if reduceTransparency {
            mode = .opaqueFallback
            backdrop = nil
            scrim = nil
        } else if material == .liquidGlass, #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.cornerRadius = cornerRadius
            mode = .liquidGlass
            backdrop = glass
            scrim = GPULanternSurfaceScrimView()
        } else {
            let effect = NSVisualEffectView()
            effect.material = .hudWindow
            effect.blendingMode = .behindWindow
            effect.state = .active
            effect.wantsLayer = true
            effect.layer?.cornerRadius = cornerRadius
            effect.layer?.masksToBounds = true
            mode = .frostedGlass
            backdrop = effect
            scrim = GPULanternSurfaceScrimView()
        }
        self.surfaceMode = mode
        self.backdropView = backdrop
        self.scrimView = scrim
        self.clip = GPULanternRoundedClipView(
            content: content,
            cornerRadius: cornerRadius,
            scrim: scrim
        )

        super.init(frame: .zero)
        if let appearance { self.appearance = appearance }
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        configureScrim()

        switch surfaceMode {
        case .liquidGlass:
            if #available(macOS 26.0, *), let glass = backdropView as? NSGlassEffectView {
                addSubview(glass)
                glass.contentView = clip
            }
        case .frostedGlass:
            layer?.masksToBounds = true
            if let effect = backdropView as? NSVisualEffectView {
                addSubview(effect)
                effect.addSubview(clip)
            }
            updateBorderStroke()
        case .opaqueFallback:
            layer?.masksToBounds = true
            addSubview(clip)
            updateOpaqueSurface()
        }

        // Disable automatic resizing everywhere after parenting.
        autoresizesSubviews = false
        backdropView?.autoresizesSubviews = false
        backdropView?.translatesAutoresizingMaskIntoConstraints = true
        backdropView?.autoresizingMask = []
        clip.autoresizesSubviews = false
        clip.translatesAutoresizingMaskIntoConstraints = true
        clip.autoresizingMask = []
        content.translatesAutoresizingMaskIntoConstraints = true
        content.autoresizingMask = []
    }

    required init?(coder: NSCoder) { nil }

    override func resize(withOldSuperviewSize oldSize: NSSize) {
        if let superview, frame != superview.bounds {
            frame = superview.bounds
        }
        pinChildren(to: bounds)
    }

    func syncFrames(to size: NSSize) {
        let rect: NSRect
        if let superview {
            rect = superview.bounds
            if frame != rect { frame = rect }
        } else {
            rect = NSRect(origin: .zero, size: size)
            frame = rect
        }
        pinChildren(to: rect)
    }

    override func layout() {
        if let superview, frame != superview.bounds {
            frame = superview.bounds
        }
        super.layout()
        pinChildren(to: bounds)
    }

    private func pinChildren(to rect: NSRect) {
        backdropView?.frame = rect
        clip.frame = rect
        content.frame = rect
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        configureScrim()
        switch surfaceMode {
        case .opaqueFallback:
            updateOpaqueSurface()
        case .frostedGlass:
            updateBorderStroke()
        case .liquidGlass:
            break
        }
    }

    static func surfaceScrimAlpha(for mode: SurfaceMode, isDark: Bool) -> CGFloat {
        switch mode {
        case .liquidGlass:
            return isDark ? 0.32 : 0.42
        case .frostedGlass:
            return isDark ? 0.22 : 0.28
        case .opaqueFallback:
            return 0
        }
    }

    var surfaceScrimAlpha: CGFloat {
        guard let color = scrimView?.layer?.backgroundColor,
              let alpha = NSColor(cgColor: color)?.alphaComponent
        else { return 0 }
        return alpha
    }

    private var isDarkAppearance: Bool {
        effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    private func configureScrim() {
        guard let scrimView else { return }
        scrimView.wantsLayer = true
        let alpha = Self.surfaceScrimAlpha(for: surfaceMode, isDark: isDarkAppearance)
        let tint: NSColor = isDarkAppearance ? .black : .white
        scrimView.layer?.backgroundColor = tint.withAlphaComponent(alpha).cgColor
    }

    private func updateOpaqueSurface() {
        guard let layer else { return }
        layer.backgroundColor = NSColor.windowBackgroundColor.cgColor
        updateBorderStroke()
    }

    private func updateBorderStroke() {
        guard let layer else { return }
        layer.borderColor = NSColor.separatorColor.withAlphaComponent(0.6).cgColor
        layer.borderWidth = 1 / max(window?.backingScaleFactor ?? 2, 1)
    }
}

/// Closes the floating panel on outside clicks and app deactivation while leaving
/// clicks inside the panel or on the status item button untouched.
@MainActor
final class GPULanternPanelDismissalMonitor {
    typealias AnchorFrameProvider = @MainActor () -> CGRect?

    private var localMonitor: Any?
    private var globalMonitor: Any?
    private var resignObserver: (any NSObjectProtocol)?
    private var dismissAction: (@MainActor () -> Void)?
    private var generation: UInt64 = 0

    init() {}

    func start(
        panel: NSPanel,
        anchorFrameProvider: @escaping AnchorFrameProvider,
        onDismiss: @escaping @MainActor () -> Void
    ) {
        stop()
        let currentGeneration = generation
        dismissAction = onDismiss

        let isOwnedClick: @MainActor (CGPoint) -> Bool = {
            guard panel.isVisible else { return true }
            if panel.frame.contains($0) { return true }
            if let anchor = anchorFrameProvider(), anchor.contains($0) { return true }
            return false
        }

        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self, weak panel] event in
            guard let self, panel?.isVisible == true, self.generation == currentGeneration else { return event }
            guard !isOwnedClick(NSEvent.mouseLocation) else { return event }
            self.dismissAction?()
            return event
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.generation == currentGeneration else { return }
                guard !isOwnedClick(NSEvent.mouseLocation) else { return }
                self.dismissAction?()
            }
        }
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: NSApp, queue: nil
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.generation == currentGeneration else { return }
                self.dismissAction?()
            }
        }
    }

    func stop() {
        generation &+= 1
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        localMonitor = nil
        globalMonitor = nil
        resignObserver = nil
        dismissAction = nil
    }

    isolated deinit { stop() }
}
