import SwiftUI

/// The content boundary used by every expanded widget, independent of its face style.
enum IslandWidgetMetrics {
  static let inset: CGFloat = 8
  static let height: CGFloat = 112
  static let contentHeight: CGFloat = height - 2 * inset
}

private struct IslandWidgetBackgroundKey: EnvironmentKey {
  static let defaultValue: IslandBackground = .black
}
extension EnvironmentValues {
  var islandWidgetBackground: IslandBackground {
    get { self[IslandWidgetBackgroundKey.self] }
    set { self[IslandWidgetBackgroundKey.self] = newValue }
  }
}

private struct IslandWidgetSurface: ViewModifier {
  @Environment(\.islandWidgetBackground) private var appearance
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  let opaqueFill: Color
  func body(content: Content) -> some View {
    content.background(appearance == .black || reduceTransparency ? opaqueFill : Color.white.opacity(0.035),
                       in: RoundedRectangle(cornerRadius: 12))
  }
}
extension View {
  func islandWidgetSurface(_ opaqueFill: Color = Color(white: 0.025)) -> some View {
    modifier(IslandWidgetSurface(opaqueFill: opaqueFill))
  }
}
