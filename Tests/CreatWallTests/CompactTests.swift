import Foundation
import AppKit
import SwiftUI
import Testing
@testable import CreatWall

@Test @MainActor func compactReadingsKeepTheirOuterEdgeWhenDigitCountsChange() throws {
  let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: directory) }
  let store = Store(directory: directory)
  let metrics = Metrics()
  let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
  let weather = Weather(defaults: defaults, automaticallyRefresh: false)
  for side in CompactSide.allCases {
    for item in [CompactItem.network, .batteryPercent] {
      var edges: [Int] = []
      for value in [1, 10, 100] {
        metrics.upload = Double(value * 1024)
        metrics.download = 1024
        metrics.battery = value
        let renderer = ImageRenderer(content: CompactItemView(
          item: item, store: store, metrics: metrics, weather: weather, side: side))
        renderer.scale = 2
        let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
        var columns: [Int] = []
        for x in 0..<bitmap.pixelsWide {
          if (0..<bitmap.pixelsHigh).contains(where: { y in
            (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.1
          }) { columns.append(x) }
        }
        edges.append(try #require(side == .left ? columns.first : columns.last))
      }
      #expect(try #require(edges.max()) - #require(edges.min()) <= 1)
    }
  }
}

@Test func compactCatalogHasRequestedCategoriesWithoutMascots() {
  #expect(CompactItem.allCases.count == 30)
  #expect(CompactCategory.date.items.count == 10)
  #expect(CompactCategory.system.items.count == 8)
  #expect(CompactCategory.weather.items.count == 12)
  #expect(Set(CompactItem.allCases.map(\.rawValue)).count == 30)
}
@Test @MainActor func compactSelectionLoadsLegacyAndPersistsIndependentClearedSides() throws {
  let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: dir) }
  let store = Store(directory: dir)
  store.addNote(text: "preserve")
  var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(store.data)) as? [String: Any])
  var settings = try #require(object["settings"] as? [String: Any])
  settings.removeValue(forKey: "compactItems"); object["settings"] = settings
  try JSONSerialization.data(withJSONObject: object).write(to: store.url)
  let legacy = Store(directory: dir)
  #expect(legacy.error == nil)
  #expect(legacy.data.settings.compactItems == nil)
  #expect((legacy.data.settings.compactItems ?? CompactSelection()).left == .network)
  #expect((legacy.data.settings.compactItems ?? CompactSelection()).right == .cpu)
  var selection = CompactSelection()
  selection[.left] = .humidity
  selection[.right] = .clock
  legacy.data.settings.compactItems = selection
  let reloaded = Store(directory: dir)
  #expect(reloaded.data.settings.compactItems?.left == .humidity)
  #expect(reloaded.data.settings.compactItems?.right == .clock)
  selection[.left] = nil
  reloaded.data.settings.compactItems = selection
  let cleared = Store(directory: dir)
  #expect(cleared.data.settings.compactItems?.left == nil)
  #expect(cleared.data.settings.compactItems?.right == .clock)
  #expect(cleared.data.notes.first?.text == "preserve")
}
@Test func compactProgressUsesCalendarIntervalsAcrossDSTAndQuarterBoundaries() throws {
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
  let date = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 12)))
  let day = try #require(CompactItem.dayProgress.progress(at: date, calendar: calendar))
  #expect(abs(day - 11.0 / 23) < 0.000001)
  let quarterStart = try #require(calendar.date(from: DateComponents(year: 2026, month: 4, day: 1)))
  #expect(CompactItem.quarterProgress.progress(at: quarterStart, calendar: calendar) == 0)
  #expect(CompactItem.clock.progress(at: date, calendar: calendar) == nil)
}
@Test func expandedWeatherFieldsDecodeUnitsAndTimezoneAndOldCachesStillLoad() throws {
  let json = Data(#"{"timezone":"Asia/Shanghai","utc_offset_seconds":28800,"current":{"temperature_2m":13.4,"weather_code":3,"relative_humidity_2m":80,"wind_speed_10m":1.5,"wind_direction_10m":315,"surface_pressure":1030,"apparent_temperature":12.2},"hourly":{"visibility":[17000],"precipitation_probability":[44],"uv_index":[2.1]},"daily":{"temperature_2m_max":[15],"temperature_2m_min":[12],"weather_code":[3],"time":["2026-11-23"],"sunrise":["2026-11-23T07:33"],"sunset":["2026-11-23T17:00"]}}"#.utf8)
  let f = try Forecast.decodeResponse(json, city: "Test", latitude: 31, longitude: 121)
  #expect(f.timeZoneIdentifier == "Asia/Shanghai")
  #expect(f.humidity == 80 && f.windSpeed == 1.5 && f.windDirection == 315)
  #expect(f.pressure == 1030 && f.apparentTemperature == 12.2)
  #expect(f.visibility == 17000 && f.precipitationProbability == 44 && f.uvIndex == 2.1)
  let sunrise = try #require(f.sunrise)
  #expect(sunrise == ISO8601DateFormatter().date(from: "2026-11-22T23:33:00Z"))
  #expect(CompactItem.compass(315) == CompactItem.compass(-45))
  var old = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(f)) as? [String: Any])
  for key in ["humidity", "windSpeed", "windDirection", "uvIndex", "sunrise", "sunset", "pressure", "visibility", "apparentTemperature", "precipitationProbability", "timeZoneIdentifier"] { old.removeValue(forKey: key) }
  let legacy = try JSONDecoder().decode(Forecast.self, from: JSONSerialization.data(withJSONObject: old))
  #expect(legacy.temperature == 13.4 && legacy.humidity == nil)
  #expect(throws: (any Error).self) { try Forecast.decodeResponse(Data("{}".utf8), city: "Test", latitude: 0, longitude: 0) }
}
