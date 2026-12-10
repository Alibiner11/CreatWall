import AppKit
import SwiftUI
import QuartzCore

// Layout happens only at transition boundaries. Paths and opacity are sampled once,
// then rendered by Core Animation without a main-thread timer or SwiftUI updates.
@MainActor private final class IslandContentContainer: NSView {
  var active = false
  override func hitTest(_ point: NSPoint) -> NSView? {
    active ? super.hitTest(point) : nil
  }
}

@MainActor private final class IslandBackdropView: NSVisualEffectView {
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
@available(macOS 26.0, *) @MainActor private final class IslandGlassView: NSGlassEffectView {
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
@MainActor final class IslandSurface: NSView {
  override var isFlipped: Bool { true }
  private let maskLayer = CAShapeLayer()
  private let gradient = CAGradientLayer()
  private let backdrop = IslandBackdropView()
  private let tint = IslandContentContainer()
  private var glassBackdrop: NSView?
  private let compact = IslandContentContainer()
  private let expanded = IslandContentContainer()
  private weak var controller: IslandController?
  private var tracking: NSTrackingArea?
  private var completion: DispatchWorkItem?
  private var transitionGeneration = 0
  private var motion: (start: CGRect, end: CGRect, shape: CGFloat, time: CFTimeInterval, duration: Double, expanded: Bool, expanding: Bool, closing: Bool, floating: CGFloat, targetFloating: CGFloat, dock: CGSize, targetDock: CGSize, compactScale: CGFloat, targetCompactScale: CGFloat)?
  private var settledFrame = CGRect.zero
  private var settledShape: CGFloat = 0
  private var settledFloating: CGFloat = 0
  private var settledDock: CGSize = .zero
  private var settledCompactScale: CGFloat = 1
  private var settledTab: Int?

  init(controller: IslandController) {
    super.init(frame: .zero)
    self.controller = controller
    wantsLayer = true
    layer!.backgroundColor = NSColor.black.cgColor
    layer!.mask = maskLayer
    gradient.colors = [NSColor.black.cgColor, NSColor.black.cgColor, NSColor.black.cgColor]
    gradient.locations = [0, 0.5, 1]
    layer!.addSublayer(gradient)
    backdrop.material = .hudWindow
    backdrop.blendingMode = .behindWindow
    backdrop.state = .active
    backdrop.appearance = NSAppearance(named: .darkAqua)
    backdrop.autoresizingMask = [.width, .height]
    addSubview(backdrop)
    if #available(macOS 26.0, *) {
      let glass = IslandGlassView()
      glass.style = .regular; glass.cornerRadius = 0
      glass.tintColor = NSColor.black.withAlphaComponent(0.65)
      glass.appearance = NSAppearance(named: .darkAqua)
      glass.autoresizingMask = [.width, .height]
      glassBackdrop = glass
      addSubview(glass)
    }
    tint.wantsLayer = true
    tint.autoresizingMask = [.width, .height]
    tint.layer!.addSublayer(gradient)
    addSubview(tint)
    for (container, content) in [(compact, false), (expanded, true)] {
      container.wantsLayer = true
      let host = NSHostingView(rootView: IslandHost(controller: controller, nativeExpanded: content).appLanguage())
      host.sizingOptions = []
      // The compact host is laid out in fixed logical bounds below. AppKit's
      // deferred autoresize would also stretch it during the parent's scale animation.
      host.autoresizingMask = content ? [.width, .height] : []
      container.addSubview(host)
      addSubview(container)
    }
    compact.identifier = .init("CreatWall.Island.CompactContent")
  }
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let tracking { removeTrackingArea(tracking) }
    let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
    addTrackingArea(area)
    tracking = area
  }
  override func mouseEntered(with event: NSEvent) { controller?.synchronizePointer() }
  override func mouseExited(with event: NSEvent) { controller?.synchronizePointer() }
  func containsScreenPoint(_ point: NSPoint) -> Bool {
    guard let window else { return false }
    let local = convert(window.convertPoint(fromScreen: point), from: nil)
    // A closing envelope must not act as a large hover-to-reopen target.
    if let controller, controller.mode == .compact, settledFrame.width > 0 {
      return path(size: settledFrame.size, shape: 0, floating: pose(at: CACurrentMediaTime()).floating,
        dock: .zero, compactScale: settledCompactScale,
        topOffset: window.frame.maxY - settledFrame.maxY, geometry: IslandGeometry(screen: controller.screen, form: controller.form)).contains(local)
    }
    return (maskLayer.presentation()?.path ?? maskLayer.path)?.contains(local) == true
  }
  override func hitTest(_ point: NSPoint) -> NSView? {
    let local = convert(point, from: superview)
    let path = maskLayer.presentation()?.path ?? maskLayer.path
    guard path?.contains(local) == true else { return nil }
    return super.hitTest(point)
  }
  func updateAppearance() {
    let background = controller?.model.store.data.settings.effectiveIslandBackground ?? .black
    let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    let opaque = background == .black || reduceTransparency
    layer!.backgroundColor = opaque ? NSColor.black.cgColor : NSColor.clear.cgColor
    backdrop.frame = bounds; glassBackdrop?.frame = bounds; tint.frame = bounds
    backdrop.isHidden = opaque || (background == .liquid && glassBackdrop != nil)
    glassBackdrop?.isHidden = opaque || background != .liquid
    gradient.isHidden = opaque
    if background == .simulated {
      // Keep the upper half black, then reveal the backdrop gradually near the bottom.
      // A monotonic black tint avoids the former white-black-white horizontal band.
      gradient.startPoint = CGPoint(x: 0.5, y: 1)
      gradient.endPoint = CGPoint(x: 0.5, y: 0)
      gradient.locations = [0, 0.55, 0.72, 0.88, 1]
      gradient.colors = [1.0, 1.0, 0.95, 0.82, 0.50].map {
        NSColor.black.withAlphaComponent($0).cgColor
      }
    } else {
      gradient.startPoint = CGPoint(x: 0.5, y: 0)
      gradient.endPoint = CGPoint(x: 0.5, y: 1)
      gradient.locations = [0, 0.5, 1]
      gradient.colors = [NSColor.black.withAlphaComponent(0.75).cgColor, NSColor.black.withAlphaComponent(0.4).cgColor, NSColor.black.withAlphaComponent(0.2).cgColor]
    }
    if motion == nil, settledFrame.width > 0, let controller {
      let current = path(size: settledFrame.size, shape: settledShape, floating: settledFloating, dock: settledDock,
        compactScale: settledCompactScale,
        topOffset: (window?.frame.maxY ?? settledFrame.maxY) - settledFrame.maxY, geometry: IslandGeometry(screen: controller.screen, form: controller.form))
      CATransaction.begin(); CATransaction.setDisableActions(true)
      maskLayer.path = current
      CATransaction.commit()
    }
  }

  private func pose(at now: CFTimeInterval) -> (frame: CGRect, shape: CGFloat, floating: CGFloat, dock: CGSize, compactScale: CGFloat) {
    guard let m = motion else { return (settledFrame, settledShape, settledFloating, settledDock, settledCompactScale) }
    let t = CGFloat(min(1, (now - m.time) / m.duration))
    let p = IslandMotion.progress(t, expanding: m.expanding, closing: m.closing)
    let width = m.start.width + (m.end.width - m.start.width) * p
    let height = m.start.height + (m.end.height - m.start.height) * p
    let top = m.start.maxY + (m.end.maxY - m.start.maxY) * p
    let center = m.start.midX + (m.end.midX - m.start.midX) * p
    let rect = CGRect(x: center - width / 2, y: top - height, width: width, height: height)
    return (rect, max(0, min(1, m.shape + ((m.expanded ? 1 : 0) - m.shape) * p)),
      m.floating + (m.targetFloating - m.floating) * p,
      CGSize(width: m.dock.width + (m.targetDock.width - m.dock.width) * p,
             height: m.dock.height + (m.targetDock.height - m.dock.height) * p),
      m.compactScale + (m.targetCompactScale - m.compactScale) * p)
  }
  private func path(size: CGSize, shape: CGFloat, floating: CGFloat, dock: CGSize, compactScale: CGFloat,
                    topOffset: CGFloat = 0, geometry: IslandGeometry) -> CGPath {
    let compactRadius = (14 + (geometry.compactHeight / 2 - 14) * floating) * compactScale
    let shoulder = geometry.compactShoulder * compactScale * (1 - shape) + (geometry.compactShoulder + 4) * shape
    let p = IslandShape(floating: floating, shoulder: shoulder,
      cornerRadius: compactRadius + (20 - compactRadius) * shape,
      dockWidth: dock.width, dockHeight: dock.height,
      dockGap: IslandStripLayout.dockGap * dock.height / IslandStripLayout.dockHeight)
      .path(in: CGRect(origin: .zero, size: size)).cgPath
    var transform = CGAffineTransform(translationX: (bounds.width - size.width) / 2, y: topOffset)
    return p.copy(using: &transform)!
  }
  private func animate(_ layer: CALayer, key: String, values: [Any], duration: Double) {
    let animation = CAKeyframeAnimation(keyPath: key)
    animation.values = values
    animation.duration = duration
    animation.calculationMode = .linear
    layer.add(animation, forKey: key)
  }
  func transition(to target: CGRect, controller: IslandController, animated: Bool) {
    let now = CACurrentMediaTime()
    let (sampledFrame, shape, floating, currentDock, sampledScale) = pose(at: now)
    let currentCompactScale = compact.layer?.presentation()?.affineTransform().a ?? sampledScale
    let targetFloating: CGFloat = controller.form == .floating ? 1 : 0
    let changingForm = abs(targetFloating - floating) > 0.001
    let isExpanded = controller.mode == .expanded
    let opening = isExpanded && shape < 0.999
    let closing = !isExpanded && shape > 0
    let switchingPage = isExpanded && settledTab != controller.selectedTab
    let duration = opening ? 0.44 : closing ? 0.30 : changingForm ? 0.32
      : switchingPage ? IslandMotion.pageDuration : 0.18
    let reveal = CGFloat(expanded.layer?.presentation()?.opacity ?? expanded.layer!.opacity)
    let compactAlpha = CGFloat(compact.layer?.presentation()?.opacity ?? compact.layer!.opacity)
    completion?.cancel()
    transitionGeneration += 1
    let generation = transitionGeneration
    let geometry = IslandGeometry(screen: controller.screen, form: controller.form)
    let targetCompactScale = !isExpanded && controller.hovered ? IslandMotion.compactHoverScale : 1
    let current: CGRect
    if !isExpanded, shape == 0, !changingForm, sampledFrame.width > 0 {
      // On a compact hover reversal, both shell and content must resume from
      // the same presented scale, rather than from two different frame times.
      let width = geometry.compactWidth * currentCompactScale
      let height = geometry.compactHeight * currentCompactScale
      current = CGRect(x: sampledFrame.midX - width / 2, y: sampledFrame.maxY - height, width: width, height: height)
    } else {
      current = sampledFrame
    }
    let layout = IslandStripLayout(widgets: controller.model.store.data.settings.widgets, viewportWidth: controller.expandedWidth,
      dateStyle: controller.model.store.data.settings.dateCardStyle ?? .flip,
      edgeInset: controller.form == .floating ? 16 : IslandStripLayout.inset)
    let targetDock = isExpanded && controller.selectedTab == 0 && layout.overflows
      ? CGSize(width: layout.dockWidth, height: IslandStripLayout.dockHeight) : .zero
    let run = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && current.width > 0
    controller.panel.hasShadow = !run && isExpanded
    // Reserve spring overshoot once; the native window remains stationary during motion.
    let margin = opening ? 1.025 : 1
    let envelope = run ? CGSize(width: max(current.width, target.width) * margin,
                                height: max(current.height, target.height) * margin + abs(current.maxY - target.maxY)) : target.size
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    // target already contains the physical top overlap. Reapplying it here
    // grows the native frame again on every settling pass.
    let top = run ? max(current.maxY, target.maxY) : target.maxY
    controller.panel.setFrame(CGRect(x: controller.screen.frame.midX - envelope.width / 2,
      y: top - envelope.height, width: envelope.width, height: envelope.height), display: false)
    let contentTop = top - target.maxY
    let compactSize = CGSize(width: geometry.compactWidth * targetCompactScale,
      height: geometry.compactHeight * targetCompactScale)
    compact.frame = CGRect(x: (bounds.width - compactSize.width) / 2, y: contentTop,
      width: compactSize.width, height: compactSize.height)
    // Native bounds keep the content at its baseline while the frame scales its
    // drawing and hit coordinates together around the top-center.
    compact.bounds = CGRect(x: 0, y: 0, width: geometry.compactWidth, height: geometry.compactHeight)
    expanded.frame = CGRect(x: (envelope.width - controller.expandedWidth) / 2, y: contentTop,
                            width: controller.expandedWidth, height: controller.contentHeight)
    for container in [compact, expanded] {
      container.subviews.first?.frame = container.bounds
    }
    gradient.frame = bounds
    updateAppearance()
    gradient.opacity = isExpanded ? 1 : 0
    compact.active = !isExpanded
    expanded.active = isExpanded
    let targetShape: CGFloat = isExpanded ? 1 : 0
    let endPath = path(size: target.size, shape: targetShape, floating: targetFloating, dock: targetDock,
      compactScale: targetCompactScale,
      topOffset: contentTop, geometry: geometry)
    maskLayer.path = endPath
    expanded.layer!.opacity = isExpanded ? 1 : 0
    compact.layer!.opacity = isExpanded ? 0 : 1
    if run {
      var translations: [CGFloat] = []
      var compactTransforms: [NSValue] = []
      var paths: [CGPath] = [], reveals: [CGFloat] = [], compacts: [CGFloat] = []
      for i in 0...80 {
        let t = CGFloat(i) / 80
        let p = IslandMotion.progress(t, expanding: opening, closing: closing)
        let size = CGSize(width: current.width + (target.width - current.width) * p,
                          height: current.height + (target.height - current.height) * p)
        let s = max(0, min(1, shape + (targetShape - shape) * p))
        let frameTop = current.maxY + (target.maxY - current.maxY) * p
        let f = floating + (targetFloating - floating) * p
        let dock = CGSize(width: currentDock.width + (targetDock.width - currentDock.width) * p,
                          height: currentDock.height + (targetDock.height - currentDock.height) * p)
        let compactScale = currentCompactScale + (targetCompactScale - currentCompactScale) * p
        paths.append(path(size: size, shape: s, floating: f, dock: dock, compactScale: compactScale,
          topOffset: top - frameTop, geometry: geometry))
        let translation = target.maxY - frameTop
        translations.append(translation)
        let transform = CGAffineTransform(a: compactScale, b: 0, c: 0, d: compactScale,
          tx: (compactSize.width - geometry.compactWidth * compactScale) / 2, ty: translation)
        compactTransforms.append(NSValue(caTransform3D: CATransform3DMakeAffineTransform(transform)))
        reveals.append(IslandMotion.reveal(t, from: reveal, expanded: isExpanded))
        // Crossfade independently of geometry so interrupted transitions stay continuous.
        let fade = t * t * (3 - 2 * t)
        compacts.append(compactAlpha + ((isExpanded ? 0 : 1) - compactAlpha) * fade)
      }
      animate(maskLayer, key: "path", values: paths, duration: duration)
      animate(expanded.layer!, key: "opacity", values: reveals, duration: duration)
      animate(compact.layer!, key: "opacity", values: compacts, duration: duration)
      animate(gradient, key: "opacity", values: reveals, duration: duration)
      animate(compact.layer!, key: "transform", values: compactTransforms, duration: duration)
      animate(expanded.layer!, key: "transform.translation.y", values: translations, duration: duration)
      // Native layout and path preparation can take longer than a frame.
      // Start the model clock with the CA animations, not before that work.
      motion = (current, target, shape, CACurrentMediaTime(), duration, isExpanded, opening, closing, floating, targetFloating,
        currentDock, targetDock, currentCompactScale, targetCompactScale)
    } else {
      [maskLayer, gradient, expanded.layer!, compact.layer!].forEach { $0.removeAllAnimations() }
      motion = nil
    }
    settledFrame = target
    settledShape = targetShape
    settledFloating = targetFloating
    settledDock = targetDock
    settledCompactScale = targetCompactScale
    settledTab = controller.selectedTab
    CATransaction.commit()
    if run {
      let work = DispatchWorkItem { [weak self, weak controller] in
        guard let self, let controller, self.transitionGeneration == generation else { return }
        self.motion = nil
        self.transition(to: target, controller: controller, animated: false)
        controller.synchronizePointer()
      }
      completion = work
      DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }
  }
  func stop() { transitionGeneration += 1; completion?.cancel(); completion = nil; motion = nil }
}
