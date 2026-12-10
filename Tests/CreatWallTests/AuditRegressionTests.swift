import AppKit
import Combine
import CoreLocation
import EventKit
import Foundation
import SwiftUI
import Testing
@testable import CreatWall

@Suite(.serialized) @MainActor
struct AuditRegressionTests {
  func temporaryStore() -> Store {
    Store(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
  }

  @Test func editedTaskKeepsNewBindingsAndUntouchedRemoteFields() throws {
    let store = temporaryStore()
    defer { try? FileManager.default.removeItem(at: store.url.deletingLastPathComponent()) }
    let original = TaskItem(title: "Original", due: .distantPast)
    store.data.tasks = [original]
    var edited = original
    edited.title = "User edit"
    let now = Date()
    store.data.tasks[0].reminderID = "new-reminder"
    store.data.tasks[0].eventID = "new-event"
    store.data.tasks[0].reminderSyncedAt = now
    store.data.tasks[0].eventSyncedAt = now
    store.data.tasks[0].reminderDeleted = true
    store.data.tasks[0].status = 2
    store.data.tasks[0].due = now
    #expect(store.saveTask(edited, original: original, isNew: false))
    let saved = try #require(Store(directory: store.url.deletingLastPathComponent()).data.tasks.first)
    #expect(saved.title == "User edit")
    #expect(saved.reminderID == "new-reminder" && saved.eventID == "new-event")
    #expect(saved.reminderSyncedAt == now && saved.eventSyncedAt == now)
    #expect(saved.reminderDeleted && saved.status == 2 && saved.due == now)
    store.removeTask(original.id)
    #expect(!store.saveTask(edited, original: original, isNew: false))
    #expect(store.data.tasks.isEmpty)
  }

  @Test func newTaskSavesOnceAndUnchangedEditorDoesNotMarkRemoteDataModified() {
    let store = temporaryStore()
    defer { try? FileManager.default.removeItem(at: store.url.deletingLastPathComponent()) }
    let task = TaskItem(title: "New")
    #expect(store.saveTask(task, original: task, isNew: true))
    #expect(!store.saveTask(task, original: task, isNew: true))
    let current = store.data.tasks[0]
    #expect(store.saveTask(current, original: current, isNew: false))
    #expect(store.data.tasks[0] == current)
  }

  @Test func noteBindingTracksIdentityAfterRemovalAndDoesNotResurrectNotes() {
    let store = temporaryStore()
    defer { try? FileManager.default.removeItem(at: store.url.deletingLastPathComponent()) }
    let first = NoteItem(title: "First")
    let second = NoteItem(title: "Second")
    store.data.notes = [first, second]
    let firstBinding = store.noteBinding(for: first)
    let secondBinding = store.noteBinding(for: second)
    store.data.notes.removeFirst()
    secondBinding.title.wrappedValue = "Still second"
    firstBinding.text.wrappedValue = "Late callback from deleted editor"
    #expect(store.data.notes.count == 1)
    #expect(store.data.notes[0].id == second.id)
    #expect(store.data.notes[0].title == "Still second" && store.data.notes[0].text.isEmpty)
  }

  @Test func richEditorPropagatesSameTextFormattingAndSavesCoherentContent() throws {
    let store = temporaryStore()
    defer { try? FileManager.default.removeItem(at: store.url.deletingLastPathComponent()) }
    let initial = NoteItem(text: "Hello")
    store.data.notes = [initial]
    let binding = store.noteBinding(for: initial)
    let editor = RichEditor(note: binding)
    let coordinator = editor.makeCoordinator()
    let native = NSTextView()
    coordinator.editor = native
    coordinator.applyNote()
    let range = NSRange(location: 0, length: 5)
    let bold = NSFont.boldSystemFont(ofSize: 14)
    let formatted = NSAttributedString(string: "Hello", attributes: [.font: bold])
    var updated = binding.wrappedValue
    updated.rtf = try formatted.data(from: range, documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
    binding.wrappedValue = updated
    coordinator.applyNote()
    let font = try #require(native.textStorage?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
    #expect(NSFontManager.shared.traits(of: font).contains(.boldFontMask))
    var writes = 0
    let subscription = store.$data.dropFirst().sink { _ in writes += 1 }
    native.string = "Edited"
    coordinator.persist()
    #expect(writes == 1)
    let saved = try #require(Store(directory: store.url.deletingLastPathComponent()).data.notes.first)
    let rtf = try #require(saved.rtf)
    #expect(saved.text == "Edited")
    #expect(NSAttributedString(rtf: rtf, documentAttributes: nil)?.string == saved.text)
    withExtendedLifetime(subscription) {}
  }

  @Test func compactNoteColorChangesPreserveTextAndOtherNotes() throws {
    let store = temporaryStore()
    defer { try? FileManager.default.removeItem(at: store.url.deletingLastPathComponent()) }
    let first = NoteItem(text: "Selected text")
    let untouched = NoteItem(text: "Keep this note")
    store.data.notes = [first, untouched]
    let editor = RichEditor(note: store.noteBinding(for: first), compact: true)
    let coordinator = editor.makeCoordinator()
    let native = NSTextView()
    native.isRichText = true
    coordinator.editor = native
    coordinator.applyNote()
    native.setSelectedRange(NSRange(location: 0, length: 8))
    coordinator.applyColor(.systemBlue)
    let saved = try #require(Store(directory: store.url.deletingLastPathComponent()).data.notes.first)
    let rtf = try #require(saved.rtf)
    let attributed = try #require(NSAttributedString(rtf: rtf, documentAttributes: nil))
    #expect(saved.text == first.text && attributed.string == first.text)
    #expect(attributed.attribute(.foregroundColor, at: 0, effectiveRange: nil) is NSColor)
    let actual = try #require((attributed.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor)?.usingColorSpace(.deviceRGB))
    let expected = try #require(NSColor.systemBlue.usingColorSpace(.deviceRGB))
    #expect(abs(actual.blueComponent - expected.blueComponent) < 0.01)
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    #expect(try encoder.encode(store.data.notes[1]) == encoder.encode(untouched))
  }

  @Test func launcherReorderIncludesAppsAddedSinceSavedOrder() {
    let store = temporaryStore()
    defer { try? FileManager.default.removeItem(at: store.url.deletingLastPathComponent()) }
    store.data.appOrder = ["A"]
    store.moveApp("D", before: "C", catalog: ["A", "B", "C", "D"])
    #expect(store.data.appOrder == ["A", "B", "D", "C"])
  }

  @Test func syncSnapshotDetectsEachConfigurationChangeButIgnoresTaskEdits() {
    let original = Document(reminderCalendar: "R", eventCalendar: "E", remindersEnabled: true, eventsEnabled: true)
    let snapshot = SyncConfiguration(original)
    var current = original
    current.tasks.append(TaskItem(title: "Edited during fetch"))
    #expect(snapshot == SyncConfiguration(current))
    current.eventsEnabled = false
    #expect(snapshot != SyncConfiguration(current))
    current = original; current.eventCalendar = "Other"
    #expect(snapshot != SyncConfiguration(current))
    current = original; current.remindersEnabled = false
    #expect(snapshot != SyncConfiguration(current))
    current = original; current.reminderCalendar = "Other"
    #expect(snapshot != SyncConfiguration(current))
  }

  @Test func eventUpdatesKeepExistingDurationAndNewEventsUseThirtyMinutes() {
    let store = EKEventStore()
    let event = EKEvent(eventStore: store)
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    event.startDate = start; event.endDate = start.addingTimeInterval(7200)
    let task = TaskItem(title: "Renamed", due: start.addingTimeInterval(86400), notes: "Notes")
    CalendarSync.updateEvent(event, from: task, isNew: false)
    #expect(event.title == task.title && event.notes == task.notes)
    #expect(event.startDate == task.due)
    #expect(event.endDate.timeIntervalSince(event.startDate) == 7200)
    let new = EKEvent(eventStore: store)
    CalendarSync.updateEvent(new, from: task, isNew: true)
    #expect(new.endDate.timeIntervalSince(new.startDate) == 1800)
  }

  @Test func allDayEventKeepsItsFloatingDateSpan() throws {
    let calendar = Calendar.current
    let start = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 28)))
    let event = EKEvent(eventStore: EKEventStore())
    event.isAllDay = true
    event.startDate = start
    event.endDate = calendar.date(byAdding: .day, value: 1, to: start)
    let originalStart = try #require(event.startDate)
    let originalEnd = try #require(event.endDate)
    CalendarSync.updateEvent(event, from: TaskItem(title: "Rename only", due: originalStart), isNew: false)
    #expect(event.startDate == originalStart && event.endDate == originalEnd)
    let shifted = try #require(calendar.date(byAdding: .day, value: 1, to: originalStart))
    CalendarSync.updateEvent(event, from: TaskItem(title: "Moved all day", due: shifted), isNew: false)
    #expect(event.isAllDay)
    #expect(event.startDate == shifted)
    #expect(event.endDate == calendar.date(byAdding: .day, value: 1, to: originalEnd))
  }

  @Test func resolvedMovedBookmarkRefreshesStoredPathAndName() throws {
    let store = temporaryStore()
    let directory = store.url.deletingLastPathComponent()
    defer { try? FileManager.default.removeItem(at: directory) }
    let old = directory.appendingPathComponent("original.txt")
    let moved = directory.appendingPathComponent("moved.txt")
    try Data("fixture".utf8).write(to: old)
    store.addFiles([old])
    let item = try #require(store.data.shelf.first)
    try FileManager.default.moveItem(at: old, to: moved)
    let resolved = try #require(store.resolve(item))
    #expect(FileManager.default.contentsEqual(atPath: resolved.path, andPath: moved.path))
    #expect(store.data.shelf[0].path == resolved.path)
    #expect(store.data.shelf[0].name == "moved.txt")
    #expect(try String(contentsOf: moved, encoding: .utf8) == "fixture")
  }

  @Test func openingFocusPanePreservesAnActiveTimerWithCustomDuration() async throws {
    let store = temporaryStore()
    defer { try? FileManager.default.removeItem(at: store.url.deletingLastPathComponent()) }
    store.data.settings.focusMinutes = 45
    let clock = FocusClock(store: store)
    clock.toggle()
    let deadline = clock.countdown.deadline
    var appeared = false
    let hosting = NSHostingController(rootView: FocusPane(store: store, clock: clock)
      .frame(width: 700, height: 900).onAppear { appeared = true })
    let window = NSWindow(contentViewController: hosting)
    window.isReleasedWhenClosed = false
    defer { window.orderOut(nil); window.close() }
    window.orderBack(nil)
    window.contentView?.layoutSubtreeIfNeeded()
    let limit = Date().addingTimeInterval(2)
    while !appeared && Date() < limit { try await Task.sleep(for: .milliseconds(10)) }
    #expect(appeared)
    // Let the onAppear assignment and its onChange callback both run.
    try await Task.sleep(for: .milliseconds(50))
    #expect(clock.countdown.running && clock.countdown.deadline == deadline)
    #expect(store.data.settings.focusMinutes == 45 && store.data.focusSessions.isEmpty)
  }

  @Test func closingIslandReleasesControllerAndNativeContent() async throws {
    let store = temporaryStore()
    defer { try? FileManager.default.removeItem(at: store.url.deletingLastPathComponent()) }
    let suite = "CreatWall.audit.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = AppModel(store: store, weather: Weather(defaults: defaults, automaticallyRefresh: false))
    let screen = try #require(NSScreen.screens.first)
    weak var reference: IslandController?
    autoreleasepool {
      let controller = IslandController(model: model, screen: screen, present: false)
      reference = controller
      controller.close()
      controller.resize(animated: false) // Late queued callbacks after teardown are harmless.
      controller.close()
    }
    // Allow SwiftUI's pending view updates to relinquish their temporary references.
    for _ in 0..<10 where reference != nil { await Task.yield() }
    #expect(reference == nil)
  }
}

private final class WeatherStubURLProtocol: URLProtocol, @unchecked Sendable {
  static let state = State()
  final class State: @unchecked Sendable {
    let lock = NSLock()
    private var urls: [URL] = []
    private var failingForecast = false
    func record(_ url: URL) { lock.lock(); defer { lock.unlock() }; urls.append(url) }
    func reset() { lock.lock(); defer { lock.unlock() }; urls = []; failingForecast = false }
    func failForecast() { lock.lock(); defer { lock.unlock() }; failingForecast = true }
    var shouldFailForecast: Bool { lock.lock(); defer { lock.unlock() }; return failingForecast }
    var requests: [URL] { lock.lock(); defer { lock.unlock() }; return urls }
  }
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    guard let url = request.url else { return }
    Self.state.record(url)
    let isGeocoding = url.host == "geocoding-api.open-meteo.com"
    let status = !isGeocoding && Self.state.shouldFailForecast ? 503 : 200
    let body = isGeocoding
      ? #"{"results":[{"latitude":4,"longitude":5,"name":"First city","admin1":"Wrong region","country":"Test Country"},{"latitude":1,"longitude":2,"name":"First city","admin1":"Correct region","country":"Test Country"}]}"#
      : #"{"latitude":1.25,"longitude":2.25,"timezone":"Europe/Berlin","utc_offset_seconds":3600,"current":{"time":"2026-03-29T07:15","temperature_2m":15,"weather_code":0,"is_day":0},"daily":{"temperature_2m_max":[18],"temperature_2m_min":[10],"weather_code":[3],"time":["2026-03-29"],"sunrise":["2026-03-29T07:00"],"sunset":["2026-03-29T19:00"]}}"#
    DispatchQueue.global().asyncAfter(deadline: .now() + 0.02) { [self] in
      client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
      client?.urlProtocol(self, didLoad: Data(body.utf8))
      client?.urlProtocolDidFinishLoading(self)
    }
  }
  override func stopLoading() {}
}

private final class WeatherStubLocationManager: CLLocationManager {
  var status: CLAuthorizationStatus = .authorizedAlways
  var locationRequests = 0
  var authorizationRequests = 0
  override var authorizationStatus: CLAuthorizationStatus { status }
  override func requestLocation() { locationRequests += 1 }
  override func requestWhenInUseAuthorization() { authorizationRequests += 1 }
}

@Suite(.serialized) @MainActor
struct WeatherRegressionTests {
  @Test func placeLookupDoesNotReplaceForecastBeforeSelection() async throws {
    WeatherStubURLProtocol.state.reset()
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [WeatherStubURLProtocol.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    let suite = "CreatWall.weather.audit.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let weather = Weather(defaults: defaults, session: session, automaticallyRefresh: false)
    weather.city = "First"
    weather.search()
    try await waitForWeather(weather)
    #expect(weather.forecast == nil)
    #expect(weather.placeChoices.map(\.region) == ["Wrong region · Test Country", "Correct region · Test Country"])
    #expect(WeatherStubURLProtocol.state.requests.count == 1)
  }

  @Test func overcastDrizzleAndUnknownCodesDoNotBorrowSunnyOrRainIcons() {
    #expect(Weather.symbol(3) == "cloud.fill")
    #expect(Weather.symbol(51) == "cloud.drizzle.fill")
    #expect(Weather.symbol(52) == "questionmark.circle")
    #expect(Weather.symbol(98) == "questionmark.circle")
  }

  @Test func allDocumentedWeatherCodesHaveRenderableSymbolsAndExactAlerts() {
    let nonAlertCodes = [0, 1, 2, 3, 45, 48]
    let alertCodes = [51, 53, 55, 56, 57, 61, 63, 65, 66, 67, 71, 73, 75, 77, 80, 81, 82, 85, 86, 95, 96, 97, 99]
    for code in nonAlertCodes + alertCodes {
      for isDay in [true, false] {
        let condition = Weather.condition(code, isDay: isDay)
        #expect(condition.symbol != "questionmark.circle", "WMO code \(code)")
        #expect(NSImage(systemSymbolName: condition.symbol, accessibilityDescription: nil) != nil, "WMO code \(code)")
        #expect(condition.alerts == alertCodes.contains(code), "WMO code \(code)")
      }
    }
    #expect(Weather.symbol(0) == "sun.max.fill")
    #expect(Weather.symbol(0, isDay: false) == "moon.stars.fill")
    #expect(Weather.symbol(2, isDay: false) == "cloud.moon.fill")
    #expect(Weather.description(1) != Weather.description(2))
    #expect(Weather.description(2) != Weather.description(3))
    for code in [-1, 4, 52, 98, 100] {
      #expect(Weather.symbol(code) == "questionmark.circle")
      #expect(!Weather.condition(code).alerts)
    }
  }

  @Test func searchReservesBusyStateBeforeLaunchingAndIgnoresLateLocationCallbacks() async throws {
    WeatherStubURLProtocol.state.reset()
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [WeatherStubURLProtocol.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    let suite = "CreatWall.weather.audit.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let weather = Weather(defaults: defaults, session: session, automaticallyRefresh: false)
    weather.city = "First"
    weather.search()
    #expect(weather.loading)
    weather.search()
    // An unsolicited callback cannot cancel or replace the active city search.
    weather.locationManager(CLLocationManager(), didFailWithError: URLError(.cancelled))
    weather.locationManager(CLLocationManager(), didUpdateLocations: [CLLocation(latitude: 20, longitude: 20)])
    try await waitForWeather(weather)
    #expect(weather.forecast == nil)
    let correct = try #require(weather.placeChoices.last)
    weather.choose(correct)
    try await waitForWeather(weather)
    #expect(!weather.loading && weather.error == nil)
    #expect(weather.forecast?.city == "First city")
    let urls = WeatherStubURLProtocol.state.requests
    try #require(urls.count == 2)
    let forecastQuery = URLComponents(url: urls[1], resolvingAgainstBaseURL: false)?.queryItems
    #expect(forecastQuery?.first(where: { $0.name == "forecast_hours" })?.value == "8")
    #expect(forecastQuery?.first(where: { $0.name == "hourly" })?.value?.components(separatedBy: ",").contains("temperature_2m") == true)
    #expect(forecastQuery?.first(where: { $0.name == "current" })?.value?.components(separatedBy: ",").contains("is_day") == true)
    #expect(URLComponents(url: urls[0], resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "name" })?.value == "First")
    #expect(URLComponents(url: urls[0], resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "count" })?.value == "8")
    let saved = try #require(defaults.data(forKey: "weatherCache"))
    let forecast = try JSONDecoder().decode(Forecast.self, from: saved)
    #expect(forecast.city == "First city")
    #expect(forecast.source == .city)
    #expect(forecast.latitude == 1 && forecast.longitude == 2)
    #expect(forecast.locationTitle == "First city · Correct region · Test Country")
    #expect(forecast.code == 0 && forecast.codes == [3] && forecast.isDay == false)
    let formatter = ISO8601DateFormatter()
    #expect(forecast.validAt == formatter.date(from: "2026-03-29T05:15:00Z"))
    #expect(forecast.sunrise == formatter.date(from: "2026-03-29T05:00:00Z"))
    #expect(forecast.sunset == formatter.date(from: "2026-03-29T17:00:00Z"))
  }

  @Test func compoundChineseLookupIgnoresLateCandidatesAndFetchesOnlySelectedLocation() async throws {
    WeatherStubURLProtocol.state.reset()
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [WeatherStubURLProtocol.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    let suite = "CreatWall.weather.audit.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let requested = WeatherPlace(name: "三台县", region: "四川省 · 绵阳市 · 中国", latitude: 25, longitude: 113)
    let obsolete = WeatherPlace(name: "三台", region: "其他省份 · 中国", latitude: 25, longitude: 115)
    var oldResult: CheckedContinuation<[WeatherPlace], Never>?
    var queries: [String] = []
    let weather = Weather(defaults: defaults, session: session, automaticallyRefresh: false,
                          nativePlaceSearch: { query in
      queries.append(query)
      if query == "先前地点" {
        return await withCheckedContinuation { oldResult = $0 }
      }
      return [requested]
    })
    weather.city = "先前地点"
    weather.search()
    try await waitUntil { oldResult != nil }
    weather.city = "绵阳三台"
    weather.search()
    try await waitForWeather(weather)
    oldResult?.resume(returning: [obsolete])
    await Task.yield()
    #expect(queries == ["先前地点", "绵阳三台"])
    #expect(weather.placeChoices == [requested])
    weather.choose(obsolete)
    #expect(WeatherStubURLProtocol.state.requests.isEmpty && weather.forecast == nil)
    weather.choose(requested)
    try await waitForWeather(weather)
    #expect(WeatherStubURLProtocol.state.requests.count == 1)
    #expect(weather.forecast?.locationTitle == requested.title)
    #expect(weather.forecast?.longitude == requested.longitude)
  }

  @Test func emptyCountyLookupKeepsOriginalForecastAndFreshnessSeparate() async throws {
    WeatherStubURLProtocol.state.reset()
    let suite = "CreatWall.weather.audit.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let now = Date()
    var prior = Forecast(city: "Earlier Place", latitude: 1, longitude: 2, temperature: 14, code: 3,
                         high: 17, low: 10, days: [], highs: [], lows: [], codes: [])
    prior.saved = now
    prior.validAt = now
    let cached = try JSONEncoder().encode(prior)
    defaults.set(cached, forKey: "weatherCache")
    let weather = Weather(defaults: defaults, automaticallyRefresh: false, nativePlaceSearch: { _ in [] })
    weather.city = "未匹配区县"
    weather.search()
    try await waitForWeather(weather)
    #expect(weather.searchIssue == L("找不到该地点。请试试完整的市、区县名称，或注明省份、国家。"))
    #expect(weather.error == nil && weather.forecast?.city == "Earlier Place")
    #expect(weather.forecast?.isFresh(at: now) == true)
    #expect(defaults.data(forKey: "weatherCache") == cached)
  }

  @Test func manualRefreshLocatesLegacyDeviceCacheAndIgnoresPreviousManagers() async throws {
    WeatherStubURLProtocol.state.reset()
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [WeatherStubURLProtocol.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    let suite = "CreatWall.weather.audit.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let prior = Forecast(city: "Current location", latitude: 1, longitude: 2,
                         temperature: 14, code: 0, high: 17, low: 10, days: [], highs: [], lows: [], codes: [])
    defaults.set(try JSONEncoder().encode(prior), forKey: "weatherCache")
    let first = WeatherStubLocationManager()
    first.status = .notDetermined
    let second = WeatherStubLocationManager()
    let denied = WeatherStubLocationManager()
    denied.status = .notDetermined
    var managers = [first, second, denied]
    let weather = Weather(defaults: defaults, session: session, automaticallyRefresh: false,
                          locationServicesEnabled: { true }) {
      managers.removeFirst()
    }
    #expect(weather.forecast?.locationSource == .device)
    #expect(weather.forecast?.locationTitle == L("上次定位"))
    #expect(!prior.isFresh(at: Date()))
    #expect(prior.status(at: Date()).contains(L("上次获取的数据")))

    weather.refresh()
    #expect(weather.loading && first.locationRequests == 0 && weather.locationIssue == nil)
    first.status = .authorizedAlways
    weather.locationManagerDidChangeAuthorization(first)
    weather.locationManagerDidChangeAuthorization(first)
    try await waitUntil { first.locationRequests == 1 }
    #expect(weather.loading && first.locationRequests == 1 && first.authorizationRequests == 0)
    #expect(first.desiredAccuracy == kCLLocationAccuracyBest)
    weather.locationManager(first, didFailWithError: URLError(.resourceUnavailable))
    try await waitForWeather(weather)
    #expect(weather.forecast?.latitude == 1 && weather.error != nil)
    #expect(WeatherStubURLProtocol.state.requests.isEmpty)

    weather.refresh()
    weather.locationManagerDidChangeAuthorization(second)
    try await waitUntil { second.locationRequests == 1 }
    weather.locationManager(first, didUpdateLocations: [CLLocation(latitude: 8, longitude: 9)])
    weather.locationManager(first, didFailWithError: URLError(.cancelled))
    let location = CLLocation(coordinate: .init(latitude: 21, longitude: 22), altitude: 0,
                              horizontalAccuracy: 50, verticalAccuracy: -1, timestamp: Date())
    weather.locationManager(second, didUpdateLocations: [location])
    try await waitForWeather(weather)
    #expect(weather.error == nil && second.locationRequests == 1 && second.authorizationRequests == 0)
    let requests = WeatherStubURLProtocol.state.requests
    #expect(requests.count == 1)
    let request = try #require(requests.first)
    let query = URLComponents(url: request, resolvingAgainstBaseURL: false)?.queryItems
    #expect(query?.first(where: { $0.name == "latitude" })?.value == "21.0")
    let saved = try #require(defaults.data(forKey: "weatherCache"))
    let forecast = try JSONDecoder().decode(Forecast.self, from: saved)
    #expect(forecast.source == .device && forecast.latitude == 21 && forecast.locationFixAt == location.timestamp)
    #expect(forecast.locationAccuracy == 50)
    #expect(forecast.locationTitle == L("当前位置"))
    #expect(forecast.locationTitle(at: location.timestamp.addingTimeInterval(1801)) == L("上次定位"))
    #expect(forecast.locationTitle(at: location.timestamp.addingTimeInterval(1799)) == L("当前位置"))
    var outdatedLocation = forecast
    outdatedLocation.locationFixAt = Date().addingTimeInterval(-3600)
    #expect(outdatedLocation.locationTitle == L("上次定位"))

    weather.refresh()
    weather.locationManagerDidChangeAuthorization(denied)
    try await waitForWeather(weather)
    #expect(weather.locationIssue == .authorizationNeeded)
    #expect(denied.authorizationRequests == 0 && denied.locationRequests == 0)
    #expect(WeatherStubURLProtocol.state.requests.count == 1)
  }

  @Test func locationSettingsRecoveryDistinguishesPermissionStatesAndNeverPromptsOnReturn() async throws {
    let suite = "CreatWall.weather.audit.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let disabled = WeatherStubLocationManager()
    disabled.status = .denied
    let denied = WeatherStubLocationManager()
    denied.status = .denied
    let undetermined = WeatherStubLocationManager()
    undetermined.status = .notDetermined
    let restricted = WeatherStubLocationManager()
    restricted.status = .restricted
    let authorized = WeatherStubLocationManager()
    authorized.status = .notDetermined
    let deniedAgain = WeatherStubLocationManager()
    deniedAgain.status = .denied
    let recovered = WeatherStubLocationManager()
    recovered.status = .notDetermined
    var managers = [disabled, denied, undetermined, restricted, authorized, deniedAgain, recovered]
    var servicesEnabled = false
    let weather = Weather(defaults: defaults, automaticallyRefresh: false,
                          locationServicesEnabled: { servicesEnabled }) { managers.removeFirst() }
    weather.locate()
    weather.locationManagerDidChangeAuthorization(disabled)
    try await waitForWeather(weather)
    #expect(weather.locationIssue == .servicesOff && disabled.authorizationRequests == 0)
    weather.returnedFromLocationSettings()
    #expect(managers.count == 6)
    weather.loading = true
    weather.locationSettingsOpened()
    weather.loading = false
    weather.returnedFromLocationSettings()
    #expect(managers.count == 6)
    weather.locationSettingsOpened()
    servicesEnabled = true
    weather.loading = true
    weather.returnedFromLocationSettings()
    #expect(managers.count == 6)
    weather.loading = false
    weather.returnedFromLocationSettings()
    weather.locationManagerDidChangeAuthorization(denied)
    try await waitForWeather(weather)
    #expect(weather.locationIssue == .denied && denied.authorizationRequests == 0)
    weather.locationSettingsOpened()
    weather.returnedFromLocationSettings()
    weather.locationManagerDidChangeAuthorization(undetermined)
    try await waitForWeather(weather)
    #expect(weather.locationIssue == .authorizationNeeded && undetermined.authorizationRequests == 0)
    weather.locate()
    weather.locationManagerDidChangeAuthorization(restricted)
    try await waitForWeather(weather)
    #expect(weather.locationIssue == .restricted && restricted.authorizationRequests == 0)
    weather.locationSettingsOpened()
    weather.returnedFromLocationSettings()
    #expect(managers.count == 3)
    weather.locate()
    weather.locationManagerDidChangeAuthorization(authorized)
    try await waitUntil { authorized.authorizationRequests == 1 }
    authorized.status = .authorizedAlways
    weather.locationManagerDidChangeAuthorization(authorized)
    try await waitUntil { authorized.locationRequests == 1 }
    weather.locationManager(authorized, didFailWithError: URLError(.resourceUnavailable))
    try await waitForWeather(weather)

    weather.locate()
    weather.locationManagerDidChangeAuthorization(deniedAgain)
    try await waitForWeather(weather)
    #expect(weather.locationIssue == .denied)
    weather.locationSettingsOpened()
    weather.returnedFromLocationSettings()
    #expect(weather.loading && recovered.locationRequests == 0)
    recovered.status = .authorizedAlways
    weather.locationManagerDidChangeAuthorization(recovered)
    weather.returnedFromLocationSettings()
    try await waitUntil { recovered.locationRequests == 1 }
    #expect(recovered.authorizationRequests == 0 && managers.isEmpty)
    weather.locationManager(recovered, didFailWithError: URLError(.resourceUnavailable))
    try await waitForWeather(weather)
  }

  @Test func cityRefreshFailurePreservesLastDataAndDoesNotRequestALocation() async throws {
    WeatherStubURLProtocol.state.reset()
    WeatherStubURLProtocol.state.failForecast()
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [WeatherStubURLProtocol.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    let suite = "CreatWall.weather.audit.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let now = Date()
    var prior = Forecast(city: "First city", latitude: 1, longitude: 2,
                         temperature: 14, code: 3, high: 17, low: 10, days: [], highs: [], lows: [], codes: [])
    prior.source = .city
    prior.saved = now
    prior.validAt = now.addingTimeInterval(-900)
    let cached = try JSONEncoder().encode(prior)
    defaults.set(cached, forKey: "weatherCache")
    let weather = Weather(defaults: defaults, session: session, automaticallyRefresh: false) {
      Issue.record("A city refresh must not acquire a device location")
      return WeatherStubLocationManager()
    }
    #expect(prior.isFresh(at: now))
    #expect(!prior.isFresh(at: now.addingTimeInterval(3600)))
    #expect(!prior.status(at: now).contains(L("上次获取的数据")))
    weather.refresh()
    try await waitForWeather(weather)
    #expect(weather.error != nil)
    #expect(weather.forecast?.code == 3)
    #expect(defaults.data(forKey: "weatherCache") == cached)
    #expect(weather.forecast?.status(at: now, refreshFailed: weather.error != nil).contains(L("上次获取的数据")) == true)
    #expect(WeatherStubURLProtocol.state.requests.count == 1)
  }

  private func waitForWeather(_ weather: Weather) async throws {
    try await waitUntil { !weather.loading }
  }

  private func waitUntil(_ condition: () -> Bool) async throws {
    let deadline = Date().addingTimeInterval(3)
    while !condition() && Date() < deadline { try await Task.sleep(for: .milliseconds(10)) }
    try #require(condition())
  }
}
