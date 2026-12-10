import Foundation

/// Continuous positions shared by navigation, wheel stepping and visibility.
struct IslandStripLayout {
  static let inset: CGFloat = 28
  static let spacing: CGFloat = 10
  static let topInset: CGFloat = 5
  // The expanded shell's vertical edge is 16pt inside the native window.
  static let bottomInset: CGFloat = inset - 16
  static let viewportHeight: CGFloat = 112 + topInset + bottomInset
  static let dockTopInset: CGFloat = 5
  static let dockBottomInset: CGFloat = 5
  static let dockHeight: CGFloat = 16 + dockTopInset + dockBottomInset
  static let dockGap: CGFloat = 4
  let widgets: [Widget]
  let viewportWidth: CGFloat
  let dateStyle: DateCardStyle
  var edgeInset: CGFloat = Self.inset
  var frames: [CGRect] {
    var x = edgeInset
    return widgets.map { widget in
      let width = widget.islandWidth(for: dateStyle)
      defer { x += width + Self.spacing }
      return CGRect(x: x, y: 0, width: width, height: 112)
    }
  }
  var naturalWidth: CGFloat { (frames.last?.maxX ?? edgeInset) + edgeInset }
  var contentWidth: CGFloat { max(viewportWidth, naturalWidth) }
  var overflows: Bool { naturalWidth > viewportWidth + 0.5 }
  var contentHeight: CGFloat { Self.viewportHeight + (overflows ? Self.dockGap + Self.dockHeight : 0) }
  var dockWidth: CGFloat { overflows ? min(CGFloat(widgets.count * 21 + 3), viewportWidth - 2 * edgeInset) : 0 }
  func visibleWidgets(offset: CGFloat) -> Set<Widget> {
    let viewport = CGRect(x: max(0, offset) + edgeInset, y: 0,
                          width: max(1, viewportWidth - 2 * edgeInset), height: 112)
    return Set(zip(widgets, frames).compactMap { widget, frame in frame.intersects(viewport) ? widget : nil })
  }
  func offset(centeredOn widget: Widget) -> CGFloat {
    guard let index = widgets.firstIndex(of: widget) else { return 0 }
    return max(0, min(contentWidth - viewportWidth, frames[index].midX - viewportWidth / 2))
  }
  func neighbor(offset: CGFloat, direction: Int) -> Widget? {
    guard !widgets.isEmpty else { return nil }
    let offsets = widgets.map { self.offset(centeredOn: $0) }
    if direction > 0 {
      return zip(widgets, offsets).first(where: { $0.1 > offset + 1 })?.0
    }
    return Array(zip(widgets, offsets)).last(where: { $0.1 < offset - 1 })?.0
  }
}
