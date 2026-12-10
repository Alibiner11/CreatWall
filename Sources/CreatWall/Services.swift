import AVFoundation
import AppKit
import CoreLocation
import Darwin
import IOKit.ps
import ImageIO
import MapKit
import SwiftUI
import UserNotifications
import os

struct ApplicationItem: Identifiable {
  var id: String { url.path }
  let name: String
  let url: URL
  let icon: NSImage
}
@MainActor final class AppCatalog: ObservableObject {
  @Published var apps: [ApplicationItem] = []
  @Published var loading = false
  @Published var error: String?
  func scan() {
    guard !loading else { return }
    loading = true
    Task {
      let urls = await Task.detached { () -> [URL] in
        let fm = FileManager.default
        let roots = [
          "/Applications", "/System/Applications", "/System/Applications/Utilities",
          NSHomeDirectory() + "/Applications",
        ]
        var found = Set<URL>()
        for root in roots {
          guard
            let e = fm.enumerator(
              at: URL(fileURLWithPath: root), includingPropertiesForKeys: [.isDirectoryKey],
              options: [.skipsHiddenFiles, .skipsPackageDescendants])
          else { continue }
          for case let u as URL in e {
            if u.pathExtension == "app" {
              found.insert(u)
              e.skipDescendants()
            }
          }
        }
        return Array(found)
      }.value
      apps = urls.map { u in
        let b = Bundle(url: u)
        return ApplicationItem(
          name: (b?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (b?.object(forInfoDictionaryKey: "CFBundleName") as? String)
              ?? u.deletingPathExtension().lastPathComponent,
          url: u, icon: NSWorkspace.shared.icon(forFile: u.path))
      }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
      loading = false
    }
  }
  func open(_ app: ApplicationItem, onSuccess: (() -> Void)? = nil) {
    NSWorkspace.shared.openApplication(at: app.url, configuration: NSWorkspace.OpenConfiguration())
    { [weak self] _, error in
      Task { @MainActor in
        if let error { self?.error = error.localizedDescription }
        else { onSuccess?() }
      }
    }
  }
}
@MainActor final class Metrics: ObservableObject {
  @Published var cpu = 0.0
  @Published var memory = 0.0
  @Published var disk = 0.0
  @Published var freeGB = 0.0
  @Published var battery: Int?
  @Published var charging = false
  @Published var onExternalPower = false
  @Published var minutesToFull: Int?
  @Published var upload = 0.0
  @Published var download = 0.0
  private var previousCPU: (UInt64, UInt64)?
  private var previousNetwork: (UInt64, UInt64, Date)?
  private var timer: Timer?
  init() {
    sample()
    let sampling = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.sample() }
    }
    timer = sampling
    RunLoop.main.add(sampling, forMode: .common)
  }
  func sample() {
    var info = host_cpu_load_info()
    var count = mach_msg_type_number_t(
      MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
    let result = withUnsafeMutablePointer(to: &info) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
      }
    }
    if result == KERN_SUCCESS {
      let t = info.cpu_ticks
      let idle = UInt64(t.2)
      let total = UInt64(t.0) + UInt64(t.1) + idle + UInt64(t.3)
      if let p = previousCPU, total > p.0, idle >= p.1 {
        cpu = 100 * (1 - Double(idle - p.1) / Double(total - p.0))
      }
      previousCPU = (total, idle)
    }
    var vm = vm_statistics64()
    var vmcount = mach_msg_type_number_t(
      MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
    let vr = withUnsafeMutablePointer(to: &vm) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(vmcount)) {
        host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &vmcount)
      }
    }
    if vr == KERN_SUCCESS {
      let used = Double(vm.active_count) + Double(vm.wire_count) + Double(vm.compressor_page_count)
      memory = min(
        100,
        used * Double(vm_kernel_page_size) / Double(ProcessInfo.processInfo.physicalMemory) * 100)
    }
    if let attrs = try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory()),
      let total = attrs[.systemSize] as? NSNumber, let free = attrs[.systemFreeSize] as? NSNumber,
      total.doubleValue > 0
    {
      disk = (1 - free.doubleValue / total.doubleValue) * 100
      freeGB = free.doubleValue / 1_073_741_824
    }
    battery = nil
    charging = false
    onExternalPower = false
    minutesToFull = nil
    if let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
      let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef]
    {
      battery = nil
      for source in sources {
        if let d = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue()
          as? [String: Any], let c = d[kIOPSCurrentCapacityKey] as? Int,
          let m = d[kIOPSMaxCapacityKey] as? Int, m > 0
        {
          battery = Int(Double(c) / Double(m) * 100)
          charging = (d[kIOPSIsChargingKey] as? Bool) ?? false
          onExternalPower = d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
          if let minutes = d[kIOPSTimeToFullChargeKey] as? Int, minutes > 0 { minutesToFull = minutes }
          break
        }
      }
    }
    var head: UnsafeMutablePointer<ifaddrs>?
    var up: UInt64 = 0
    var down: UInt64 = 0
    if getifaddrs(&head) == 0 {
      defer { freeifaddrs(head) }
      var p = head
      var seen = Set<String>()
      while let entry = p {
        let v = entry.pointee
        let name = String(cString: v.ifa_name)
        if v.ifa_addr?.pointee.sa_family == UInt8(AF_LINK), !name.hasPrefix("lo"),
          !name.hasPrefix("utun"), !seen.contains(name), let raw = v.ifa_data
        {
          let d = raw.assumingMemoryBound(to: if_data.self).pointee
          up += UInt64(d.ifi_obytes)
          down += UInt64(d.ifi_ibytes)
          seen.insert(name)
        }
        p = v.ifa_next
      }
    }
    let now = Date()
    if let old = previousNetwork {
      let dt = now.timeIntervalSince(old.2)
      if dt > 0, up >= old.0, down >= old.1 {
        upload = Double(up - old.0) / dt
        download = Double(down - old.1) / dt
      }
    }
    previousNetwork = (up, down, now)
  }
  static func rate(_ v: Double) -> String {
    v > 1_048_576
      ? String(format: "%.1f MB/s", v / 1_048_576) : String(format: "%.0f KB/s", v / 1024)
  }
}
@MainActor final class FocusClock: ObservableObject {
  @Published var countdown = Countdown(remaining: 1500)
  @Published var stage = 0
  @Published var round = 0
  @Published var task = L("专注工作")
  @Published var message = L("待开始")
  @Published private(set) var completed = false
  private var timer: Timer?
  private var sleepObserver: NSObjectProtocol?
  weak var store: Store?
  private var plannedMinutes = 25
  init(store: Store) {
    self.store = store
    plannedMinutes = store.data.settings.focusMinutes
    countdown.remaining = Double(plannedMinutes) * 60
    timer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.tick() }
    }
    sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
    ) { [weak self] _ in
      Task { @MainActor in
        if self?.countdown.running == true {
          self?.countdown.pause(at: Date())
          self?.message = L("电脑睡眠，已暂停")
        }
      }
    }
  }
  var text: String {
    let s = completed ? 0 : Int(ceil(countdown.seconds(at: Date())))
    return (s / 60).formatted(
      .number.locale(Localization.locale).precision(.integerLength(2)).grouping(.never)) + ":"
      + (s % 60).formatted(
        .number.locale(Localization.locale).precision(.integerLength(2)).grouping(.never))
  }
  var fraction: Double { completed ? 1 : 1 - countdown.seconds(at: Date()) / Double(max(1, plannedMinutes) * 60) }
  func toggle() {
    if countdown.running {
      countdown.pause(at: Date())
      message = L("已暂停")
    } else {
      if countdown.remaining <= 0 { reset() }
      completed = false
      countdown.start(at: Date())
      message = stage == 0 ? L("专注中") : L("休息中")
    }
  }
  func reset() {
    completed = false
    plannedMinutes =
      stage == 0
      ? store?.data.settings.focusMinutes ?? 25
      : stage == 1 ? store?.data.settings.shortBreak ?? 5 : store?.data.settings.longBreak ?? 15
    countdown = Countdown(remaining: Double(plannedMinutes) * 60)
    message = L("待开始")
  }
  func tick() {
    guard countdown.running else { return }
    if countdown.seconds(at: Date()) <= 0 { finish(record: true) } else { objectWillChange.send() }
  }
  func finish(record: Bool) {
    if stage == 0 {
      if record {
        store?.data.focusSessions.append(FocusSession(task: task, minutes: plannedMinutes))
      }
      round += 1
      stage = round % max(1, store?.data.settings.rounds ?? 4) == 0 ? 2 : 1
    } else {
      stage = 0
    }
    reset()
    completed = record
    message = L("阶段已完成")
    if store?.data.settings.autoStart == true { toggle() }
  }
  var todayMinutes: Int {
    store?.data.focusSessions.filter { Localization.calendar.isDateInToday($0.date) }.reduce(0) {
      $0 + $1.minutes
    } ?? 0
  }
}
struct ForecastHour: Codable {
  var date: Date
  var temperature: Double
}
enum ForecastSource: String, Codable {
  case city, device

  private static let legacyDeviceLabels = Set(Localization.languages.compactMap { language in
    Localization.bundle.url(forResource: language, withExtension: "lproj")
      .flatMap(Bundle.init(url:))?
      .localizedString(forKey: "当前位置", value: nil, table: nil)
  } + ["当前位置"])

  static func legacySource(for city: String) -> ForecastSource {
    legacyDeviceLabels.contains(city) ? .device : .city
  }
}
struct WeatherPlace: Hashable {
  let name: String
  let region: String
  let latitude: Double
  let longitude: Double

  var title: String { region.isEmpty ? name : name + " · " + region }
}

enum WeatherLocationIssue: Equatable {
  case servicesOff, denied, restricted, authorizationNeeded

  var message: String {
    switch self {
    case .servicesOff: L("系统定位服务已关闭。")
    case .denied: L("CreatWall 未获定位权限。")
    case .restricted: L("定位受系统限制。")
    case .authorizationNeeded: L("请先允许 CreatWall 使用定位。")
    }
  }

  var offersSettings: Bool { self == .servicesOff || self == .denied }
}

struct Forecast: Codable {
  static let refreshInterval: TimeInterval = 1800

  var city: String
  var latitude: Double
  var longitude: Double
  var temperature: Double
  var code: Int
  var high: Double
  var low: Double
  var days: [String]
  var highs: [Double]
  var lows: [Double]
  var codes: [Int]
  var saved = Date()
  var humidity: Double? = nil
  var windSpeed: Double? = nil
  var windDirection: Double? = nil
  var uvIndex: Double? = nil
  var sunrise: Date? = nil
  var sunset: Date? = nil
  var pressure: Double? = nil
  var visibility: Double? = nil
  var apparentTemperature: Double? = nil
  var precipitationProbability: Double? = nil
  var timeZoneIdentifier: String? = nil
  var hours: [ForecastHour]? = nil
  var source: ForecastSource? = nil
  var validAt: Date? = nil
  var isDay: Bool? = nil
  var locationFixAt: Date? = nil
  var locationAccuracy: Double? = nil
  var placeRegion: String? = nil

  var locationSource: ForecastSource { source ?? .legacySource(for: city) }
  var locationTitle: String { locationTitle(at: Date()) }

  func locationTitle(at date: Date) -> String {
    guard locationSource == .device else {
      guard let placeRegion, !placeRegion.isEmpty else { return city }
      return city + " · " + placeRegion
    }
    if let locationFixAt, (0...Self.refreshInterval).contains(date.timeIntervalSince(locationFixAt)) {
      return L("当前位置")
    }
    return L("上次定位")
  }

  func isFresh(at date: Date) -> Bool {
    guard let validAt else { return false }
    // A current model sample can precede the start of a refresh by one 15-minute interval.
    return (0...Self.refreshInterval).contains(date.timeIntervalSince(saved))
      && (0...(Self.refreshInterval + 900)).contains(date.timeIntervalSince(validAt))
  }

  func status(at date: Date, refreshFailed: Bool = false) -> String {
    let format = Date.FormatStyle(date: .abbreviated, time: .shortened, locale: Localization.locale,
                                  timeZone: timeZoneIdentifier.flatMap(TimeZone.init(identifier:)) ?? .current)
    var details: [String] = []
    if refreshFailed || !isFresh(at: date) { details.append(L("上次获取的数据")) }
    if let validAt { details.append(L("天气时间 {0}", validAt.formatted(format))) }
    details.append(L("更新于 {0}", saved.formatted(format)))
    if locationSource == .device, let locationFixAt {
      details.append(L("定位于 {0}", locationFixAt.formatted(format)))
      if let locationAccuracy {
        let accuracy = Measurement(value: locationAccuracy, unit: UnitLength.meters)
          .formatted(.measurement(width: .abbreviated, usage: .road).locale(Localization.locale))
        details.append(L("定位误差约 {0}", accuracy))
      }
    }
    return details.joined(separator: " · ")
  }

  static func decodeResponse(_ data: Data, city: String, latitude: Double, longitude: Double) throws -> Forecast {
    let j = try JSONSerialization.jsonObject(with: data) as? [String: Any]
    guard let c = j?["current"] as? [String: Any], let daily = j?["daily"] as? [String: Any],
      let t = c["temperature_2m"] as? Double, let code = c["weather_code"] as? Int,
      let highs = daily["temperature_2m_max"] as? [Double], let lows = daily["temperature_2m_min"] as? [Double],
      let codes = daily["weather_code"] as? [Int], let days = daily["time"] as? [String],
      let high = highs.first, let low = lows.first
    else { throw URLError(.cannotParseResponse) }
    let hourly = j?["hourly"] as? [String: Any]
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = (j?["timezone"] as? String).flatMap(TimeZone.init(identifier:))
      ?? TimeZone(secondsFromGMT: j?["utc_offset_seconds"] as? Int ?? 0)
    formatter.dateFormat = "yyyy-MM-dd'T'HH:mm"
    var f = Forecast(city: city, latitude: latitude, longitude: longitude, temperature: t, code: code,
                     high: high, low: low, days: days, highs: highs, lows: lows, codes: codes)
    f.humidity = c["relative_humidity_2m"] as? Double
    f.windSpeed = c["wind_speed_10m"] as? Double
    f.windDirection = c["wind_direction_10m"] as? Double
    f.pressure = c["surface_pressure"] as? Double
    f.apparentTemperature = c["apparent_temperature"] as? Double
    f.validAt = (c["time"] as? String).flatMap { formatter.date(from: $0) }
    if let isDay = c["is_day"] as? Int, isDay == 0 || isDay == 1 { f.isDay = isDay == 1 }
    f.uvIndex = (hourly?["uv_index"] as? [Double])?.first
    f.sunrise = (daily["sunrise"] as? [String])?.first.flatMap { formatter.date(from: $0) }
    f.sunset = (daily["sunset"] as? [String])?.first.flatMap { formatter.date(from: $0) }
    f.visibility = (hourly?["visibility"] as? [Double])?.first
    f.precipitationProbability = (hourly?["precipitation_probability"] as? [Double])?.first
    f.timeZoneIdentifier = formatter.timeZone.identifier
    if let times = hourly?["time"] as? [String], let temperatures = hourly?["temperature_2m"] as? [Double?] {
      f.hours = zip(times, temperatures).compactMap { time, temperature in
        guard let date = formatter.date(from: time), let temperature, temperature.isFinite else { return nil }
        return ForecastHour(date: date, temperature: temperature)
      }
    }
    return f
  }
}
@MainActor final class Weather: NSObject, ObservableObject, CLLocationManagerDelegate {
  @Published var forecast: Forecast?
  @Published var city = "" {
    didSet {
      guard city != oldValue else { return }
      if let placeTask {
        placeTask.cancel()
        self.placeTask = nil
        loading = false
      }
      placeChoices = []
      searchIssue = nil
      retryLocationOnReturn = false
    }
  }
  @Published var loading = false
  @Published var error: String?
  @Published private(set) var placeChoices: [WeatherPlace] = []
  @Published private(set) var searchIssue: String?
  @Published private(set) var locationIssue: WeatherLocationIssue?
  private var placeTask: Task<Void, Never>?
  private let makeLocationManager: () -> CLLocationManager
  private let locationServicesEnabled: () async -> Bool
  private let nativePlaceSearch: (String) async throws -> [WeatherPlace]
  private var locationManager: CLLocationManager?
  private var locationMayPrompt = false
  private var checkingLocationServices = false
  private var requestedAuthorization = false
  private var requestedLocation = false
  private var retryLocationOnReturn = false
  private var refreshTimer: Timer?
  private let defaults: UserDefaults
  private let session: URLSession
  override convenience init() { self.init(defaults: .standard) }
  init(defaults: UserDefaults, session: URLSession = .shared, automaticallyRefresh: Bool = true,
       locationServicesEnabled: @escaping () async -> Bool = {
         await Task.detached { CLLocationManager.locationServicesEnabled() }.value
       },
       nativePlaceSearch: ((String) async throws -> [WeatherPlace])? = nil,
       makeLocationManager: @escaping () -> CLLocationManager = { CLLocationManager() }) {
    self.defaults = defaults
    self.session = session
    self.makeLocationManager = makeLocationManager
    self.locationServicesEnabled = locationServicesEnabled
    self.nativePlaceSearch = nativePlaceSearch ?? Self.nativePlaces
    super.init()
    if let d = defaults.data(forKey: "weatherCache"),
      let f = try? JSONDecoder().decode(Forecast.self, from: d)
    {
      forecast = f
      if f.locationSource == .city { city = f.city }
      if automaticallyRefresh && (!f.isFresh(at: Date()) || f.isDay == nil || f.humidity == nil || f.hours == nil) {
        Task { [weak self] in self?.refreshSavedForecast() }
      }
    }
    guard automaticallyRefresh else { return }
    refreshTimer = Timer.scheduledTimer(withTimeInterval: Forecast.refreshInterval, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.refreshSavedForecast() }
    }
  }
  deinit { refreshTimer?.invalidate() }

  func locate() { locate(allowPrompt: true) }

  func locationSettingsOpened() {
    guard !loading else { return }
    retryLocationOnReturn = locationIssue?.offersSettings == true
  }

  func returnedFromLocationSettings() {
    guard retryLocationOnReturn, !loading else { return }
    retryLocationOnReturn = false
    locate(allowPrompt: false)
  }

  func refresh() {
    guard let forecast, !loading else { return }
    retryLocationOnReturn = false
    if forecast.locationSource == .device {
      locate(allowPrompt: false)
    } else {
      refreshSavedForecast()
    }
  }

  private func locate(allowPrompt: Bool) {
    guard !loading else { return }
    retryLocationOnReturn = false
    let manager = makeLocationManager()
    loading = true
    error = nil
    searchIssue = nil
    placeChoices = []
    locationIssue = nil
    locationManager = manager
    locationMayPrompt = allowPrompt
    checkingLocationServices = false
    requestedAuthorization = false
    requestedLocation = false
    // The delegate's initial notification arrives after Core Location resolves TCC.
    manager.delegate = self
  }
  nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    Task { @MainActor in self.authorizationChanged(manager) }
  }
  private func authorizationChanged(_ manager: CLLocationManager) {
    guard locationManager === manager else { return }
    switch manager.authorizationStatus {
    case .authorizedAlways:
      guard !requestedLocation else { return }
      requestedLocation = true
      manager.desiredAccuracy = kCLLocationAccuracyBest
      manager.requestLocation()
    case .restricted:
      finishLocation(.restricted)
    case .denied, .notDetermined:
      guard !checkingLocationServices,
            manager.authorizationStatus != .notDetermined || !requestedAuthorization else { return }
      checkingLocationServices = true
      Task {
        let enabled = await locationServicesEnabled()
        guard locationManager === manager else { return }
        checkingLocationServices = false
        switch manager.authorizationStatus {
        case .authorizedAlways, .restricted:
          authorizationChanged(manager)
        default:
          if !enabled {
            finishLocation(.servicesOff)
          } else if manager.authorizationStatus == .denied {
            finishLocation(.denied)
          } else if locationMayPrompt && manager.authorizationStatus == .notDetermined {
            requestedAuthorization = true
            manager.requestWhenInUseAuthorization()
          } else {
            finishLocation(.authorizationNeeded)
          }
        }
      }
    @unknown default:
      finishLocation(.authorizationNeeded)
    }
  }

  private func finishLocation(_ issue: WeatherLocationIssue) {
    locationManager = nil
    loading = false
    locationIssue = issue
  }
  nonisolated func locationManager(
    _ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]
  ) {
    Task { @MainActor in
      guard self.locationManager === manager, self.requestedLocation else { return }
      self.locationManager = nil
      defer { self.loading = false }
      guard let location = locations.last,
        CLLocationCoordinate2DIsValid(location.coordinate),
        location.horizontalAccuracy.isFinite, location.horizontalAccuracy >= 0,
        abs(location.timestamp.timeIntervalSinceNow) <= 1200
      else {
        self.error = L("未获得有效的位置。")
        return
      }
      do {
        try await self.loadForecast(lat: location.coordinate.latitude, lon: location.coordinate.longitude,
                                    name: L("当前位置"), source: .device, locationFixAt: location.timestamp,
                                    locationAccuracy: location.horizontalAccuracy)
      } catch { self.error = error.localizedDescription }
    }
  }
  nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    Task { @MainActor in
      guard self.locationManager === manager else { return }
      if (error as? CLError)?.code == .denied || manager.authorizationStatus == .denied {
        let enabled = await self.locationServicesEnabled()
        guard self.locationManager === manager else { return }
        self.finishLocation(enabled ? .denied : .servicesOff)
        return
      }
      self.locationManager = nil
      self.loading = false
      self.error = error.localizedDescription
    }
  }
  func search() {
    guard !loading else { return }
    let q = city.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !q.isEmpty else { return }
    retryLocationOnReturn = false
    placeChoices = []
    searchIssue = nil
    loading = true
    placeTask = Task {
      defer { finishPlaceTask() }
      do {
        let places = try await (q.range(of: #"\p{Han}"#, options: .regularExpression) == nil
          ? meteoPlaces(q) : nativePlaceSearch(q))
        try Task.checkCancellation()
        var seen: Set<WeatherPlace> = []
        placeChoices = Array(places.filter {
          !$0.name.isEmpty && CLLocationCoordinate2DIsValid(.init(latitude: $0.latitude, longitude: $0.longitude))
            && seen.insert($0).inserted
        }.prefix(8))
        if placeChoices.isEmpty { searchIssue = L("找不到该地点。请试试完整的市、区县名称，或注明省份、国家。") }
      } catch {
        if !Task.isCancelled { searchIssue = error.localizedDescription }
      }
    }
  }

  func choose(_ place: WeatherPlace) {
    guard !loading, placeChoices.contains(place) else { return }
    retryLocationOnReturn = false
    loading = true
    searchIssue = nil
    placeTask = Task {
      defer { finishPlaceTask() }
      do {
        try Task.checkCancellation()
        try await loadForecast(lat: place.latitude, lon: place.longitude, name: place.name,
                               source: .city, placeRegion: place.region)
        placeChoices = []
        locationIssue = nil
        error = nil
      } catch {
        if !Task.isCancelled { searchIssue = error.localizedDescription }
      }
    }
  }

  private func finishPlaceTask() {
    guard !Task.isCancelled else { return }
    placeTask = nil
    loading = false
  }

  private func meteoPlaces(_ query: String) async throws -> [WeatherPlace] {
    var c = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
    c.queryItems = [
      .init(name: "name", value: query), .init(name: "count", value: "8"),
      .init(name: "language", value: String(Localization.language.prefix(2))),
    ]
    let data = try await request(c.url!)
    let response = try JSONSerialization.jsonObject(with: data) as? [String: Any]
    return (response?["results"] as? [[String: Any]] ?? []).compactMap { row in
      guard let name = row["name"] as? String, let lat = row["latitude"] as? Double,
            let lon = row["longitude"] as? Double else { return nil }
      let region = Self.placeRegion(name: name, components: ["admin1", "admin2", "admin3", "admin4", "country"].map {
        row[$0] as? String
      })
      return WeatherPlace(name: name, region: region, latitude: lat, longitude: lon)
    }
  }

  private static func nativePlaces(_ query: String) async throws -> [WeatherPlace] {
    let request = MKLocalSearch.Request(naturalLanguageQuery: query)
    request.resultTypes = .address
    let search = MKLocalSearch(request: request)
    do {
      let response = try await withTaskCancellationHandler {
        try await search.start()
      } onCancel: {
        Task { @MainActor in search.cancel() }
      }
      return response.mapItems.compactMap { item in
        guard let name = item.name else { return nil }
        let coordinate: CLLocationCoordinate2D
        let region: String
        if #available(macOS 26, *) {
          coordinate = item.location.coordinate
          region = item.addressRepresentations?.fullAddress(includingRegion: true, singleLine: true)
            ?? item.address?.fullAddress ?? ""
        } else {
          let p = item.placemark
          coordinate = p.coordinate
          region = placeRegion(name: name, components: [
            p.administrativeArea, p.subAdministrativeArea, p.locality, p.subLocality, p.country,
          ])
        }
        return WeatherPlace(name: name, region: region, latitude: coordinate.latitude, longitude: coordinate.longitude)
      }
    } catch let error as MKError where error.code == .placemarkNotFound {
      return []
    }
  }

  private static func placeRegion(name: String, components: [String?]) -> String {
    var seen: Set<String> = [name]
    return components.compactMap { $0 }.filter { !$0.isEmpty && seen.insert($0).inserted }.joined(separator: " · ")
  }
  private func request(_ url: URL, cachePolicy: URLRequest.CachePolicy = .useProtocolCachePolicy) async throws -> Data {
    var r = URLRequest(url: url, cachePolicy: cachePolicy)
    r.timeoutInterval = 20
    let (d, response) = try await session.data(for: r)
    guard let h = response as? HTTPURLResponse, (200..<300).contains(h.statusCode) else {
      throw URLError(.badServerResponse)
    }
    return d
  }
  private func refreshSavedForecast() {
    guard let forecast, !loading, !retryLocationOnReturn else { return }
    loading = true
    error = nil
    Task {
      defer { loading = false }
      do {
        try await loadForecast(lat: forecast.latitude, lon: forecast.longitude, name: forecast.city,
                               source: forecast.locationSource, locationFixAt: forecast.locationFixAt,
                               locationAccuracy: forecast.locationAccuracy, placeRegion: forecast.placeRegion)
      } catch { self.error = error.localizedDescription }
    }
  }
  private func loadForecast(lat: Double, lon: Double, name: String, source: ForecastSource,
                            locationFixAt: Date? = nil, locationAccuracy: Double? = nil,
                            placeRegion: String? = nil) async throws {
    var u = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
    u.queryItems = [
      .init(name: "latitude", value: String(lat)), .init(name: "longitude", value: String(lon)),
      .init(name: "current", value: "temperature_2m,weather_code,is_day,relative_humidity_2m,wind_speed_10m,wind_direction_10m,surface_pressure,apparent_temperature"),
      .init(name: "hourly", value: "temperature_2m,visibility,precipitation_probability,uv_index"),
      .init(name: "daily", value: "temperature_2m_max,temperature_2m_min,weather_code,sunrise,sunset"),
      .init(name: "wind_speed_unit", value: "ms"),
      .init(name: "forecast_hours", value: "8"),
      .init(name: "timezone", value: "auto"),
    ]
    let data = try await request(u.url!, cachePolicy: .reloadIgnoringLocalCacheData)
    try Task.checkCancellation()
    var f = try Forecast.decodeResponse(data, city: name, latitude: lat, longitude: lon)
    f.source = source
    f.locationFixAt = locationFixAt
    f.locationAccuracy = locationAccuracy
    f.placeRegion = placeRegion
    defaults.set(try JSONEncoder().encode(f), forKey: "weatherCache")
    forecast = f
  }
  static func condition(_ code: Int, isDay: Bool? = nil) -> (label: String, symbol: String, alerts: Bool) {
    let partlyCloudy = isDay == false ? "cloud.moon.fill" : "cloud.sun.fill"
    switch code {
    case 0: return (L("晴"), isDay == false ? "moon.stars.fill" : "sun.max.fill", false)
    case 1: return (L("大致晴朗"), partlyCloudy, false)
    case 2: return (L("多云"), partlyCloudy, false)
    case 3: return (L("阴"), "cloud.fill", false)
    case 45: return (L("雾"), "cloud.fog.fill", false)
    case 48: return (L("冻雾"), "cloud.fog.fill", false)
    case 51, 53, 55: return (L("毛毛雨"), "cloud.drizzle.fill", true)
    case 56, 57: return (L("冻毛毛雨"), "cloud.sleet.fill", true)
    case 61, 63: return (L("雨"), "cloud.rain.fill", true)
    case 65: return (L("大雨"), "cloud.heavyrain.fill", true)
    case 66, 67: return (L("冻雨"), "cloud.sleet.fill", true)
    case 71, 73, 75: return (L("雪"), "cloud.snow.fill", true)
    case 77: return (L("雪粒"), "cloud.snow.fill", true)
    case 80, 81: return (L("阵雨"), "cloud.rain.fill", true)
    case 82: return (L("强阵雨"), "cloud.heavyrain.fill", true)
    case 85, 86: return (L("阵雪"), "cloud.snow.fill", true)
    case 95: return (L("雷雨"), "cloud.bolt.rain.fill", true)
    case 97: return (L("强雷暴"), "cloud.bolt.rain.fill", true)
    case 96, 99: return (L("雷暴伴冰雹"), "cloud.hail.fill", true)
    default: return (L("天气未知"), "questionmark.circle", false)
    }
  }
  static func symbol(_ code: Int, isDay: Bool? = nil) -> String { condition(code, isDay: isDay).symbol }
  static func description(_ code: Int) -> String { condition(code).label }
}
@MainActor final class Camera: ObservableObject {
  @Published var active = false
  @Published var starting = false
  @Published var error: String?
  let session = AVCaptureSession()
  // SwiftUI can retain a removed surface. Keep one preview connection per camera.
  lazy var previewLayer = AVCaptureVideoPreviewLayer(session: session)
  private let queue = DispatchQueue(label: "CreatWall.camera")
  private var generation = UUID()
  func start() {
    guard !active, !starting else { return }
    let token = UUID()
    generation = token
    starting = true
    error = nil
    Logger(subsystem: "com.creatwall.desktop", category: "camera").info("camera start requested")
    Task {
      let allowed = await AVCaptureDevice.requestAccess(for: .video)
      guard generation == token else { return }
      guard allowed else {
        starting = false
        error = L("摄像头未授权，请在系统设置中允许后重试。")
        return
      }
      let s = session
      queue.async {
        if s.inputs.isEmpty {
          guard let d = AVCaptureDevice.default(for: .video),
            let input = try? AVCaptureDeviceInput(device: d), s.canAddInput(input)
          else {
            Task { @MainActor in
              guard self.generation == token else { return }
              self.starting = false
              self.error = L("没有可用摄像头")
            }
            return
          }
          s.beginConfiguration()
          s.sessionPreset = .medium
          s.addInput(input)
          s.commitConfiguration()
        }
        s.startRunning()
        let running = s.isRunning
        Logger(subsystem: "com.creatwall.desktop", category: "camera").info("camera session running=\(running)")
        Task { @MainActor in
          guard self.generation == token else { return }
          self.starting = false
          self.active = running
          if !running { self.error = L("没有可用摄像头") }
        }
      }
    }
  }
  func stop() {
    generation = UUID()
    let s = session
    queue.async {
      s.stopRunning()
      Logger(subsystem: "com.creatwall.desktop", category: "camera").info("camera session stopped")
    }
    active = false
    starting = false
  }
}
final class CameraSurface: NSView {
  private(set) var preview: AVCaptureVideoPreviewLayer?
  func attach(_ preview: AVCaptureVideoPreviewLayer, cornerRadius: CGFloat) {
    wantsLayer = true
    layer?.cornerRadius = cornerRadius
    layer?.cornerCurve = .continuous
    layer?.masksToBounds = true
    if self.preview !== preview { detach(); self.preview = preview }
    if preview.superlayer !== layer {
      preview.removeFromSuperlayer()
      layer?.addSublayer(preview)
    }
    preview.videoGravity = .resizeAspectFill
    needsLayout = true
  }
  func detach() {
    // An older SwiftUI surface may be dismantled after its replacement mounts.
    if preview?.superlayer === layer { preview?.removeFromSuperlayer() }
    preview = nil
  }
  override func layout() {
    super.layout()
    guard let preview, preview.superlayer === layer else { return }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    preview.frame = bounds
    CATransaction.commit()
    if let connection = preview.connection, connection.isVideoMirroringSupported {
      connection.automaticallyAdjustsVideoMirroring = false
      connection.isVideoMirrored = true
    }
  }
}
struct CameraPreview: NSViewRepresentable {
  let previewLayer: AVCaptureVideoPreviewLayer
  let cornerRadius: CGFloat
  func makeNSView(context: Context) -> CameraSurface {
    let view = CameraSurface()
    view.attach(previewLayer, cornerRadius: cornerRadius)
    return view
  }
  func updateNSView(_ view: CameraSurface, context: Context) {
    view.attach(previewLayer, cornerRadius: cornerRadius)
  }
  static func dismantleNSView(_ view: CameraSurface, coordinator: ()) { view.detach() }
}
@MainActor enum PhotoCache {
  static let images: NSCache<NSString, NSImage> = {
    let cache = NSCache<NSString, NSImage>()
    cache.totalCostLimit = 40 * 1024 * 1024
    cache.countLimit = 30
    return cache
  }()
  static func image(for photo: PhotoItem) async throws -> NSImage? {
    let key = photo.id.uuidString as NSString
    if let image = images.object(forKey: key) { return image }
    let bookmark = photo.bookmark
    let thumbnail = try await Task.detached { () -> CGImage? in
      var stale = false
      let url = try URL(
        resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI], relativeTo: nil,
        bookmarkDataIsStale: &stale)
      let access = url.startAccessingSecurityScopedResource()
      defer { if access { url.stopAccessingSecurityScopedResource() } }
      guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
      return CGImageSourceCreateThumbnailAtIndex(
        source, 0,
        [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceCreateThumbnailWithTransform: true,
          kCGImageSourceThumbnailMaxPixelSize: 1000,
        ] as CFDictionary)
    }.value
    guard let thumbnail else { return nil }
    let image = NSImage(cgImage: thumbnail, size: .zero)
    images.setObject(image, forKey: key, cost: thumbnail.bytesPerRow * thumbnail.height)
    return image
  }
}
@MainActor final class Shortcuts: ObservableObject {
  @Published var names: [String] = []
  @Published var busy = false
  @Published var message = ""
  @Published var running: String?
  func list() {
    guard !busy else { return }
    busy = true
    Task {
      let result = await Self.command(["list"])
      names = result.0 == 0 ? result.1.split(separator: "\n").map(String.init) : []
      message = result.0 == 0 ? L("已读取 {0} 个快捷指令", names.count) : result.1
      busy = false
    }
  }
  func run(_ name: String) {
    guard running == nil else { return }
    running = name
    Task {
      let r = await Self.command(["run", name])
      message = r.0 == 0 ? L("{0} 已完成", name) : L("执行失败：{0}", r.1)
      running = nil
    }
  }
  nonisolated static func command(_ args: [String]) async -> (Int32, String) {
    await Task.detached {
      let p = Process()
      p.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
      p.arguments = args
      let out = Pipe()
      p.standardOutput = out
      p.standardError = out
      do {
        try p.run()
        let d = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(data: d, encoding: .utf8) ?? "")
      } catch { return (-1, error.localizedDescription) }
    }.value
  }
}
@MainActor final class Alerts: ObservableObject {
  @Published var status = L("尚未启用通知")
  private var timer: Timer?
  private var lastHealth = Date()
  private var lastBattery = false
  private var lastDisk = false
  weak var store: Store?
  weak var metrics: Metrics?
  weak var weather: Weather?
  private var lastWeatherDate: Date?
  init(store: Store, metrics: Metrics) {
    self.store = store
    self.metrics = metrics
    timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.check() }
    }
  }
  func refreshAuthorization() {
    Task {
      let settings = await UNUserNotificationCenter.current().notificationSettings()
      switch settings.authorizationStatus {
      case .authorized, .provisional, .ephemeral: status = L("通知已授权")
      case .denied: status = L("通知未授权")
      case .notDetermined: status = L("尚未启用通知")
      @unknown default: status = L("尚未启用通知")
      }
    }
  }
  func authorize() {
    Task {
      do {
        let ok = try await UNUserNotificationCenter.current().requestAuthorization(options: [
          .alert, .sound,
        ])
        status = ok ? L("通知已授权") : L("通知未授权")
      } catch { status = error.localizedDescription }
    }
  }
  func send(_ title: String, _ body: String) {
    let c = UNMutableNotificationContent()
    c.title = title
    c.body = body
    c.sound = .default
    UNUserNotificationCenter.current().add(
      UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil)
    ) { [weak self] e in if let e { Task { @MainActor in self?.status = e.localizedDescription } } }
  }
  func check() {
    guard let s = store?.data.settings, let m = metrics else { return }
    let h = Localization.calendar.component(.hour, from: Date())
    if s.quietEnabled
      && (s.quietStart > s.quietEnd
        ? h >= s.quietStart || h < s.quietEnd : h >= s.quietStart && h < s.quietEnd)
    {
      return
    }
    if s.healthEnabled && Date().timeIntervalSince(lastHealth) >= Double(s.healthInterval) * 60 {
      send(L("休息一下"), L("喝点水，站起来活动一会儿。"))
      lastHealth = Date()
    }
    let low = s.batteryAlert && (m.battery ?? 100) <= s.lowBattery && !m.onExternalPower
    if low && !lastBattery { send(L("电量较低"), L("剩余电量 {0}%", m.battery ?? 0)) }
    lastBattery = low
    let disk = s.diskAlert && m.freeGB < Double(s.diskThreshold)
    if disk && !lastDisk { send(L("存储空间不足"), String(format: L("可用空间 %.1f GB"), m.freeGB)) }
    lastDisk = disk
    if s.weatherAlert, let weather, weather.error == nil, let forecast = weather.forecast,
      forecast.saved != lastWeatherDate, forecast.isFresh(at: Date())
    {
      lastWeatherDate = forecast.saved
      let condition = Weather.condition(forecast.code)
      if condition.alerts {
        send(L("天气提醒"), L("{0}：{1}，外出请留意天气变化。", forecast.locationTitle, condition.label))
      }
    }
  }
}
