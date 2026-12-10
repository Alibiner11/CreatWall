import SwiftUI

// A missing selection is a legacy document; nil sides in an existing selection are intentionally empty.
struct CompactSelection: Codable, Equatable {
  var left: CompactItem? = .network
  var right: CompactItem? = .cpu
  subscript(side: CompactSide) -> CompactItem? {
    get { side == .left ? left : right }
    set { if side == .left { left = newValue } else { right = newValue } }
  }
}
enum CompactSide: String, CaseIterable, Identifiable {
  case left, right
  var id: String { rawValue }
  var title: String { L(self == .left ? "左侧" : "右侧") }
}
enum CompactCategory: String, CaseIterable, Identifiable {
  case date, system, weather
  var id: String { rawValue }
  var title: String {
    switch self { case .date: L("时间日期"); case .system: L("系统"); case .weather: L("天气") }
  }
  var items: [CompactItem] { CompactItem.allCases.filter { $0.category == self } }
}
enum CompactItem: String, CaseIterable, Codable, Identifiable {
  case lunar, calendarWeekday, calendarNumeric, weekday, clock, dayProgress, weekProgress, monthProgress, quarterProgress, yearProgress
  case network, battery, batteryPercent, cpu, memory, disk, cpuMemory, shelf
  case condition, temperatureRange, humidity, wind, windDirection, uv, sun, pressure, temperature, visibility, apparentTemperature, precipitation
  var id: String { rawValue }
  var category: CompactCategory {
    switch self {
    case .lunar, .calendarWeekday, .calendarNumeric, .weekday, .clock, .dayProgress, .weekProgress, .monthProgress, .quarterProgress, .yearProgress: .date
    case .network, .battery, .batteryPercent, .cpu, .memory, .disk, .cpuMemory, .shelf: .system
    default: .weather
    }
  }
  var title: String {
    switch self {
    case .lunar: L("农历")
    case .calendarWeekday: L("日历 · 星期")
    case .calendarNumeric: L("日历 · 月日")
    case .weekday: L("星期")
    case .clock: L("时钟")
    case .dayProgress: L("日进度")
    case .weekProgress: L("周进度")
    case .monthProgress: L("月进度")
    case .quarterProgress: L("季进度")
    case .yearProgress: L("年进度")
    case .network: L("网速")
    case .battery: L("电池")
    case .batteryPercent: L("电量")
    case .cpu: L("处理器")
    case .memory: L("内存")
    case .disk: L("磁盘")
    case .cpuMemory: L("处理器与内存")
    case .shelf: L("文件暂存")
    case .condition: L("天气情况")
    case .temperatureRange: L("温度范围")
    case .humidity: L("湿度")
    case .wind: L("风速风向")
    case .windDirection: L("风向")
    case .uv: L("紫外线")
    case .sun: L("日出日落")
    case .pressure: L("气压")
    case .temperature: L("实时温度")
    case .visibility: L("能见度")
    case .apparentTemperature: L("体感温度")
    case .precipitation: L("降水概率")
    }
  }
  func progress(at date: Date, calendar: Calendar = Localization.calendar) -> Double? {
    let component: Calendar.Component
    switch self {
    case .dayProgress: component = .day
    case .weekProgress: component = .weekOfYear
    case .monthProgress: component = .month
    case .quarterProgress: component = .quarter
    case .yearProgress: component = .year
    default: return nil
    }
    guard let interval = calendar.dateInterval(of: component, for: date), interval.duration > 0 else { return nil }
    return min(1, max(0, date.timeIntervalSince(interval.start) / interval.duration))
  }
  static func compass(_ degrees: Double) -> String {
    let directions = ["北风", "东北风", "东风", "东南风", "南风", "西南风", "西风", "西北风"]
    let normalized = (degrees.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
    return L(directions[Int((normalized / 45).rounded()) % 8])
  }
}

struct CompactItemView: View {
  let item: CompactItem
  @ObservedObject var store: Store
  @ObservedObject var metrics: Metrics
  @ObservedObject var weather: Weather
  var side: CompactSide? = nil
  var body: some View {
    TimelineView(.periodic(from: .now, by: item == .clock ? 1 : 60)) { context in
      content(at: context.date)
        .font(.system(size: 9, weight: .semibold)).monospacedDigit()
        .foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.65)
        .frame(width: 40, height: 26, alignment: side == .left ? .leading : side == .right ? .trailing : .center).clipped()
    }.accessibilityElement(children: .combine).accessibilityLabel(item.title)
  }
  @ViewBuilder private func content(at date: Date) -> some View {
    if let progress = item.progress(at: date) {
      VStack(spacing: 2) {
        Text("\(Int(progress * 100))%")
        GeometryReader { g in
          Capsule().fill(.white.opacity(0.2))
          Capsule().fill(progressColor).frame(width: g.size.width * progress)
        }.frame(width: 27, height: 2)
      }
    } else {
      switch item {
      case .lunar:
        Text(lunar(date)).foregroundStyle(.red.opacity(0.95))
      case .calendarWeekday:
        HStack(spacing: 3) {
          Text(date.formatted(.dateTime.locale(Localization.locale).weekday(.abbreviated)))
          Text("\(Localization.calendar.component(.day, from: date))")
        }
      case .calendarNumeric:
        HStack(spacing: 1) {
          Text("\(Localization.calendar.component(.month, from: date))")
          Text("/\(Localization.calendar.component(.day, from: date))").foregroundStyle(.red)
        }
      case .weekday: Text(date.formatted(.dateTime.locale(Localization.locale).weekday(.abbreviated)))
      case .clock: CompactClockFace(date: date).accessibilityLabel(date.appFormatted(date: .omitted, time: .shortened))
      case .network:
        VStack(alignment: side == .right ? .trailing : .leading, spacing: 2) {
          rate(metrics.upload, upload: true)
          rate(metrics.download, upload: false)
        }.font(.system(size: 7.5, weight: .medium))
      case .battery:
        if let battery = metrics.battery {
          ZStack {
            Image(systemName: "battery.100").font(.system(size: 19)).foregroundStyle(.white.opacity(0.25))
            GeometryReader { g in
              RoundedRectangle(cornerRadius: 1).fill(battery <= 20 ? Color.red : .green)
                .frame(width: 20 * CGFloat(battery) / 100, height: 8).position(x: g.size.width / 2 - 2 - 10 + 10 * CGFloat(battery) / 100, y: g.size.height / 2)
            }
            if metrics.charging { Image(systemName: "bolt.fill").font(.system(size: 9)).foregroundStyle(.white) }
          }.accessibilityLabel("\(battery)%")
        } else { Image(systemName: "powerplug.fill").foregroundStyle(.green).accessibilityLabel(L("连接电源 / 无电池")) }
      case .batteryPercent: Text(metrics.battery.map { "\($0)%" } ?? "—").foregroundStyle(.green)
      case .cpu: ring(metrics.cpu, color: cpuLoadColor(metrics.cpu))
      case .memory: ring(metrics.memory, color: .green)
      case .disk: ring(metrics.disk, color: .orange)
      case .cpuMemory:
        ZStack {
          Circle().stroke(.white.opacity(0.15), lineWidth: 2)
          Circle().trim(from: 0, to: min(1, max(0, metrics.cpu / 100))).stroke(.green, style: StrokeStyle(lineWidth: 2, lineCap: .round))
          Circle().inset(by: 4).trim(from: 0, to: min(1, max(0, metrics.memory / 100))).stroke(.yellow, style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }.rotationEffect(.degrees(-90)).frame(width: 22, height: 22)
          .accessibilityLabel("CPU \(Int(metrics.cpu))% · RAM \(Int(metrics.memory))%")
      case .shelf: Label("\(store.data.shelf.count)", systemImage: "tray.full.fill")
      default: weatherContent(at: date)
      }
    }
  }
  private var progressColor: Color {
    switch item { case .dayProgress: .orange; case .weekProgress: .green; case .monthProgress: .cyan; case .quarterProgress: .yellow; default: .purple }
  }
  private func lunar(_ date: Date) -> String {
    let f = DateFormatter(); f.calendar = Calendar(identifier: .chinese); f.locale = Localization.locale
    f.dateFormat = "MMM d"; return f.string(from: date)
  }
  private func rate(_ value: Double, upload: Bool) -> some View {
    HStack(spacing: 2) {
      Image(systemName: "triangle.fill").resizable().scaledToFit().frame(width: 4, height: 4)
        .rotationEffect(.degrees(upload ? 0 : 180))
      Text(Metrics.rate(value).replacingOccurrences(of: " ", with: ""))
    }.foregroundStyle(upload ? Color(red: 0.43, green: 0.87, blue: 0.64) : Color(red: 0.42, green: 0.69, blue: 1))
  }
  private func ring(_ value: Double, color: Color) -> some View {
    ZStack {
      Circle().strokeBorder(.white.opacity(0.14), lineWidth: 2)
      Circle().inset(by: 1).trim(from: 0, to: min(1, max(0, value / 100)))
        .stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round)).rotationEffect(.degrees(-90))
      Text("\(Int(value))%").font(.system(size: 6.5, weight: .bold))
    }.frame(width: 23, height: 23)
  }
  private func reading(_ symbol: String, _ value: String) -> some View {
    HStack(spacing: 3) { Image(systemName: symbol).foregroundStyle(.white.opacity(0.7)); Text(value) }
  }
  @ViewBuilder private func weatherContent(at date: Date) -> some View {
    if let f = weather.forecast {
      Group {
        switch item {
        case .condition: reading(Weather.symbol(f.code, isDay: f.isDay), Weather.description(f.code))
        case .temperatureRange: reading("thermometer.medium", "\(Int(f.low))°–\(Int(f.high))°")
        case .humidity: reading("humidity.fill", number(f.humidity, suffix: "%"))
        case .wind:
          HStack(spacing: 3) {
            Image(systemName: "location.north.fill").rotationEffect(.degrees(f.windDirection ?? 0)).foregroundStyle(.white.opacity(0.7))
            Text(f.windSpeed.map { String(format: "%.1fm/s", $0) } ?? "—")
          }
        case .windDirection: reading("location.north.fill", f.windDirection.map(CompactItem.compass) ?? "—")
        case .uv: reading("sun.max.fill", number(f.uvIndex))
        case .sun:
          let sunset = f.sunrise.map { date >= $0 } ?? false
          let time = sunset ? f.sunset : f.sunrise
          reading(sunset ? "sunset.fill" : "sunrise.fill", time.map { solarTime($0, forecast: f) } ?? "—")
        case .pressure: reading("barometer", number(f.pressure, suffix: "hPa"))
        case .temperature: reading("thermometer.medium", "\(Int(f.temperature.rounded()))°")
        case .visibility: reading("eye.fill", f.visibility.map { String(format: "%.0fkm", $0 / 1000) } ?? "—")
        case .apparentTemperature: reading("thermometer.medium", number(f.apparentTemperature, suffix: "°"))
        case .precipitation: reading("cloud.rain.fill", number(f.precipitationProbability, suffix: "%"))
        default: EmptyView()
        }
      }.help(f.locationTitle + " · " + f.status(at: Date(), refreshFailed: weather.error != nil))
    } else { reading(weatherSymbol, "—").help(L("请先在天气页选择城市")) }
  }
  private var weatherSymbol: String {
    switch item {
    case .humidity: "humidity.fill"
    case .wind, .windDirection: "wind"
    case .uv: "sun.max.fill"
    case .sun: "sunrise.fill"
    case .pressure: "barometer"
    case .visibility: "eye.fill"
    case .precipitation: "cloud.rain.fill"
    case .temperature, .temperatureRange, .apparentTemperature: "thermometer.medium"
    default: "cloud.fill"
    }
  }
  private func solarTime(_ date: Date, forecast: Forecast) -> String {
    let formatter = DateFormatter()
    formatter.locale = Localization.locale
    formatter.timeStyle = .short
    formatter.timeZone = forecast.timeZoneIdentifier.flatMap(TimeZone.init(identifier:)) ?? .current
    return formatter.string(from: date)
  }
  private func number(_ value: Double?, suffix: String = "") -> String {
    value.map { "\(Int($0.rounded()))\(suffix)" } ?? "—"
  }
}
private struct CompactClockFace: View {
  let date: Date
  var body: some View {
    Canvas { context, size in
      let center = CGPoint(x: size.width / 2, y: size.height / 2), radius = size.width / 2 - 1
      for hour in 0..<12 {
        let a = Double(hour) * .pi / 6 - .pi / 2
        var tick = Path(); tick.move(to: CGPoint(x: center.x + cos(a) * (radius - 2), y: center.y + sin(a) * (radius - 2)))
        tick.addLine(to: CGPoint(x: center.x + cos(a) * radius, y: center.y + sin(a) * radius))
        context.stroke(tick, with: .color(.white.opacity(0.6)), lineWidth: 1)
      }
      let parts = Localization.calendar.dateComponents([.hour, .minute], from: date)
      let minute = Double(parts.minute ?? 0), hour = Double((parts.hour ?? 0) % 12) + minute / 60
      for (angle, length) in [(hour * .pi / 6, radius * 0.5), (minute * .pi / 30, radius * 0.8)] {
        var hand = Path(); hand.move(to: center)
        hand.addLine(to: CGPoint(x: center.x + sin(angle) * length, y: center.y - cos(angle) * length))
        context.stroke(hand, with: .color(.white), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
      }
    }.frame(width: 23, height: 23)
  }
}

struct CompactItemsEditor: View {
  @ObservedObject var store: Store
  let model: AppModel
  @Binding var side: CompactSide
  @State private var category: CompactCategory?
  private var selection: CompactSelection { store.data.settings.compactItems ?? CompactSelection() }
  private func select(_ item: CompactItem?) {
    var value = selection; value[side] = item; store.data.settings.compactItems = value
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 19) {
      HStack(spacing: 8) {
        ForEach(CompactSide.allCases) { itemSide in
          Button { side = itemSide } label: {
            HStack(spacing: 6) {
              Text(itemSide.title).fontWeight(.medium)
              if let item = selection[itemSide] { Text(item.title).foregroundStyle(.secondary) }
              else { Text(L("无")).foregroundStyle(.secondary) }
            }.font(.system(size: 11)).padding(.horizontal, 12).frame(height: 30)
              .background(side == itemSide ? Color.white : .clear, in: Capsule())
          }.buttonStyle(.plain).accessibilityIdentifier("compact.side.\(itemSide.rawValue)")
            .accessibilityAddTraits(side == itemSide ? .isSelected : [])
        }
        Spacer(minLength: 0)
        Button { select(nil) } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
          .buttonStyle(.plain).help(L("清除当前侧内容")).accessibilityLabel(L("清除当前侧内容"))
          .accessibilityIdentifier("compact.clear").disabled(selection[side] == nil)
      }.padding(4).background(.gray.opacity(0.07), in: Capsule())
      HStack(spacing: 5) {
        categoryButton(nil)
        ForEach(CompactCategory.allCases) { categoryButton($0) }
      }
      ForEach(CompactCategory.allCases.filter { category == nil || category == $0 }) { group in
        VStack(alignment: .leading, spacing: 12) {
          HStack(spacing: 6) { Text(group.title); Text("\(group.items.count)").foregroundStyle(.tertiary) }
            .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
          LazyVGrid(columns: [GridItem(.adaptive(minimum: 82), spacing: 12)], spacing: 8) {
            ForEach(group.items) { item in
              Button { select(item) } label: {
                VStack(spacing: 6) {
                  CompactItemView(item: item, store: store, metrics: model.metrics, weather: model.weather)
                    .frame(maxWidth: .infinity).frame(height: 33).background(.black, in: Capsule())
                    .overlay(Capsule().strokeBorder(selection[side] == item ? Style.blue : .clear, lineWidth: 2))
                    .overlay(alignment: .topTrailing) {
                      if selection.left == item || selection.right == item {
                        Text([selection.left == item ? L("左侧") : nil, selection.right == item ? L("右侧") : nil].compactMap { $0 }.joined(separator: " · "))
                          .font(.system(size: 7, weight: .semibold)).foregroundStyle(.white).padding(.horizontal, 4).padding(.vertical, 2)
                          .background(Style.blue, in: Capsule()).offset(y: -5)
                      }
                    }
                  Text(item.title).font(.system(size: 10)).foregroundStyle(.primary).lineLimit(2)
                    .frame(minHeight: 12, alignment: .top)
                }.contentShape(Rectangle())
              }.buttonStyle(.plain).accessibilityLabel(item.title)
                .accessibilityIdentifier("compact.item.\(item.rawValue)")
                .accessibilityAddTraits(selection[side] == item ? .isSelected : [])
            }
          }
        }
      }
    }.padding(20).background(Style.card, in: RoundedRectangle(cornerRadius: 16))
  }
  private func categoryButton(_ value: CompactCategory?) -> some View {
    Button { category = value } label: {
      Text("\(value?.title ?? L("全部")) \(value?.items.count ?? CompactItem.allCases.count)")
        .font(.system(size: 11, weight: category == value ? .semibold : .regular))
        .foregroundStyle(category == value ? Color.white : .secondary)
        .padding(.horizontal, 12).frame(height: 29)
        .background(category == value ? Style.blue : Color.gray.opacity(0.07), in: Capsule())
    }.buttonStyle(.plain).accessibilityIdentifier("compact.category.\(value?.rawValue ?? "all")")
      .accessibilityAddTraits(category == value ? .isSelected : [])
  }
}
