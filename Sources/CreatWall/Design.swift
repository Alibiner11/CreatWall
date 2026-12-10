import AppKit
import SwiftUI

enum Style {
  static var sidebarWidth: CGFloat { Localization.language.hasPrefix("zh") ? 154 : 214 }
  static let blue = Color(red: 0.30, green: 0.48, blue: 0.94)
  static let background = Color.white
  static let card = Color(nsColor: NSColor(name: nil) { appearance in
    appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
      ? NSColor(white: 0.12, alpha: 1) : NSColor(calibratedRed: 0.955, green: 0.955, blue: 0.965, alpha: 1)
  })
  static let line = Color(white: 0.77)
  static func color(_ p: Page) -> Color {
    switch p {
    case .home: Color(red: 0.40, green: 0.57, blue: 0.96)
    case .weather: Color(red: 0.46, green: 0.70, blue: 0.64)
    case .launcher, .system: Color(red: 0.40, green: 0.69, blue: 0.76)
    case .files: Color(red: 0.69, green: 0.60, blue: 0.40)
    case .notes: Color(red: 0.82, green: 0.69, blue: 0.32)
    case .translate, .shortcuts: Color(red: 0.59, green: 0.47, blue: 0.88)
    case .todos: Color(red: 0.91, green: 0.65, blue: 0.33)
    case .focus: Color(red: 0.92, green: 0.48, blue: 0.45)
    case .notifications: Color(red: 0.78, green: 0.66, blue: 0.34)
    case .windows: Color(red: 0.40, green: 0.57, blue: 0.96)
    case .settings: Color(white: 0.60)
    }
  }
}
struct BadgeIcon: View {
  var page: Page
  var size: CGFloat = 28
  var body: some View {
    SymbolBadge(symbol: page.icon, color: Style.color(page), size: size)
  }
}
struct SymbolBadge: View {
  var symbol: String
  var color: Color = .gray
  var size: CGFloat = 28
  var body: some View {
    Image(systemName: symbol).font(.system(size: size * 0.48, weight: .semibold))
      .foregroundStyle(.white).frame(width: size, height: size)
      .background(color.gradient, in: RoundedRectangle(cornerRadius: size * 0.25))
      .overlay(RoundedRectangle(cornerRadius: size * 0.25).strokeBorder(.white.opacity(0.28), lineWidth: 1))
      .shadow(color: color.opacity(0.12), radius: 1, y: 1)
      .accessibilityHidden(true)
  }
}
struct DottedBackground: View {
  var body: some View {
    Canvas { ctx, size in
      for x in stride(from: 3.0, to: size.width, by: 5) {
        for y in stride(from: 2.0, to: size.height, by: 5) {
          let strength = 0.04 + 0.08 * abs(sin(x / 180) * cos(y / 220))
          ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 0.65, height: 0.65)),
                   with: .color(Color.blue.opacity(strength)))
        }
      }
    }.background(Style.background).allowsHitTesting(false).accessibilityHidden(true)
  }
}
struct DottedDivider: View {
  var inset: CGFloat = 40
  var body: some View {
    GeometryReader { g in
      Path { p in p.move(to: .zero); p.addLine(to: CGPoint(x: g.size.width, y: 0)) }
        .stroke(Style.line.opacity(0.50), style: StrokeStyle(lineWidth: 0.7, lineCap: .round, dash: [0.6, 3]))
    }.frame(height: 1).padding(.leading, inset).accessibilityHidden(true)
  }
}
struct GroupCard<Content: View>: View {
  var title: String
  var background: Color
  let content: Content
  init(_ title: String, background: Color = Style.card, @ViewBuilder content: () -> Content) {
    self.title = title
    self.background = background
    self.content = content()
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 9) {
      if !title.isEmpty {
        Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).padding(.leading, 5)
      }
      VStack(alignment: .leading, spacing: 12) { content }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(background, in: RoundedRectangle(cornerRadius: 16))
    }
  }
}
struct EmptyContent: View {
  @Environment(\.colorScheme) private var scheme
  var icon: String
  var title: String
  var detail: String = ""
  var body: some View {
    VStack(spacing: 10) {
      Image(systemName: icon).font(.system(size: 27, weight: .light)).foregroundStyle(.tertiary)
        .frame(width: 52, height: 52).background(.white.opacity(scheme == .dark ? 0.05 : 0.65), in: RoundedRectangle(cornerRadius: 15))
      Text(title).font(.system(size: 13, weight: .medium))
      if !detail.isEmpty {
        Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).multilineTextAlignment(.center)
          .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 360)
      }
    }.padding(24).frame(maxWidth: .infinity, minHeight: 190)
  }
}
struct SettingsRow<Content: View>: View {
  @Environment(\.isEnabled) private var enabled
  var title: String
  var detail: String
  var icon: String
  var color: Color
  let content: Content
  init(_ title: String, _ detail: String = "", icon: String = "slider.horizontal.3", color: Color = .gray,
       @ViewBuilder content: () -> Content) {
    self.title = title; self.detail = detail; self.icon = icon; self.color = color; self.content = content()
  }
  var body: some View {
    HStack(spacing: 11) {
      SymbolBadge(symbol: icon, color: color)
      VStack(alignment: .leading, spacing: 3) {
        Text(title).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
        if !detail.isEmpty {
          Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
      }.frame(maxWidth: .infinity, alignment: .leading)
      content.font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
    }.frame(minHeight: detail.isEmpty ? 32 : 42).opacity(enabled ? 1 : 0.45)
  }
}
struct SettingToggle: View {
  var title: String
  var detail = ""
  var icon = "slider.horizontal.3"
  var color = Color.gray
  @Binding var isOn: Bool
  var body: some View {
    SettingsRow(title, detail, icon: icon, color: color) {
      Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(.switch).controlSize(.small)
    }
  }
}
enum IslandToolbarMetrics {
  static let height: CGFloat = 29
  static let minimumPillWidth: CGFloat = 60
  static let horizontalInset: CGFloat = 12
  static let iconSize: CGFloat = 12
  static let iconTextSpacing: CGFloat = 6
  static let controlSpacing: CGFloat = 8
  static let filterWidth: CGFloat = 130
}

private struct IslandToolbarLabelStyle: LabelStyle {
  func makeBody(configuration: Configuration) -> some View {
    HStack(spacing: IslandToolbarMetrics.iconTextSpacing) {
      configuration.icon
        .font(.system(size: IslandToolbarMetrics.iconSize, weight: .medium))
        .frame(width: IslandToolbarMetrics.iconSize)
      configuration.title
    }
  }
}

extension View {
  func islandToolbarPill(weight: Font.Weight = .medium) -> some View {
    labelStyle(IslandToolbarLabelStyle())
      .font(.system(size: 12, weight: weight))
      .lineLimit(1)
      .padding(.horizontal, IslandToolbarMetrics.horizontalInset)
      .frame(minWidth: IslandToolbarMetrics.minimumPillWidth)
      .frame(height: IslandToolbarMetrics.height)
  }
}

struct PillButtonStyle: ButtonStyle {
  var primary = false
  var islandToolbar = false
  @Environment(\.isEnabled) private var enabled
  func makeBody(configuration: Configuration) -> some View {
    sizedLabel(configuration.label)
      .foregroundStyle(primary ? Color.white : Color.primary.opacity(0.85))
      .background(primary ? Style.blue : Color.gray.opacity(configuration.isPressed ? 0.20 : 0.10), in: Capsule())
      .overlay(Capsule().strokeBorder(.white.opacity(primary ? 0.22 : 0.6), lineWidth: 0.6))
      .shadow(color: .black.opacity(primary ? 0.08 : 0.025), radius: 2, y: 1)
      .opacity(enabled ? 1 : 0.38).scaleEffect(configuration.isPressed ? 0.97 : 1).modifier(HoverFeedback())
  }

  @ViewBuilder private func sizedLabel(_ label: Configuration.Label) -> some View {
    let weight: Font.Weight = primary ? .semibold : .medium
    if islandToolbar {
      label.islandToolbarPill(weight: weight)
    } else {
      label.font(.system(size: 12, weight: weight)).padding(.horizontal, 13).padding(.vertical, 7)
    }
  }
}
struct CircleButtonStyle: ButtonStyle {
  var islandToolbar = false
  @Environment(\.isEnabled) private var enabled
  func makeBody(configuration: Configuration) -> some View {
    let size = islandToolbar ? IslandToolbarMetrics.height : 28
    return configuration.label.font(.system(size: islandToolbar ? IslandToolbarMetrics.iconSize : 12, weight: .medium))
      .frame(width: size, height: size)
      .background(.gray.opacity(configuration.isPressed ? 0.20 : 0.09), in: Circle())
      .opacity(enabled ? 1 : 0.3)
  }
}
struct CapsuleSearch: View {
  var title: String
  @Binding var text: String
  var textColor: Color? = nil
  @FocusState private var focused: Bool
  var body: some View {
    HStack(spacing: 5) {
      Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(.secondary)
      TextField(title, text: $text, prompt: Text(textColor == nil ? title : ""))
        .textFieldStyle(.plain).font(.system(size: 12)).foregroundColor(textColor ?? .primary).focused($focused)
        .accessibilityLabel(title)
        .overlay(alignment: .leading) {
          if text.isEmpty, let textColor {
            Text(title).font(.system(size: 12)).foregroundColor(textColor)
              .allowsHitTesting(false).accessibilityHidden(true)
          }
        }
      if !text.isEmpty {
        Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
          .buttonStyle(.plain).help(L("清除"))
      }
    }.padding(.horizontal, 10).frame(height: IslandToolbarMetrics.height).background(.gray.opacity(0.09), in: Capsule())
      .overlay(Capsule().strokeBorder(focused ? Style.blue.opacity(0.5) : .clear, lineWidth: 1))
  }
}
struct SoftFieldStyle: TextFieldStyle {
  func _body(configuration: TextField<Self._Label>) -> some View {
    configuration.textFieldStyle(.plain).padding(.horizontal, 12).padding(.vertical, 10)
      .background(.white, in: RoundedRectangle(cornerRadius: 10))
      .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.black.opacity(0.045), lineWidth: 1))
      .shadow(color: .black.opacity(0.025), radius: 2, y: 1)
  }
}
// Intrinsic-size chips wrap instead of compressing labels or overflowing a page.
struct ChipLayout: Layout {
  var spacing: CGFloat = 8
  var alignment: HorizontalAlignment = .leading
  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    arrange(width: proposal.width ?? 600, subviews: subviews).size
  }
  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    let arrangement = arrange(width: bounds.width, subviews: subviews)
    for (i, point) in arrangement.points.enumerated() {
      subviews[i].place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), anchor: .topLeading,
        proposal: ProposedViewSize(width: min(bounds.width, subviews[i].sizeThatFits(.unspecified).width), height: nil))
    }
  }
  private func arrange(width: CGFloat, subviews: Subviews) -> (size: CGSize, points: [CGPoint]) {
    let width = max(1, width)
    var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
    var points: [CGPoint] = []
    var rowStart = 0
    func alignRow() {
      let remaining = max(0, width - max(0, x - spacing))
      let offset = alignment == .trailing ? remaining : alignment == .center ? remaining / 2 : 0
      for index in rowStart..<points.count { points[index].x += offset }
    }
    for view in subviews {
      let s = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
      if x > 0 && x + s.width > width {
        alignRow()
        rowStart = points.count
        x = 0; y += row + spacing; row = 0
      }
      points.append(CGPoint(x: x, y: y)); x += min(s.width, width) + spacing; row = max(row, s.height)
    }
    alignRow()
    return (CGSize(width: width, height: y + row), points)
  }
}
struct IslandShape: Shape {
  var floating: CGFloat = 0
  var shoulder: CGFloat = 24
  var cornerRadius: CGFloat = 30
  var dockWidth: CGFloat = 0
  var dockHeight: CGFloat = 0
  var dockGap: CGFloat = 0
  var animatableData: AnimatablePair<CGFloat, CGFloat> {
    get { AnimatablePair(floating, cornerRadius) }
    set { floating = newValue.first; cornerRadius = newValue.second }
  }
  func path(in r: CGRect) -> Path {
    let bodyHeight = max(0, r.height - dockHeight - dockGap)
    let s = min(shoulder, r.width / 4)
    let radius: CGFloat = min(cornerRadius, bodyHeight / 2)
    var p = Path()
    // Both forms use the same cubic segments, so Core Animation can morph
    // the concave attached shoulders into convex capsule ends continuously.
    let f = max(0, min(1, floating))
    let edge = s * (1 - f)
    let topX = radius * f
    let topY = s * (1 - f) + radius * f
    let circle: CGFloat = 0.5522847498307936
    let topControlX = (2 * s / 3) * (1 - f) + radius * (1 - circle) * f
    let sideControlY = (s / 3) * (1 - f) + radius * (1 - circle) * f
    let bottomControl = (CGFloat(2) / 3) * (1 - f) + circle * f
    p.move(to: CGPoint(x: topX, y: 0))
    p.addCurve(to: CGPoint(x: edge, y: topY),
      control1: CGPoint(x: topControlX, y: 0), control2: CGPoint(x: edge, y: sideControlY))
    p.addLine(to: CGPoint(x: edge, y: bodyHeight - radius))
    p.addCurve(to: CGPoint(x: edge + radius, y: bodyHeight),
      control1: CGPoint(x: edge, y: bodyHeight - radius * (1 - bottomControl)),
      control2: CGPoint(x: edge + radius * (1 - bottomControl), y: bodyHeight))
    p.addLine(to: CGPoint(x: r.width - edge - radius, y: bodyHeight))
    p.addCurve(to: CGPoint(x: r.width - edge, y: bodyHeight - radius),
      control1: CGPoint(x: r.width - edge - radius * (1 - bottomControl), y: bodyHeight),
      control2: CGPoint(x: r.width - edge, y: bodyHeight - radius * (1 - bottomControl)))
    p.addLine(to: CGPoint(x: r.width - edge, y: topY))
    p.addCurve(to: CGPoint(x: r.width - topX, y: 0),
      control1: CGPoint(x: r.width - edge, y: sideControlY),
      control2: CGPoint(x: r.width - topControlX, y: 0))
    p.closeSubpath()
    if dockWidth > 0, dockHeight > 0 {
      p.addPath(Capsule().path(in: CGRect(x: (r.width - dockWidth) / 2, y: r.height - dockHeight,
                                        width: dockWidth, height: dockHeight)))
    }
    return p
  }
}
struct CalendarGrid: View {
  @Binding var selected: Date
  @State var month = Localization.calendar.startOfDay(for: Date())
  var tasks: [TaskItem] = []
  private var days: [Date] {
    let c = Localization.calendar
    let start = c.dateInterval(of: .month, for: month)!.start
    let shift = (c.component(.weekday, from: start) - c.firstWeekday + 7) % 7
    let first = c.date(byAdding: .day, value: -shift, to: start)!
    return (0..<42).compactMap { c.date(byAdding: .day, value: $0, to: first) }
  }
  var body: some View {
    VStack(spacing: 10) {
      HStack {
        Button {
          month = Localization.calendar.date(byAdding: .month, value: -1, to: month)!
        } label: {
          Image(systemName: "chevron.backward")
        }
        Spacer()
        Text(month.formatted(.dateTime.locale(Localization.locale).year().month())).font(.headline)
        Spacer()
        Button {
          month = Localization.calendar.date(byAdding: .month, value: 1, to: month)!
        } label: {
          Image(systemName: "chevron.forward")
        }
        Button(L("今天")) {
          month = Date()
          selected = Date()
        }
      }.buttonStyle(.borderless)
      LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 7), spacing: 5)
      {
        ForEach(
          (0..<7).map {
            Localization.calendar.veryShortStandaloneWeekdaySymbols[
              ($0 + Localization.calendar.firstWeekday - 1) % 7]
          }, id: \.self
        ) {
          Text($0).font(.caption).foregroundStyle(.secondary)
        }
        ForEach(days, id: \.self) { day in
          Button {
            selected = day
          } label: {
            VStack(spacing: 2) {
              Text("\(Localization.calendar.component(.day,from:day))")
              Circle().fill(
                tasks.contains {
                  $0.due.map { Localization.calendar.isDate($0, inSameDayAs: day) } ?? false
                } ? Style.blue : .clear
              ).frame(width: 3, height: 3)
            }.frame(maxWidth: .infinity, minHeight: 32).foregroundStyle(
              Localization.calendar.isDate(day, inSameDayAs: selected)
                ? Color.white
                : Localization.calendar.isDate(day, equalTo: month, toGranularity: .month)
                  ? .primary : .secondary
            ).background(
              Localization.calendar.isDate(day, inSameDayAs: selected)
                ? Style.blue : Color.white.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
          }.buttonStyle(.plain)
        }
      }
    }
  }
}

struct HoverSurface: ViewModifier {
  var radius: CGFloat = 10
  @State private var hovered = false
  func body(content: Content) -> some View {
    content.background(.gray.opacity(hovered ? 0.09 : 0), in: RoundedRectangle(cornerRadius: radius))
      .onHover { hovered = $0 }
  }
}
struct DurationRuler: View {
  @Binding var value: Double
  var body: some View {
    VStack(spacing: 2) {
      SettingsSlider(value: $value, range: 1...60, step: 1, label: L("本轮时长"), showsTicks: false)
      GeometryReader { g in
        Canvas { context, size in
          for minute in 1...60 {
            let x = CGFloat(minute - 1) / 59 * size.width
            var path = Path()
            path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: minute % 5 == 0 ? 10 : 5))
            context.stroke(path, with: .color(minute <= Int(value) ? Style.blue.opacity(0.6) : .gray.opacity(0.25)), lineWidth: 0.8)
          }
        }.frame(height: 10)
        ForEach([1, 15, 30, 45, 60], id: \.self) { minute in
          Text("\(minute)").font(.system(size: 9)).foregroundStyle(.secondary)
            .position(x: max(5, min(g.size.width - 6, CGFloat(minute - 1) / 59 * g.size.width)), y: 22)
        }
      }.frame(height: 30).accessibilityHidden(true)
    }.padding(.horizontal, 3)
  }
}

struct ChoiceMenu<Value: Hashable>: View {
  var title: String
  @Binding var selection: Value
  var options: [(Value, String)]
  var symbol: String? = nil
  var height: CGFloat = 28
  var islandToolbar = false
  var body: some View {
    Menu {
      ForEach(options.indices, id: \.self) { i in
        Button { selection = options[i].0 } label: {
          if selection == options[i].0 { Label(options[i].1, systemImage: "checkmark") }
          else { Text(options[i].1) }
        }
      }
    } label: {
      HStack(spacing: 8) {
        if let symbol { Image(systemName: symbol).foregroundStyle(.secondary).accessibilityHidden(true) }
        Text(options.first(where: { $0.0 == selection })?.1 ?? title).lineLimit(1)
        Spacer(minLength: 4)
        Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
          .frame(width: islandToolbar ? IslandToolbarMetrics.iconSize : nil)
          .foregroundStyle(.secondary).accessibilityHidden(true)
      }.font(.system(size: 12)).padding(.horizontal, islandToolbar ? IslandToolbarMetrics.horizontalInset : 10)
        .frame(height: islandToolbar ? IslandToolbarMetrics.height : height)
        .background(.gray.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
    }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).accessibilityLabel(title)
      .accessibilityValue(options.first(where: { $0.0 == selection })?.1 ?? "")
  }
}
struct PillSegment<Value: Hashable>: View {
  var title: String
  @Binding var selection: Value
  var options: [(Value, String)]
  var body: some View {
    HStack(spacing: 2) {
      ForEach(options.indices, id: \.self) { i in
        Button { selection = options[i].0 } label: {
          Text(options[i].1).font(.system(size: 11, weight: .medium)).lineLimit(1)
            .frame(maxWidth: .infinity).padding(.vertical, 7)
            .background(selection == options[i].0 ? Color.white : .clear, in: Capsule())
            .shadow(color: .black.opacity(selection == options[i].0 ? 0.06 : 0), radius: 2, y: 1)
        }.buttonStyle(.plain).accessibilityLabel(options[i].1).accessibilityAddTraits(selection == options[i].0 ? .isSelected : [])
      }
    }.padding(3).background(.gray.opacity(0.08), in: Capsule()).accessibilityElement(children: .contain).accessibilityLabel(title)
  }
}
struct WidgetPreview<Content: View>: View {
  @ViewBuilder var content: Content
  var body: some View {
    ZStack {
      LinearGradient(colors: [Color(white: 0.03), Color(white: 0.04), Color(white: 0.20)], startPoint: .top, endPoint: .bottom)
      HStack(spacing: 6) {
        ForEach(0..<9) { i in
          Capsule().fill(.white.opacity(i % 2 == 0 ? 0.11 : 0.025)).frame(width: CGFloat(6 + i % 3 * 4))
        }
        Spacer()
        ForEach(0..<9) { i in
          Capsule().fill(.white.opacity(i % 2 == 0 ? 0.11 : 0.025)).frame(width: CGFloat(6 + i % 3 * 4))
        }
      }.padding(.horizontal, 9).padding(.top, 12)
      content.environment(\.colorScheme, .dark).foregroundStyle(.white).allowsHitTesting(false).accessibilityHidden(true)
      VStack { Spacer(); HStack { Text(L("灵动岛实时预览")).font(.system(size: 9)).foregroundStyle(.white.opacity(0.55)); Spacer() }.padding(10) }
    }.frame(height: 124).clipShape(RoundedRectangle(cornerRadius: 16))
  }
}
struct HoverFeedback: ViewModifier {
  @State private var hovered = false
  func body(content: Content) -> some View {
    content.brightness(hovered ? 0.035 : 0).onHover { hovered = $0 }
  }
}

struct ToolbarButtonStyle: ButtonStyle {
  var selected = false
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.font(.system(size: 12, weight: .medium)).padding(.horizontal, 12).frame(height: 32)
      .foregroundStyle(selected ? Style.blue : Color.primary.opacity(0.8))
      .background(selected ? Style.blue.opacity(0.10) : Color.white.opacity(configuration.isPressed ? 0.55 : 0.85), in: RoundedRectangle(cornerRadius: 9))
      .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? Style.blue.opacity(0.17) : .black.opacity(0.035), lineWidth: 0.7))
      .modifier(HoverFeedback())
  }
}
func cpuLoadColor(_ usage: Double) -> Color {
  usage < 50 ? .green : usage < 80 ? .yellow : .red
}

enum IslandMotion {
  static let compactHoverScale: CGFloat = 1.04
  static let pageDuration = 0.22

  static func pageAnimation(reduceMotion: Bool) -> Animation {
    .easeInOut(duration: reduceMotion ? 0.12 : pageDuration)
  }

  static func progress(_ time: CGFloat, expanding: Bool, closing: Bool) -> CGFloat {
    let t = Double(max(0, min(1, time)))
    if expanding {
      // Damped spring (damping ratio 0.8), normalized to finish exactly at the target.
      func response(_ x: Double) -> Double {
        1 - exp(-9.6 * x) * (cos(7.2 * x) + (4.0 / 3.0) * sin(7.2 * x))
      }
      return CGFloat(response(t) / response(1))
    }
    let x = closing ? max(0, (t - 0.25) / 0.75) : t
    return CGFloat(1 - pow(1 - x, 3))
  }
  static func reveal(_ time: CGFloat, from: CGFloat, expanded: Bool) -> CGFloat {
    let x = max(0, min(1, expanded ? (time - 0.28) / 0.28 : time / 0.28))
    let eased = x * x * (3 - 2 * x)
    return expanded ? from + (1 - from) * eased : from * (1 - eased)
  }
  static func frame(from: CGRect, to: CGRect, screen: CGRect, progress: CGFloat) -> CGRect {
    let width = max(1, from.width + (to.width - from.width) * progress)
    let bottom = from.minY + (to.minY - from.minY) * progress
    // Keep the top overlap throughout the morph, including the spring overshoot.
    let top = max(screen.maxY, max(from.maxY, to.maxY))
    return CGRect(x: screen.midX - width / 2, y: bottom, width: width, height: max(1, top - bottom))
  }
}

struct IslandPageDeck<Content: View>: View {
  let count: Int
  let selection: Int
  @ViewBuilder var content: (Int, Bool) -> Content
  @Environment(\.layoutDirection) private var direction

  var body: some View {
    GeometryReader { viewport in
      ZStack(alignment: .top) {
        ForEach(0..<count, id: \.self) { index in
          let active = index == selection
          let side: CGFloat = index < selection ? -1 : 1
          content(index, active)
            .frame(width: viewport.size.width, height: viewport.size.height, alignment: .top)
            .environment(\.islandPageAppearance, IslandPageAppearance(visible: active,
              slide: active ? 0 : 26 * side * (direction == .leftToRight ? 1 : -1)))
            .allowsHitTesting(active)
            .accessibilityHidden(!active)
        }
      }
    }.clipped()
  }
}

enum IslandPageLayer { case toolbar, content }

private struct IslandPageAppearance: Equatable {
  let visible: Bool
  let slide: CGFloat
}

private struct IslandPageAppearanceKey: EnvironmentKey {
  static let defaultValue: IslandPageAppearance? = nil
}

private extension EnvironmentValues {
  var islandPageAppearance: IslandPageAppearance? {
    get { self[IslandPageAppearanceKey.self] }
    set { self[IslandPageAppearanceKey.self] = newValue }
  }
}

extension View {
  func islandPageLayer(_ layer: IslandPageLayer, visible: Bool? = nil) -> some View {
    modifier(IslandPageLayerModifier(layer: layer, visible: visible))
  }
}

private struct IslandPageLayerModifier: ViewModifier {
  let layer: IslandPageLayer
  let visible: Bool?
  @Environment(\.islandPageAppearance) private var page
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func body(content: Content) -> some View {
    if let appearance = visible.map({ IslandPageAppearance(visible: $0, slide: 0) }) ?? page {
      content.modifier(IslandPageLayerEffect(layer: layer, reduceMotion: reduceMotion,
        progress: appearance.visible ? 1 : 0, slide: appearance.slide))
        .animation(.linear(duration: reduceMotion ? 0.12 : IslandMotion.pageDuration), value: appearance)
    } else {
      content
    }
  }
}

private struct IslandPageLayerEffect: ViewModifier, Animatable {
  let layer: IslandPageLayer
  let reduceMotion: Bool
  var progress: CGFloat
  var slide: CGFloat

  var animatableData: AnimatablePair<CGFloat, CGFloat> {
    get { AnimatablePair(progress, slide) }
    set { (progress, slide) = (newValue.first, newValue.second) }
  }

  func body(content: Content) -> some View {
    let t = max(0, min(1, progress))
    // The same clock drives both layers, so reversing never schedules a second
    // animation. Content holds its initial pose for the first 35 ms.
    let start = layer == .content ? CGFloat(0.035 / IslandMotion.pageDuration) : 0
    let phase = max(0, (t - start) / (1 - start))
    let eased = phase * phase * (3 - 2 * phase)
    let x = !reduceMotion && layer == .content && t < 1 ? slide * (1 - eased) / (1 - t) : 0
    // Search and action controls keep their baseline while pages crossfade.
    return content.offset(x: x).opacity(reduceMotion ? t : eased)
  }
}

// Public display geometry, in points. The camera area is never used as a content region.
struct IslandGeometry {
  var form: IslandForm = .attached
  var notchWidth: CGFloat = 0
  var notchHeight: CGFloat = 0
  init(notchWidth: CGFloat = 0, notchHeight: CGFloat = 0, form: IslandForm = .attached) {
    self.form = form
    self.notchWidth = max(0, notchWidth); self.notchHeight = max(0, notchHeight)
  }
  init(screen: NSScreen, form: IslandForm = .attached) {
    self.form = form
    notchHeight = max(0, screen.safeAreaInsets.top)
    if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea, notchHeight > 0 {
      notchWidth = max(0, right.minX - left.maxX)
    } else { notchWidth = 0; notchHeight = 0 }
  }
  // Insets are measured from the vertical body edge, inside the flared shoulder.
  let compactShoulder: CGFloat = 12
  let compactEdgeInset: CGFloat = 8
  let compactSideWidth: CGFloat = 40
  let compactCameraClearance: CGFloat = 4
  var compactCenterWidth: CGFloat { notchWidth > 0 ? notchWidth : 112 }
  var compactWidth: CGFloat {
    compactCenterWidth + 2 * (sideShoulder + compactEdgeInset + compactSideWidth + compactCameraClearance)
  }
  private var sideShoulder: CGFloat { form == .floating ? 0 : compactShoulder }
  var compactLeadingCenter: CGFloat { sideShoulder + compactEdgeInset + compactSideWidth / 2 }
  var compactTrailingCenter: CGFloat { compactWidth - compactLeadingCenter }
  var compactHeight: CGFloat { max(32, notchHeight + 3) }
  // Toolbar controls occupy the side wings; only the component area clears the camera.
  var toolbarTopInset: CGFloat { notchHeight > 0 ? 10 : 4 }
  var expandedContentTop: CGFloat { max(toolbarTopInset + 22 + 6, notchHeight + 4) }
  var toolbarBottomInset: CGFloat { expandedContentTop - toolbarTopInset - 22 }
  var expandedHeight: CGFloat { expandedContentTop + 144 }
  static let launcherFolderRowHeight: CGFloat = 44
  func expandedHeight(forTab tab: Int, stripHeight: CGFloat = 144, launcherHasFolders: Bool = false) -> CGFloat {
    expandedContentTop + (tab == 1 ? 358 + (launcherHasFolders ? Self.launcherFolderRowHeight + 12 : 0)
      : tab == 2 || tab == 3 ? 348 : stripHeight)
  }
  static func centeredFrame(in screen: CGRect, size: CGSize, topOverlap: CGFloat = 0, topSpacing: CGFloat = 0) -> CGRect {
    let width = min(screen.width, max(1, size.width))
    let height = min(screen.height, max(1, size.height))
    return CGRect(x: screen.midX - width / 2, y: screen.maxY - height - max(0, topSpacing), width: width, height: height + max(0, topOverlap))
  }
}

// Use the same supplied artwork in the application bundle and brand surfaces.
enum AppBrand {
  static let image = NSImage(contentsOf: Localization.bundle.url(forResource: "BrandIcon", withExtension: "png")!)!
  static var version: String {
    Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
  }
}
struct AppBrandIcon: View {
  var size: CGFloat = 32
  var body: some View {
    Image(nsImage: AppBrand.image).resizable().scaledToFit()
      .frame(width: size, height: size).accessibilityLabel("CreatWall")
  }
}
