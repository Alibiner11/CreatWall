import SwiftUI

struct TileCalendarCard: View {
  @Environment(\.islandWidgetBackground) private var appearance
  let date: Date
  var calendar: Calendar = Localization.calendar

  var body: some View {
    let month = DateCardMonth(date: date, calendar: calendar)
    let cells = month.cells
    VStack(alignment: .leading, spacing: 2) {
      Text(date.formatted(Date.FormatStyle(locale: Localization.locale, calendar: calendar).year().month(.wide)))
        .font(.system(size: 10, weight: .medium)).foregroundStyle(.white)
        .lineLimit(1).frame(height: 12, alignment: .leading)
      HStack(spacing: 2) {
        ForEach(month.weekdays, id: \.self) { weekday in
          Text(calendar.shortStandaloneWeekdaySymbols[weekday - 1].uppercased())
            .font(.system(size: 6, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity).frame(height: 10)
            .foregroundStyle(.white.opacity(0.8))
            .background(appearance == .black ? Color(white: 0.21) : .white.opacity(0.10), in: RoundedRectangle(cornerRadius: 3))
        }
      }
      LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 2) {
        ForEach(0..<42, id: \.self) { index in
          let day = cells[index]
          let today = day == calendar.component(.day, from: date)
          Text(day.map { $0.formatted(.number.locale(Localization.locale).grouping(.never)) } ?? "")
            .font(.system(size: 8, weight: today ? .bold : .regular)).monospacedDigit()
            .foregroundStyle(.white.opacity(today ? 1 : day.map { month.isWeekend($0) ? 0.55 : 0.85 } ?? 0))
            .frame(maxWidth: .infinity).frame(height: 11)
            .background(day == nil ? .clear : appearance == .black ? Color(white: today ? 0.34 : 0.115) : .white.opacity(today ? 0.16 : 0.045), in: RoundedRectangle(cornerRadius: 3))
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(today ? Color.white.opacity(0.4) : .clear, lineWidth: 0.5))
        }
      }
    }.padding(IslandWidgetMetrics.inset).frame(width: DateCardStyle.tileCalendar.preferredWidth, height: 112)
      .islandWidgetSurface(Color(white: 0.02))
      .environment(\.layoutDirection, .leftToRight)
      .accessibilityElement(children: .ignore).accessibilityLabel(date.appFormatted(date: .complete, time: .omitted))
  }
}

struct DotCalendarCard: View {
  let date: Date
  var calendar: Calendar = Localization.calendar

  var body: some View {
    let month = DateCardMonth(date: date, calendar: calendar)
    let cells = month.cells
    let today = calendar.component(.day, from: date)
    VStack(alignment: .leading, spacing: 6) {
      Text(date.formatted(Date.FormatStyle(locale: Localization.locale, calendar: calendar).month(.abbreviated)))
        .font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.5))
        .frame(height: 12, alignment: .leading)
      LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 2) {
        ForEach(0..<42, id: \.self) { index in
          let day = cells[index]
          Circle().fill(day.map { $0 == today ? Color.orange : .white.opacity($0 < today ? 0.95 : 0.13) } ?? .clear)
            .frame(width: 6, height: 6).frame(maxWidth: .infinity).frame(height: 10)
        }
      }
    }.padding(IslandWidgetMetrics.inset).frame(width: DateCardStyle.dotCalendar.preferredWidth, height: 112)
      .islandWidgetSurface()
      .environment(\.layoutDirection, .leftToRight)
      .accessibilityElement(children: .ignore).accessibilityLabel(date.appFormatted(date: .complete, time: .omitted))
  }
}
