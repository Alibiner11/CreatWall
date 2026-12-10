import SwiftUI

struct SystemGaugeCard: View {
  @ObservedObject var metrics: Metrics
  let style: SystemCardStyle
  private var values: [Double] { [metrics.cpu, metrics.memory, metrics.disk].map { min(100, max(0, $0)) } }
  private let labels = ["CPU", "RAM", "DISK"]
  private var colors: [Color] {
    style == .rings
      ? [Color(red: 1, green: 0.12, blue: 0.34), Color(red: 0.65, green: 0.97, blue: 0), Color(red: 0, green: 0.82, blue: 0.91)]
      : [Color(red: 1, green: 0.23, blue: 0.27), Color(red: 1, green: 0.88, blue: 0.06), Color(red: 0.10, green: 0.75, blue: 0.94)]
  }
  var body: some View {
    Group {
      if style == .rings { rings } else { arcs }
    }.frame(width: Widget.system.islandWidth, height: 112)
      .islandWidgetSurface()
      .environment(\.layoutDirection, .leftToRight)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(L("系统面板"))
      .accessibilityValue((0..<3).map { "\(labels[$0]) \(Int(values[$0]))%" }.joined(separator: ", "))
  }

  private var rings: some View {
    HStack(spacing: 8) {
      ZStack {
        ForEach(0..<3) { index in
          let diameter = CGFloat(86 - index * 24)
          Circle().stroke(colors[index].opacity(0.17), lineWidth: 9)
            .frame(width: diameter, height: diameter)
          if values[index] > 0 {
            Circle().trim(from: 0, to: values[index] / 100)
              .stroke(AngularGradient(colors: [colors[index].opacity(0.8), colors[index]], center: .center, startAngle: .degrees(-90), endAngle: .degrees(270)),
                      style: StrokeStyle(lineWidth: 9, lineCap: .round))
              .rotationEffect(.degrees(-90)).frame(width: diameter, height: diameter)
              .animation(.linear(duration: 0.3), value: values[index])
            Image(systemName: "arrow.right").font(.system(size: 5, weight: .bold)).foregroundStyle(.black.opacity(0.8))
              .offset(y: -diameter / 2)
          }
        }
      }.frame(width: 96, height: 96).accessibilityHidden(true)
      Spacer(minLength: 0)
      VStack(alignment: .leading, spacing: 7) {
        ForEach(0..<3) { index in
          VStack(alignment: .leading, spacing: 1) {
            Text(labels[index]).font(.system(size: 6.5, weight: .semibold)).foregroundStyle(colors[index])
            Text("\(Int(values[index]))%").font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(.white)
          }
        }
      }.frame(width: 48, alignment: .leading)
    }.padding(IslandWidgetMetrics.inset)
  }

  private var arcs: some View {
    VStack(spacing: 3) {
      Canvas { context, size in
        let center = CGPoint(x: size.width / 2, y: 58)
        for index in 0..<3 {
          let radius = CGFloat(51 - index * 13)
          func arc(_ fraction: Double) -> Path {
            Path { path in
              path.addArc(center: center, radius: radius, startAngle: .degrees(180),
                          endAngle: .degrees(180 + 180 * fraction), clockwise: false)
            }
          }
          context.stroke(arc(1), with: .color(colors[index].opacity(0.18)), style: StrokeStyle(lineWidth: 10, lineCap: .round))
          if values[index] > 0 {
            context.stroke(arc(values[index] / 100), with: .color(colors[index]), style: StrokeStyle(lineWidth: 10, lineCap: .round))
          }
        }
      }.frame(width: 140, height: 64).accessibilityHidden(true)
      HStack(spacing: 0) {
        ForEach(0..<3) { index in
          if index > 0 { Rectangle().fill(.white.opacity(0.10)).frame(width: 0.5, height: 24) }
          VStack(spacing: 1) {
            Text("\(Int(values[index]))%").font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(colors[index])
            Text(labels[index]).font(.system(size: 7, weight: .medium)).foregroundStyle(.white.opacity(0.55))
          }.frame(maxWidth: .infinity)
        }
      }.frame(height: 28)
    }.padding(IslandWidgetMetrics.inset)
  }
}
