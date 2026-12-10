import SwiftUI

struct DateCard: View {
  let style: DateCardStyle
  @ObservedObject var weather: Weather

  var body: some View {
    Group {
      switch style {
      case .flip: FlipClock(weather: weather)
      case .analogCalendar:
        TimelineView(.periodic(from: .now, by: 1)) { context in
          AnalogCalendarCard(date: context.date)
        }
      case .weatherForecast, .weatherDashboard:
        TimelineView(.periodic(from: .now, by: style == .weatherDashboard ? 1 : 60)) { context in
          WeatherStyleCard(style: style, forecast: weather.forecast, date: context.date,
                           refreshFailed: weather.error != nil)
        }
      case .tileCalendar:
        TimelineView(.periodic(from: .now, by: 60)) { context in
          TileCalendarCard(date: context.date)
        }
      case .dotCalendar:
        TimelineView(.periodic(from: .now, by: 60)) { context in
          DotCalendarCard(date: context.date)
        }
      }
    }.frame(width: style.preferredWidth, height: 112)
  }
}

/// A fixed six-week grid prevents long months from changing the island's height.
struct DateCardMonth {
  let calendar: Calendar
  let start: Date
  let days: Range<Int>
  let leading: Int
  var weekdays: [Int] { (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 } }
  var cells: [Int?] {
    (0..<42).map { index in
      let day = index - leading + days.lowerBound
      return days.contains(day) ? day : nil
    }
  }

  init(date: Date, calendar: Calendar) {
    self.calendar = calendar
    start = calendar.dateInterval(of: .month, for: date)!.start
    days = calendar.range(of: .day, in: .month, for: date)!
    leading = (calendar.component(.weekday, from: start) - calendar.firstWeekday + 7) % 7
  }

  func isWeekend(_ day: Int) -> Bool {
    guard let date = calendar.date(byAdding: .day, value: day - days.lowerBound, to: start) else { return false }
    return calendar.isDateInWeekend(date)
  }
}

struct AnalogCalendarCard: View {
  let date: Date
  var calendar: Calendar = Localization.calendar
  private let accent = Color(red: 1, green: 0.29, blue: 0.30)

  var body: some View {
    let month = DateCardMonth(date: date, calendar: calendar)
    let cells = month.cells
    HStack(spacing: 10) {
      AnalogDateClock(date: date, calendar: calendar).frame(width: 94, height: 94)
      VStack(alignment: .leading, spacing: 2) {
        Text(date.formatted(Date.FormatStyle(locale: Localization.locale, calendar: calendar).month(.wide)))
          .textCase(.uppercase).font(.system(size: 10, weight: .semibold))
          .foregroundStyle(accent).lineLimit(1).minimumScaleFactor(0.65)
          .frame(height: 12, alignment: .leading)
        HStack(spacing: 0) {
          ForEach(month.weekdays, id: \.self) { weekday in
            Text(calendar.veryShortStandaloneWeekdaySymbols[weekday - 1])
              .font(.system(size: 7, weight: .semibold)).foregroundStyle(.white.opacity(0.65))
              .frame(width: 16, height: 10)
          }
        }
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(16), spacing: 0), count: 7), spacing: 0) {
          ForEach(0..<42, id: \.self) { index in
            let day = cells[index]
            let today = day == calendar.component(.day, from: date)
            Text(day.map { $0.formatted(.number.locale(Localization.locale).grouping(.never)) } ?? "")
              .font(.system(size: 9, weight: today ? .semibold : .regular)).monospacedDigit()
              .lineLimit(1).minimumScaleFactor(0.75)
              .foregroundStyle(.white.opacity(today ? 1 : day.map { month.isWeekend($0) ? 0.42 : 0.92 } ?? 0))
              .frame(width: 16, height: 12)
              .background { if today { Circle().fill(accent).frame(width: 13, height: 13) } }
          }
        }
      }.frame(width: 112)
        // Weekday order is explicitly supplied by Calendar, independent of UI mirroring.
        .environment(\.layoutDirection, .leftToRight)
    }.padding(IslandWidgetMetrics.inset).frame(width: DateCardStyle.analogCalendar.preferredWidth, height: 112)
      .islandWidgetSurface(Color(white: 0.02))
      .overlay(RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.08), lineWidth: 0.7))
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(date.appFormatted(date: .complete, time: .standard))
  }
}

struct AnalogDateClock: View {
  let date: Date
  let calendar: Calendar
  var ink: Color = .white
  var showsNumerals = true

  var body: some View {
    Canvas { context, size in
      let center = CGPoint(x: size.width / 2, y: size.height / 2)
      let radius = min(size.width, size.height) / 2 - 1
      func point(_ angle: Double, _ length: CGFloat) -> CGPoint {
        CGPoint(x: center.x + sin(angle) * length, y: center.y - cos(angle) * length)
      }
      for tick in 0..<60 {
        let angle = Double(tick) * .pi / 30
        var path = Path()
        path.move(to: point(angle, radius - (tick % 5 == 0 ? 3 : 2)))
        path.addLine(to: point(angle, radius))
        context.stroke(path, with: .color(ink.opacity(tick % 5 == 0 ? 0.9 : 0.28)),
                       style: StrokeStyle(lineWidth: tick % 5 == 0 ? 1.2 : 0.8, lineCap: .round))
      }
      if showsNumerals { for hour in 1...12 {
        context.draw(Text("\(hour)").font(.system(size: 10, weight: .medium)).foregroundColor(ink),
                     at: point(Double(hour) * .pi / 6, radius - 12))
      } }
      let time = calendar.dateComponents([.hour, .minute, .second], from: date)
      let second = Double(time.second ?? 0)
      let minute = Double(time.minute ?? 0) + second / 60
      let hour = Double((time.hour ?? 0) % 12) + minute / 60
      func hand(_ angle: Double, length: CGFloat, tail: CGFloat = 0, width: CGFloat, color: Color) {
        var path = Path()
        path.move(to: point(angle, -tail))
        path.addLine(to: point(angle, length))
        context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
      }
      hand(hour * .pi / 6, length: radius * 0.51, width: showsNumerals ? 3.3 : 1.5, color: ink)
      hand(minute * .pi / 30, length: radius * 0.77, width: showsNumerals ? 2.6 : 1, color: ink)
      hand(second * .pi / 30, length: radius * 0.93, tail: 7, width: 0.9, color: .orange)
      context.fill(Path(ellipseIn: CGRect(x: center.x - 2.3, y: center.y - 2.3, width: 4.6, height: 4.6)), with: .color(.orange))
      context.fill(Path(ellipseIn: CGRect(x: center.x - 1, y: center.y - 1, width: 2, height: 2)), with: .color(ink))
    }.accessibilityHidden(true)
  }
}
