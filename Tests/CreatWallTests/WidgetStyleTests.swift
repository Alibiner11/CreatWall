import AppKit
import SwiftUI
import Testing
@testable import CreatWall

@Test func hourlyWeatherDecodesCityTimeZoneAndMissingValuesWithoutInventingData() throws {
  let data = Data(#"{"timezone":"Asia/Shanghai","current":{"temperature_2m":16,"weather_code":2},"daily":{"temperature_2m_max":[18],"temperature_2m_min":[10],"weather_code":[2],"time":["2026-11-24"],"sunset":["2026-11-24T17:00"]},"hourly":{"time":["2026-11-24T12:00","2026-11-24T13:00","2026-11-24T14:00","invalid"],"temperature_2m":[17,null,16,15]}}"#.utf8)
  let forecast = try Forecast.decodeResponse(data, city: "Shanghai", latitude: 31.2, longitude: 121.5)
  #expect(forecast.hours?.map(\.temperature) == [17, 16])
  #expect(forecast.hours?.first?.date == ISO8601DateFormatter().date(from: "2026-11-24T04:00:00Z"))
  let encoded = try JSONEncoder().encode(forecast)
  var oldCache = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
  oldCache.removeValue(forKey: "hours")
  let legacy = try JSONDecoder().decode(Forecast.self, from: JSONSerialization.data(withJSONObject: oldCache))
  #expect(legacy.hours == nil && legacy.temperature == 16)
}

@Test @MainActor func revisedWidgetsRenderAllStatesWithinExistingSlots() throws {
  let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: directory) }
  let store = Store(directory: directory)
  let clock = FocusClock(store: store)
  let output = ProcessInfo.processInfo.environment["CREATWALL_WIDGET_PREVIEW_DIR"].map { URL(fileURLWithPath: $0) }
  if let output { try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true) }
  func render<V: View>(_ view: V, name: String, width: Int, height: Int) throws -> Data {
    let renderer = ImageRenderer(content: view.background(Color.black).environment(\.colorScheme, .dark))
    renderer.scale = 3
    let image = try #require(renderer.cgImage)
    #expect(image.width == width * 3 && image.height == height * 3)
    let png = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
    if let output { try png.write(to: output.appendingPathComponent(name + ".png")) }
    return png
  }
  let ready = try render(FocusWidget(clock: clock), name: "focus-ready", width: 106, height: 112)
  clock.countdown = Countdown(remaining: 900)
  clock.toggle()
  _ = try render(FocusWidget(clock: clock), name: "focus-running", width: 106, height: 112)
  clock.toggle()
  let paused = try render(FocusWidget(clock: clock), name: "focus-paused", width: 106, height: 112)
  #expect(ready != paused)
  clock.countdown = Countdown(remaining: 0)
  _ = try render(FocusWidget(clock: clock), name: "focus-zero", width: 106, height: 112)
  #expect(store.data.focusSessions.isEmpty)
  let metrics = Metrics()
  for style in SystemCardStyle.allCases {
    metrics.cpu = 75; metrics.memory = 55; metrics.disk = 30
    let middle = try render(SystemWidget(metrics: metrics, style: style), name: "system-" + style.rawValue, width: 184, height: 112)
    metrics.cpu = 0; metrics.memory = 0; metrics.disk = 0
    let empty = try render(SystemWidget(metrics: metrics, style: style), name: "system-" + style.rawValue + "-zero", width: 184, height: 112)
    metrics.cpu = 100; metrics.memory = 100; metrics.disk = 100
    let full = try render(SystemWidget(metrics: metrics, style: style), name: "system-" + style.rawValue + "-full", width: 184, height: 112)
    #expect(middle != empty && empty != full)
  }

  let date = try #require(ISO8601DateFormatter().date(from: "2026-11-24T04:00:00Z"))
  var forecast = Forecast(city: "Shanghai", latitude: 31.2, longitude: 121.5, temperature: 16, code: 2,
                          high: 18, low: 10, days: [], highs: [], lows: [], codes: [])
  forecast.timeZoneIdentifier = "Asia/Shanghai"
  forecast.sunset = date.addingTimeInterval(5 * 3600)
  forecast.hours = [17.0, 17, 16, 15].enumerated().map { ForecastHour(date: date.addingTimeInterval(Double($0.offset) * 3600), temperature: $0.element) }
  for style in [DateCardStyle.weatherForecast, .weatherDashboard] {
    _ = try render(WeatherStyleCard(style: style, forecast: forecast, date: date), name: style.rawValue, width: Int(style.preferredWidth), height: 112)
    _ = try render(WeatherStyleCard(style: style, forecast: nil, date: date), name: style.rawValue + "-empty", width: Int(style.preferredWidth), height: 112)
    forecast.city = "A very long city name for layout verification"
    _ = try render(WeatherStyleCard(style: style, forecast: forecast, date: date), name: style.rawValue + "-long", width: Int(style.preferredWidth), height: 112)
    forecast.city = "Shanghai"
    for (name, region) in [("三台县", "中国四川省绵阳市三台县"), ("涪城区", "中国四川省绵阳市涪城区"), ("四川省", "中国")] {
      var placeForecast = forecast
      placeForecast.city = name
      placeForecast.placeRegion = region
      _ = try render(WeatherStyleCard(style: style, forecast: placeForecast, date: date),
                     name: "\(style.rawValue)-place-\(name)", width: Int(style.preferredWidth), height: 112)
    }
    for (code, isDay) in [(0, false), (3, true), (66, true), (97, false)] {
      var conditionForecast = forecast
      conditionForecast.code = code
      conditionForecast.isDay = isDay
      _ = try render(WeatherStyleCard(style: style, forecast: conditionForecast, date: date),
                     name: "\(style.rawValue)-code-\(code)", width: Int(style.preferredWidth), height: 112)
    }
  }
  if output != nil {
    metrics.cpu = 75; metrics.memory = 55; metrics.disk = 30
    clock.countdown = Countdown(remaining: 750)
    let instruments = HStack(spacing: 12) {
      SystemWidget(metrics: metrics, style: .rings)
      SystemWidget(metrics: metrics, style: .arcs)
      FocusWidget(clock: clock)
      FocusWidget(clock: clock, style: .graphite)
    }.padding(12)
    _ = try render(instruments, name: "instruments", width: 640, height: 136)
    let calendars = HStack(spacing: 12) {
      AnalogCalendarCard(date: date)
      TileCalendarCard(date: date)
      DotCalendarCard(date: date)
    }.padding(12)
    _ = try render(calendars, name: "calendars", width: 700, height: 136)
    clock.reset()
    let preview = HStack(spacing: 16) {
      FocusWidget(clock: clock)
      WeatherStyleCard(style: .weatherForecast, forecast: forecast, date: date)
      WeatherStyleCard(style: .weatherDashboard, forecast: forecast, date: date)
    }.padding(12)
    _ = try render(preview, name: "preview", width: 626, height: 136)
  }
}

@Test @MainActor func newSystemAndFocusStyleChoicesPersistAndLegacyDocumentsUseOriginalStyles() throws {
  let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: directory) }
  let store = Store(directory: directory)
  let original = try JSONEncoder().encode(store.data.settings)
  var legacy = try #require(JSONSerialization.jsonObject(with: original) as? [String: Any])
  legacy.removeValue(forKey: "focusDialStyle")
  legacy.removeValue(forKey: "systemCardStyle")
  let restored = try JSONDecoder().decode(Settings.self, from: JSONSerialization.data(withJSONObject: legacy))
  #expect((restored.focusDialStyle ?? .sunburst) == .sunburst)
  #expect((restored.systemCardStyle ?? .bars) == .bars)
  for system in SystemCardStyle.allCases { for focus in FocusDialStyle.allCases {
    store.data.settings.systemCardStyle = system
    store.data.settings.focusDialStyle = focus
    let reloaded = Store(directory: directory)
    #expect(reloaded.data.settings.systemCardStyle == system)
    #expect(reloaded.data.settings.focusDialStyle == focus)
  } }
}
