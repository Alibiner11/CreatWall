import AppKit
import SwiftUI
import Testing
@testable import CreatWall

@Test func dateCardMonthHandlesLeapYearsSixWeeksAndWeekStart() throws {
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
  for firstWeekday in [1, 2, 7] {
    calendar.firstWeekday = firstWeekday
    for (year, month, count) in [(2024, 2, 29), (2025, 2, 28), (2026, 11, 30), (2026, 8, 31), (2027, 1, 31)] {
      let date = try #require(calendar.date(from: DateComponents(year: year, month: month, day: 16)))
      let grid = DateCardMonth(date: date, calendar: calendar)
      #expect(grid.cells.count == 42)
      #expect(grid.cells.compactMap { $0 } == Array(1...count))
      #expect(grid.weekdays.first == firstWeekday)
      #expect(grid.cells[grid.leading] == 1)
      #expect(grid.weekdays[grid.leading] == calendar.component(.weekday, from: grid.start))
      #expect(grid.isWeekend(1) == calendar.isDateInWeekend(grid.start))
    }
  }
  calendar.firstWeekday = 2
  let sixWeekDate = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 30)))
  #expect(DateCardMonth(date: sixWeekDate, calendar: calendar).cells[35] == 30)
}

@Test @MainActor func dateCardStylePreservesLegacyDataAndSurvivesReload() throws {
  let encoder = JSONEncoder()
  let original = try encoder.encode(Settings())
  var legacy = try #require(JSONSerialization.jsonObject(with: original) as? [String: Any])
  legacy.removeValue(forKey: "dateCardStyle")
  let restored = try JSONDecoder().decode(Settings.self, from: JSONSerialization.data(withJSONObject: legacy))
  #expect((restored.dateCardStyle ?? .flip) == .flip)
  let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: directory) }
  let store = Store(directory: directory)
  let widgets = store.data.settings.widgets
  for style in DateCardStyle.allCases {
    store.data.settings.dateCardStyle = style
    let reload = Store(directory: directory)
    #expect(reload.data.settings.dateCardStyle == style)
    #expect(reload.data.settings.widgets == widgets)
    #expect(reload.data.settings.width == 760)
  }
}

@Test @MainActor func dateCardRendersWithinExistingIslandSlot() throws {
  var calendar = Calendar(identifier: .gregorian)
  calendar.firstWeekday = 2
  calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
  let date = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 24, hour: 10, minute: 9, second: 1)))
  let renderer = ImageRenderer(content: AnalogCalendarCard(date: date, calendar: calendar))
  renderer.scale = 2
  let image = try #require(renderer.cgImage)
  #expect(image.width == Int(DateCardStyle.analogCalendar.preferredWidth * 2))
  #expect(image.height == 224)
  let defaults = try #require(UserDefaults(suiteName: "CreatWallDateCardRenderingTests"))
  let weather = Weather(defaults: defaults, automaticallyRefresh: false)
  for style in DateCardStyle.allCases {
    let card = ImageRenderer(content: DateCard(style: style, weather: weather))
    let rendered = try #require(card.cgImage)
    #expect(rendered.width == Int(style.preferredWidth) && rendered.height == 112)
  }
  if let path = ProcessInfo.processInfo.environment["CREATWALL_DATE_CARD_PREVIEW_DIR"] {
    let directory = URL(fileURLWithPath: path)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let data = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
    try data.write(to: directory.appendingPathComponent("analog-calendar.png"))
  }
}
