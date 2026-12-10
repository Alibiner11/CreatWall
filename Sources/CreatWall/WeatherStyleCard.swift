import SwiftUI

struct WeatherStyleCard: View {
  @Environment(\.islandWidgetBackground) private var appearance
  let style: DateCardStyle
  let forecast: Forecast?
  let date: Date
  var refreshFailed = false
  private let ink = Color(white: 0.015)
  private var calendar: Calendar {
    var calendar = Localization.calendar
    if let zone = forecast?.timeZoneIdentifier.flatMap(TimeZone.init(identifier:)) { calendar.timeZone = zone }
    return calendar
  }
  private var temperature: String { forecast.map { "\(Int($0.temperature.rounded()))°" } ?? "—°" }
  private var condition: String { forecast.map { Weather.description($0.code) } ?? L("选择城市") }
  private var symbol: String { forecast.map { Weather.symbol($0.code, isDay: $0.isDay) } ?? "cloud.sun.fill" }
  private var location: String? { forecast.map { $0.locationSource == .city ? $0.city : $0.locationTitle } }

  var body: some View {
    Group {
      if style == .weatherDashboard { dashboard } else { forecastCard }
    }.frame(width: style.preferredWidth, height: 112)
      .islandWidgetSurface(ink)
      .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.10), lineWidth: 0.7))
      .environment(\.layoutDirection, .leftToRight)
      .help(forecast.map { $0.locationTitle + " · " + $0.status(at: Date(), refreshFailed: refreshFailed) } ?? L("先选择一个城市"))
  }

  private var forecastCard: some View {
    VStack(spacing: 1) {
      HStack(alignment: .top) {
        Text(temperature).font(.system(size: 26, weight: .light)).monospacedDigit()
        Spacer(minLength: 4)
        VStack(alignment: .trailing, spacing: 2) {
          Text(condition).font(.system(size: 9, weight: .medium))
          Text(location ?? L("先选择一个城市")).font(.system(size: 7)).foregroundStyle(.white.opacity(0.55))
        }.lineLimit(1).minimumScaleFactor(0.7).padding(.top, 3)
      }.frame(height: 30)
      Image(systemName: symbol).symbolRenderingMode(.palette)
        .foregroundStyle(Color(white: 0.72), Color(red: 1, green: 0.77, blue: 0.25), Color(white: 0.60))
        .font(.system(size: 39, weight: .regular))
        .shadow(color: .white.opacity(0.10), radius: 2, y: -1)
        .frame(maxWidth: .infinity).frame(height: 40)
        .offset(y: -7)
        .accessibilityLabel(condition)
      let hours = Array((forecast?.hours ?? []).filter { $0.date > date.addingTimeInterval(-3600) }.prefix(4))
      HStack(spacing: 0) {
        ForEach(0..<4, id: \.self) { index in
          if index > 0 { Rectangle().fill(.white.opacity(0.14)).frame(width: 0.5, height: 21) }
          VStack(spacing: 2) {
            Text(index < hours.count ? time(hours[index].date) : "—")
              .font(.system(size: 7)).foregroundStyle(.white.opacity(0.48))
            Text(index < hours.count ? "\(Int(hours[index].temperature.rounded()))°" : "—")
              .font(.system(size: 10, weight: .regular))
          }.monospacedDigit().frame(maxWidth: .infinity)
        }
      }.frame(height: 24)
    }.padding(IslandWidgetMetrics.inset).foregroundStyle(.white)
  }

  private var dashboard: some View {
    HStack(spacing: 4) {
      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 4) {
          Image(systemName: symbol).font(.system(size: 12.5, weight: .medium))
          Text(condition).font(.system(size: 12.5, weight: .medium)).lineLimit(1).minimumScaleFactor(0.65)
        }
        Text(temperature).font(.system(size: 40, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
        Spacer(minLength: 0)
        Text(location ?? L("选择城市")).font(.system(size: 10.5, weight: .medium)).lineLimit(1).minimumScaleFactor(0.65)
      }.padding(IslandWidgetMetrics.inset).frame(maxWidth: .infinity, alignment: .leading).frame(height: 96, alignment: .leading)
        .background(Color(red: 0.28, green: 0.70, blue: 0.96).opacity(appearance == .black ? 1 : 0.18), in: RoundedRectangle(cornerRadius: 10))
      VStack(spacing: 4) {
        HStack(spacing: 4) {
          VStack(alignment: .center, spacing: 0) {
            Text(date.formatted(Date.FormatStyle(locale: Localization.locale, calendar: calendar).weekday(.abbreviated)))
              .font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.65)
            Text(calendar.component(.day, from: date).formatted(.number.locale(Localization.locale).grouping(.never)))
              .font(.system(size: 23, weight: .medium))
          }.padding(.vertical, 3).frame(maxWidth: .infinity).frame(height: 44, alignment: .center)
            .background(Color(red: 1, green: 0.57, blue: 0.08).opacity(appearance == .black ? 1 : 0.18), in: RoundedRectangle(cornerRadius: 10))
          VStack(spacing: 2) {
            Image(systemName: "sunset.fill").font(.system(size: 15)).foregroundStyle(.orange)
            Text(forecast?.sunset.map(time) ?? "—").font(.system(size: 8)).foregroundStyle(.white.opacity(0.82))
          }.frame(maxWidth: .infinity).frame(height: 44)
            .background(RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.12), lineWidth: 1))
            .accessibilityLabel(L("日落") + " · " + (forecast?.sunset.map(time) ?? "—"))
        }
        HStack(spacing: 4) {
          VStack(alignment: .leading, spacing: 3) {
            Text(time(date)).font(.system(size: 14, weight: .semibold)).monospacedDigit()
              .lineLimit(1).minimumScaleFactor(0.8)
            Text(calendar.timeZone.abbreviation(for: date) ?? "").font(.system(size: 8.5, weight: .medium)).lineLimit(1)
          }.frame(maxWidth: .infinity, alignment: .leading)
          AnalogDateClock(date: date, calendar: calendar, ink: appearance == .black ? ink : .white, showsNumerals: false).frame(width: 38, height: 38)
        }.padding(.horizontal, 8).padding(.vertical, 6).frame(maxWidth: .infinity).frame(height: 48)
          .background(Color(red: 1, green: 0.24, blue: 0.10).opacity(appearance == .black ? 1 : 0.18), in: RoundedRectangle(cornerRadius: 10))
      }.frame(width: 104)
    }.padding(IslandWidgetMetrics.inset).foregroundStyle(appearance == .black ? ink : .white)
  }

  private func time(_ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Localization.locale
    formatter.timeZone = calendar.timeZone
    formatter.dateFormat = "HH:mm"
    return formatter.string(from: date)
  }
}
