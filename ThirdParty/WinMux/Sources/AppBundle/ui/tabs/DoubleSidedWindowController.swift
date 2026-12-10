import AppKit
import QuartzCore

/// Animates snapshots because another app's window cannot host our Core Animation layers.
@MainActor
final class DoubleSidedWindowController {
    static let shared = DoubleSidedWindowController()
    private var animationPanel: NSPanel?
    private weak var animationGroup: TilingContainer?
    private let backdropPadding: CGFloat = 64

    var isAnimating: Bool { animationPanel != nil }

    func isAnimating(in group: TilingContainer) -> Bool { animationGroup === group }

    func flip(_ window: Window) {
        guard !isAnimating, TrayMenuModel.shared.isEnabled,
              let group = window.nearestWindowTabGroup,
              group.usesDoubleSidedWindows,
              group.tabActiveWindow === window,
              let other = group.children.compactMap({ $0 as? Window }).first(where: { $0 !== window }),
              let rect = window.lastAppliedLayoutPhysicalRect
        else { return }
        let canAnimate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && CGPreflightScreenCaptureAccess()
        let front = canAnimate ? snapshot(window.windowId) : nil
        let back = canAnimate ? snapshot(other.windowId) : nil
        let backdropRect = CGRect(origin: rect.topLeftCorner, size: rect.size).insetBy(dx: -backdropPadding, dy: -backdropPadding)
        if let front, let back,
           let anchor = backdropAnchor(window: window, other: other, slot: rect, region: backdropRect, group: group),
           let background = CGWindowListCreateImage(backdropRect, .optionOnScreenBelowWindow, anchor, [.nominalResolution]) {
            let strip = WindowTabStripPanelController.shared.stripPanels[ObjectIdentifier(group)]
            let railFrame = strip.flatMap { $0.isVisible ? $0.frame : nil }
            animate(front: front, back: back, background: background, rect: rect, railFrame: railFrame, group: group)
        }
        focusWindowFromTabStrip(other.windowId, fallbackWorkspace: focus.workspace.name)
    }

    private func backdropAnchor(window: Window, other: Window, slot: Rect, region: CGRect, group: TilingContainer) -> UInt32? {
        guard let windows = windowTabChromeWindows() else { return nil }
        guard let order = windowTabChromeWindowOrder(windows).values.first(where: { $0.contains(Int(window.windowId)) }),
              let front = order.firstIndex(of: Int(window.windowId)) else { return nil }
        let frames = windowTabChromeWindowFrames(windows)
        let otherFrame = frames[other.windowId]
        let handoffNumber = WindowTabHandoffBackdropController.shared.windowNumber(for: group)
        var excludedFaces: Set<Int> = []
        if let handoffNumber, order.contains(handoffNumber) { excludedFaces.insert(handoffNumber) }
        if otherFrame.map({ tabContentFramesMatch($0, slot) }) == true {
            excludedFaces.insert(Int(other.windowId))
        }
        guard !excludedFaces.isEmpty else { return window.windowId }
        let cutoffs = order.indices.filter { excludedFaces.contains(order[$0]) }
        guard cutoffs.count == excludedFaces.count, let first = cutoffs.first, let back = cutoffs.last, front < first else { return nil }
        let panelController = WindowTabStripPanelController.shared
        let groupId = ObjectIdentifier(group)
        let rail = panelController.stripPanels[groupId]
        let railIds = rail?.isVisible == true
            ? Set([rail?.windowNumber, panelController.visualPanels[groupId]?.windowNumber].compactMap { $0 })
            : []
        // The rail is already masked out of the background. An unrelated window in the padded
        // area would be lost if the capture cutoff moved past it, so use the native flip alone.
        guard !tabStandbyHasInterposer(order[(front + 1) ..< back], windows: windows, standby: other,
                                     standbyFrame: otherFrame ?? slot, region: region, ignoring: railIds.union(excludedFaces)) else { return nil }
        return UInt32(exactly: order[back])
    }

    private func snapshot(_ id: UInt32) -> CGImage? {
        guard let image = captureWindowTabSurface(id, resolution: .nominalResolution) else { return nil }
        // Nominal resolution is one pixel per point. Trim the native one-point outline
        // so it does not become a bright edge when the snapshot rotates.
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        guard image.width > 2, image.height > 2 else { return image }
        return image.cropping(to: bounds.insetBy(dx: 1, dy: 1))
    }

    private func animate(front: CGImage, back: CGImage, background: CGImage, rect: Rect, railFrame: CGRect?, group: TilingContainer) {
        let frame = CGRect(x: rect.topLeftX, y: mainMonitor.height - rect.topLeftY - rect.height,
                           width: rect.width, height: rect.height)
            .insetBy(dx: -backdropPadding, dy: -backdropPadding)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.animationBehavior = .none
        panel.ignoresMouseEvents = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let view = NSView(frame: CGRect(origin: .zero, size: frame.size))
        view.wantsLayer = true
        let root = CALayer()
        let backdrop = CALayer()
        backdrop.frame = view.bounds
        backdrop.contents = background
        backdrop.contentsGravity = .resize
        if let railFrame, let path = doubleSidedBackdropMaskPath(panelFrame: panel.frame, railFrame: railFrame) {
            // Keep the live rail visible while the backdrop covers the original native faces.
            let mask = CAShapeLayer()
            mask.frame = view.bounds
            mask.path = path
            mask.fillRule = .evenOdd
            mask.contentsScale = panel.backingScaleFactor
            backdrop.mask = mask
        }
        root.addSublayer(backdrop)
        view.layer = root
        panel.contentView = view
        var perspective = CATransform3DIdentity
        perspective.m34 = -1 / max(rect.width * 2, 1000)
        root.sublayerTransform = perspective
        let duration = 0.48
        for (image, start, end) in [(front, 0.0, Double.pi), (back, -Double.pi, 0.0)] {
            let face = CALayer()
            face.frame = view.bounds.insetBy(dx: backdropPadding, dy: backdropPadding)
            face.contents = image
            face.contentsGravity = .resize
            face.isDoubleSided = false
            face.allowsEdgeAntialiasing = true
            root.addSublayer(face)
            face.transform = CATransform3DMakeRotation(CGFloat(end), 0, 1, 0)
            let rotation = CABasicAnimation(keyPath: "transform.rotation.y")
            rotation.fromValue = start
            rotation.toValue = end
            rotation.duration = duration
            rotation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            face.add(rotation, forKey: "flip")
        }
        animationPanel = panel
        animationGroup = group
        CATransaction.commit()
        panel.orderFrontRegardless()
        Task { @MainActor [weak group] in
            try? await Task.sleep(for: .seconds(duration))
            panel.orderOut(nil)
            if animationPanel === panel {
                animationPanel = nil
                animationGroup = nil
                if group?.showsWindowTabs == true, group?.nodeWorkspace?.isVisible == true {
                    scheduleRefreshSession(.onTabSwitched)
                }
            }
        }
    }
}

func doubleSidedBackdropMaskPath(panelFrame: CGRect, railFrame: CGRect) -> CGPath? {
    let cutout = panelFrame.intersection(railFrame)
    guard !cutout.isEmpty else { return nil }
    let path = CGMutablePath()
    path.addRect(CGRect(origin: .zero, size: panelFrame.size))
    path.addRect(cutout.offsetBy(dx: -panelFrame.minX, dy: -panelFrame.minY))
    return path
}
