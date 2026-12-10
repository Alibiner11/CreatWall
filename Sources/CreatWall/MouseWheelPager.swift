import AppKit
import SwiftUI

struct MouseWheelPager: NSViewRepresentable {
  enum Mode { case components, launcher }
  var enabled = true
  var mode: Mode = .components
  let step: (Int) -> Void
  static func direction(for event: NSEvent, mode: Mode = .components) -> Int? {
    guard event.momentumPhase == [] else { return nil }
    let horizontal = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
    guard mode == .launcher || !horizontal else { return nil }
    let delta = horizontal ? event.scrollingDeltaX : event.scrollingDeltaY
    return delta == 0 ? nil : delta < 0 ? 1 : -1
  }
  final class Surface: NSView {
    var enabled = true
    var mode: Mode = .components
    var step: ((Int) -> Void)?
    private var monitor: Any?
    private var lastStep = -Double.infinity
    private var lastGestureEvent = -Double.infinity
    private var gestureDelta: CGFloat = 0
    private var gestureStepped = false
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      stop()
      guard window != nil else { return }
      monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
        guard let self, let window = self.window, event.window === window else { return event }
        return self.consume(event, at: event.locationInWindow) ? nil : event
      }
    }
    func consume(_ event: NSEvent, at location: NSPoint) -> Bool {
      guard enabled, let scroll = enclosingScrollView, let direction = MouseWheelPager.direction(for: event, mode: mode),
        scroll.visibleRect.contains(scroll.convert(location, from: nil)),
        let root = window?.contentView else { return false }
      // Only the active strip under the pointer handles a wheel; overflowing inner editors keep it.
      var hit = root.hitTest(root.convert(location, from: nil))
      var reachedPager = false
      while let view = hit {
        if view === scroll { reachedPager = true; break }
        if let inner = view as? NSScrollView,
          (inner.documentView?.bounds.height ?? 0) > inner.contentView.bounds.height + 1 { return false }
        hit = view.superview
      }
      guard reachedPager else { return false }
      if mode == .launcher && event.hasPreciseScrollingDeltas {
        if event.phase.contains(.began) || event.timestamp - lastGestureEvent > 0.25 {
          gestureDelta = 0
          gestureStepped = false
        }
        lastGestureEvent = event.timestamp
        guard !gestureStepped else { return true }
        gestureDelta += abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
          ? event.scrollingDeltaX : event.scrollingDeltaY
        guard abs(gestureDelta) >= 30 else { return true }
        gestureStepped = true
        step?(gestureDelta < 0 ? 1 : -1)
        return true
      }
      if event.timestamp - lastStep >= 0.18 {
        lastStep = event.timestamp
        step?(direction)
      }
      return true
    }
    func stop() {
      if let monitor { NSEvent.removeMonitor(monitor) }
      monitor = nil
    }
    deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
  }
  func makeNSView(context: Context) -> Surface {
    let view = Surface()
    view.enabled = enabled
    view.mode = mode
    view.step = step
    return view
  }
  func updateNSView(_ view: Surface, context: Context) { view.step = step; view.enabled = enabled; view.mode = mode }
  static func dismantleNSView(_ view: Surface, coordinator: ()) { view.stop() }
}
