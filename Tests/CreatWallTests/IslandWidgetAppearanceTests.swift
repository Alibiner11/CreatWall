import AppKit
import SwiftUI
import Testing
@testable import CreatWall

@Test @MainActor func widgetSurfacesFollowIslandAppearanceAndKeepSharedBounds() throws {
  let date = Date(timeIntervalSince1970: 1_796_105_000)
  let metrics = Metrics()
  metrics.cpu = 42; metrics.memory = 57; metrics.disk = 82
  let output = ProcessInfo.processInfo.environment["CREATWALL_WIDGET_PREVIEW_DIR"].map { URL(fileURLWithPath: $0) }
  if let output { try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true) }
  for appearance in IslandBackground.allCases {
    let weather = WeatherStyleCard(style: .weatherForecast, forecast: nil, date: date)
      .environment(\.islandWidgetBackground, appearance)
    let renderer = ImageRenderer(content: weather)
    renderer.scale = 1
    let image = try #require(renderer.cgImage)
    #expect(image.height == Int(IslandWidgetMetrics.height))
    let bitmap = NSBitmapImageRep(cgImage: image)
    let alpha = try #require(bitmap.colorAt(x: 3, y: 56)).alphaComponent
    #expect(appearance == .black ? alpha > 0.95 : alpha < 0.15)
    let cards = VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: IslandStripLayout.spacing) {
        WeatherStyleCard(style: .weatherForecast, forecast: nil, date: date)
        WeatherStyleCard(style: .weatherDashboard, forecast: nil, date: date)
        SystemWidget(metrics: metrics)
        PhotoStackFace(image: nil)
      }
      HStack(spacing: IslandStripLayout.spacing) {
        AnalogCalendarCard(date: date)
        TileCalendarCard(date: date)
        DotCalendarCard(date: date)
        SystemWidget(metrics: metrics, style: .rings)
      }
    }.padding(16).environment(\.islandWidgetBackground, appearance)
      .environment(\.colorScheme, .dark)
      .background(LinearGradient(colors: [.teal.opacity(0.65), .green.opacity(0.25), .black], startPoint: .topLeading, endPoint: .bottomTrailing))
    let sheet = ImageRenderer(content: cards)
    sheet.scale = 2
    let cg = try #require(sheet.cgImage)
    if let output {
      let png = try #require(NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]))
      try png.write(to: output.appendingPathComponent("appearance-" + appearance.rawValue + ".png"))
    }
  }
}
