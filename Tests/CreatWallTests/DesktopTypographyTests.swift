import AppKit
import SwiftUI
import Testing
@testable import CreatWall

@MainActor struct DesktopTypographyTests {
  @Test func clockGeometryAndGridStayFixedWhileDigitsChange() throws {
    let format = DesktopTypographyClockFormat.hourMinuteSecond24
    let formatter = format.formatter(locale: Locale(identifier: "en_US"), timeZone: .gmt)
    let screen = CGRect(x: -1600, y: 20, width: 1600, height: 980)
    for item in [DesktopTypographyItem(contentSource: .clock, clockFormat: format),
      DesktopTypographyItem(fontFamily: "Menlo", fontFace: "Menlo-Regular", contentSource: .clock, clockFormat: format)] {
      let layout = try DesktopTypographyRaster.ClockLayout(item: item, formatter: formatter)
      let first = try layout.render("11:11:11")
      let next = try layout.render("11:11:12")
      let wide = try layout.render("08:08:08")
      #expect(first.size == next.size && first.size == wide.size)
      #expect(first.spacing == next.spacing && first.spacing == wide.spacing)
      #expect(first.points != next.points)
      #expect(first.points.filter { $0.x < first.size.width / 3 }
        == next.points.filter { $0.x < first.size.width / 3 })
      for anchor in [DesktopTypographyAnchor.center, .topRight] {
        let before = try #require(DesktopTypographyPlacement(textSize: first.size, screenFrame: screen,
          visibleFrame: screen, anchor: anchor, transparent: false))
        let after = try #require(DesktopTypographyPlacement(textSize: wide.size, screenFrame: screen,
          visibleFrame: screen, anchor: anchor, transparent: false))
        #expect(before.windowFrame == after.windowFrame && before.surfaceFrame == after.surfaceFrame)
        #expect(before.textOrigin == after.textOrigin && before.scale == after.scale)
      }
      if ProcessInfo.processInfo.environment["CREATWALL_TYPOGRAPHY_PREVIEW_DIR"] != nil {
        print("Clock stable bounds and pitch: \(item.fontFamily.isEmpty ? "System" : item.fontFamily), \(first.size), pitch \(first.spacing)")
      }
    }
  }

  @Test func explicitClockFormatUsesCurrentRegionWithoutSystemHourCycleOverride() throws {
    let date = Date(timeIntervalSinceReferenceDate: 21 * 3600 + 5 * 60 + 7)
    let stableLocale = Locale(identifier: Locale.autoupdatingCurrent.identifier)
    for format in DesktopTypographyClockFormat.allCases {
      let formatter = format.formatter(timeZone: .gmt)
      let expected = format.formatter(locale: stableLocale, timeZone: .gmt).string(from: date)
      let actual = formatter.string(from: date)
      #expect(actual == expected)
      let layout = try DesktopTypographyRaster.ClockLayout(
        item: DesktopTypographyItem(contentSource: .clock, clockFormat: format), formatter: formatter)
      #expect(!(try layout.render(actual)).points.isEmpty)
    }
  }

  @Test func twelveHourClockReservesBothHourDigitsAndLocalizedDayPeriod() throws {
    let format = DesktopTypographyClockFormat.hourMinuteSecond12
    for locale in ["en_US", "zh_CN", "ar_EG", "es_ES"] {
      let formatter = format.formatter(locale: Locale(identifier: locale), timeZone: .gmt)
      let layout = try DesktopTypographyRaster.ClockLayout(
        item: DesktopTypographyItem(contentSource: .clock, clockFormat: format), formatter: formatter)
      let day = Date(timeIntervalSinceReferenceDate: 0)
      let values = [9, 10, 22].map { formatter.string(from: day.addingTimeInterval(Double($0 * 3600 + 11 * 60 + 11))) }
      let rasters = try values.map(layout.render)
      let oneDigit = rasters[0], twoDigits = rasters[1], later = rasters[2]
      #expect(oneDigit.size == twoDigits.size && twoDigits.size == later.size)
      #expect(oneDigit.spacing == twoDigits.spacing && twoDigits.spacing == later.spacing)
      let rightHalf = oneDigit.size.width / 2
      #expect(oneDigit.points.filter { $0.x > rightHalf } == twoDigits.points.filter { $0.x > rightHalf })
      #expect(twoDigits.points != later.points)
    }
  }

  @Test func twelveHourClockPlacesDayPeriodOnTheNativeVisualSide() throws {
    let format = DesktopTypographyClockFormat.hourMinuteSecond12
    let day = Date(timeIntervalSinceReferenceDate: 0)
    func changingSites(_ one: DesktopTypographyRaster, _ other: DesktopTypographyRaster) -> [CGFloat] {
      func site(_ point: CGPoint) -> Int { Int(point.y * 2) * 20_000 + Int(point.x * 2) }
      let first = Set(one.points.map(site))
      let second = Set(other.points.map(site))
      return (one.points.filter { !second.contains(site($0)) } + other.points.filter { !first.contains(site($0)) }).map(\.x)
    }
    for (locale, periodOnLeft) in [("ar_EG", true), ("he_IL", true), ("fa_IR", true),
      ("en_US", false), ("zh_CN", false)] {
      let formatter = format.formatter(locale: Locale(identifier: locale), timeZone: .gmt)
      let layout = try DesktopTypographyRaster.ClockLayout(
        item: DesktopTypographyItem(contentSource: .clock, clockFormat: format), formatter: formatter)
      let am = try layout.render(formatter.string(from: day.addingTimeInterval(Double(9 * 3600 + 11 * 61))))
      let pm = try layout.render(formatter.string(from: day.addingTimeInterval(Double(21 * 3600 + 11 * 61))))
      let otherDigits = try layout.render(formatter.string(from: day.addingTimeInterval(Double(8 * 3600 + 8 * 61))))
      let period = changingSites(am, pm)
      let digits = changingSites(am, otherDigits)
      let periodRange = try #require(period.min())...#require(period.max())
      let digitsRange = try #require(digits.min())...#require(digits.max())
      if periodOnLeft {
        #expect(periodRange.upperBound < digitsRange.lowerBound, "Locale \(locale)")
      } else {
        #expect(digitsRange.upperBound < periodRange.lowerBound, "Locale \(locale)")
      }
      if ProcessInfo.processInfo.environment["CREATWALL_TYPOGRAPHY_PREVIEW_DIR"] != nil {
        print("Clock visual order \(locale): period x \(periodRange), digits x \(digitsRange)")
      }
    }
  }

  @Test func clockWindowRetainsSharedParticleMotionWhenReplacingOnlyChangedSites() throws {
    _ = NSApplication.shared
    let format = DesktopTypographyClockFormat.hourMinuteSecond24
    let item = DesktopTypographyItem(fontFamily: "Menlo", fontFace: "Menlo-Regular",
      contentSource: .clock, clockFormat: format)
    let formatter = format.formatter(locale: Locale(identifier: "en_US"), timeZone: .gmt)
    let layout = try DesktopTypographyRaster.ClockLayout(item: item, formatter: formatter)
    let first = try layout.render("11:11:11")
    let next = try layout.render("11:11:12")
    let screen = CGRect(x: 0, y: 0, width: 1600, height: 980)
    let placement = try #require(DesktopTypographyPlacement(textSize: first.size, screenFrame: screen,
      visibleFrame: screen, anchor: .center, transparent: true))
    let window = DesktopTypographyWindow(id: item.id)
    defer { window.close() }
    window.configure(item, raster: first, placement: placement, animated: false)
    let site = try #require(first.points.first { $0.x < first.size.width / 6 && next.points.contains($0) })
    func local(_ point: CGPoint) -> CGPoint {
      CGPoint(x: placement.textOrigin.x + point.x * placement.scale, y: placement.textOrigin.y + point.y * placement.scale)
    }
    let origin = local(site)
    let cursor = CGPoint(x: origin.x - 16, y: origin.y + 4)
    for _ in 0..<30 { _ = window.particles.advance(cursor: cursor) }
    let moving = try #require(window.particles.particles.first { $0.origin == origin })
    #expect(moving.position != origin && moving.velocity != .zero)
    if ProcessInfo.processInfo.environment["CREATWALL_TYPOGRAPHY_PREVIEW_DIR"] != nil {
      print("Clock window actual frame \(window.frame), requested placement \(placement.windowFrame)")
    }
    window.configure(item, raster: next, placement: placement, animated: false, preserveClockMotion: true)
    let retained = try #require(window.particles.particles.first { $0.origin == origin })
    #expect(retained.position == moving.position && retained.velocity == moving.velocity)
    let added = try #require(next.points.first { !first.points.contains($0) })
    let newParticle = try #require(window.particles.particles.first { $0.origin == local(added) })
    #expect(newParticle.position == newParticle.origin && newParticle.velocity == .zero)
    let removed = try #require(first.points.first { !next.points.contains($0) })
    #expect(!window.particles.particles.contains { $0.origin == local(removed) })
    window.configure(item, raster: first, placement: placement, animated: false)
    #expect(window.particles.particles.allSatisfy { $0.position == $0.origin && $0.velocity == .zero })
    if ProcessInfo.processInfo.environment["CREATWALL_TYPOGRAPHY_PREVIEW_DIR"] != nil {
      let displacement = hypot(retained.position.x - origin.x, retained.position.y - origin.y)
      print("Clock window retained \(displacement) pt at shared site, with its incoming velocity")
    }
  }

  @Test func appliedCardsRenderConfiguredSolidAndGradientBackings() throws {
    _ = NSApplication.shared
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let service = DesktopTypographyService(directory: directory)
    let black = DesktopTypographyColor(red: 0, green: 0, blue: 0)
    let solid = DesktopTypographyBackground(kind: .solid, color: .white, opacity: 1)
    let gradient = DesktopTypographyBackground(kind: .gradient,
      color: DesktopTypographyColor(red: 1, green: 0, blue: 0),
      endColor: DesktopTypographyColor(red: 0, green: 0, blue: 1), opacity: 1)
    try service.apply(DesktopTypographyItem(text: "CreatWall", fontSize: 60, textColor: black, background: solid))
    try service.apply(DesktopTypographyItem(text: "CreatWall", fontSize: 60, background: gradient, style: .fine))
    let content = DesktopTypographyPane(service: service, edit: { _ in })
      .frame(width: 692, height: 252).environment(\.colorScheme, .dark)
      .foregroundStyle(.white).background(Color.black)
    let host = NSHostingView(rootView: content)
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 692, height: 252),
      styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    defer { window.contentView = nil; window.close() }
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    host.layoutSubtreeIfNeeded()
    let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: bitmap)
    try savePreview(bitmap, name: "particle-applied-card-backings.png")
    let scale = Double(bitmap.pixelsWide) / 692
    func colors(in columns: Range<Int>, rows: Range<Int>) -> [NSColor] {
      rows.flatMap { row in
        columns.compactMap { col in bitmap.colorAt(x: Int(Double(col) * scale), y: Int(Double(row) * scale)) }
      }
    }
    let whiteCard = colors(in: 18..<147, rows: 25..<75)
    #expect(whiteCard.count(where: { $0.redComponent > 0.85 && $0.greenComponent > 0.85 }) > 1_000)
    #expect(whiteCard.count(where: { $0.redComponent < 0.2 && $0.greenComponent < 0.2 }) > 20)
    let gradientCard = colors(in: 192..<326, rows: 25..<75)
    #expect(gradientCard.count(where: { $0.redComponent > 0.65 && $0.blueComponent < 0.35 }) > 50)
    #expect(gradientCard.count(where: { $0.blueComponent > 0.65 && $0.redComponent < 0.35 }) > 50)

    var draft = try #require(service.items.first)
    draft.textOpacity = 0
    service.previewItem = draft
    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    host.cacheDisplay(in: host.bounds, to: bitmap)
    let draftCard = colors(in: 18..<147, rows: 25..<75)
    #expect(draftCard.allSatisfy { $0.redComponent > 0.95 && $0.greenComponent > 0.95 })
    #expect(service.items.first?.textOpacity == 1)
    try service.apply(draft)
    #expect(DesktopTypographyService(directory: directory).items.first?.textOpacity == 0)
  }

  @Test func styleTemplatesKeepBothReferenceDensitiesAtDefaultSize() throws {
    let item = DesktopTypographyItem()
    #expect(item.text == "CreatWall")
    #expect(item.fontSize == 140)
    let standard = try DesktopTypographyRaster.render(item)
    let fine = try DesktopTypographyRaster.render(DesktopTypographyItem(style: .fine))
    #expect(standard.spacing == 4 && standard.radius == 1.5)
    #expect(fine.spacing == 2 && fine.radius == 1)
    #expect(Double(fine.points.count) > Double(standard.points.count) * 2.5)
    if ProcessInfo.processInfo.environment["CREATWALL_TYPOGRAPHY_PREVIEW_DIR"] != nil {
      print("CreatWall font 140 particle counts: standard \(standard.points.count), fine \(fine.points.count)")
    }
    for raster in [standard, fine] {
      let first = try #require(raster.points.first)
      let spacing = CGFloat(raster.spacing)
      var sites = Set<Int>()
      for point in raster.points {
        let column = (point.x - first.x) / spacing
        let row = (point.y - first.y) / spacing
        #expect(column == floor(column) && row == floor(row))
        sites.insert(Int(row) * 8193 + Int(column))
      }
      #expect(sites.count == raster.points.count)
      #expect(spacing >= 2 * raster.radius)
    }
    let oversized = DesktopTypographyItem(text: String(repeating: "霧", count: 20), fontSize: 160, style: .fine)
    #expect(throws: DesktopTypographyError.textTooLarge) { try DesktopTypographyRaster.render(oversized) }
  }

  @Test func legacyRecordsKeepTheirOriginalCustomText() throws {
    let original = DesktopTypographyItem(text: "Design", lineSpacing: 8)
    let encoded = try JSONEncoder().encode(original)
    var legacy = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    for key in ["style", "contentSource", "clockFormat", "textOpacity"] {
      #expect(legacy.removeValue(forKey: key) != nil)
    }
    let decoded = try JSONDecoder().decode(DesktopTypographyItem.self, from: JSONSerialization.data(withJSONObject: legacy))
    #expect(decoded == original)
    #expect(decoded.text == "Design" && decoded.lineSpacing == 8)
    #expect(decoded.style == .standard && decoded.contentSource == .text && decoded.clockFormat == .hourMinute24)
  }

  @Test func clockFormatsRespectTheSelectedPrecisionLocaleAndTimeZone() throws {
    let locale = Locale(identifier: "en_US")
    let utc = try #require(TimeZone(secondsFromGMT: 0))
    let date = try #require(ISO8601DateFormatter().date(from: "2026-12-02T21:05:07Z"))
    let cases: [(DesktopTypographyClockFormat, String, String)] = [
      (.hourMinute24, "21:05", "21:05"),
      (.hourMinuteSecond24, "21:05:07", "21:05:08"),
      (.hourMinute12, "9:05 PM", "9:05 PM"),
      (.hourMinuteSecond12, "9:05:07 PM", "9:05:08 PM"),
    ]
    for (format, first, second) in cases {
      let formatter = format.formatter(locale: locale, timeZone: utc)
      var item = DesktopTypographyItem(text: "留下 · Keep\n★", contentSource: .clock, clockFormat: format)
      #expect(item.resolvedText(at: date, formatter: formatter) == first)
      #expect(item.resolvedText(at: date.addingTimeInterval(1), formatter: formatter) == second)
      item.contentSource = .text
      #expect(item.resolvedText(at: date, formatter: formatter) == "留下 · Keep\n★")
    }
    let east = try #require(TimeZone(secondsFromGMT: 9 * 3600))
    #expect(DesktopTypographyClockFormat.hourMinute24.formatter(locale: locale, timeZone: east).string(from: date) == "06:05")
    let local = DesktopTypographyClockFormat.hourMinute12.formatter(locale: Locale(identifier: "zh_CN"), timeZone: utc)
    #expect(local.string(from: date).contains("下午"))
  }

  @Test func aLargerSubsequentClockValueStillRendersAsFineParticles() throws {
    for format in [DesktopTypographyClockFormat.hourMinuteSecond24, .hourMinuteSecond12] {
      let item = DesktopTypographyItem(fontSize: 300, style: .fine, contentSource: .clock, clockFormat: format)
      let formatter = format.formatter(locale: Locale(identifier: "en_US"), timeZone: .gmt)
      let layout = try DesktopTypographyRaster.ClockLayout(item: item, formatter: formatter)
      let first = try layout.render(format.showsDayPeriod ? "11:11:11 AM" : "11:11:11")
      let result = try layout.render(format.showsDayPeriod ? "8:08:08 PM" : "08:08:08")
      var standardItem = item
      standardItem.style = .standard
      let standard = try DesktopTypographyRaster.ClockLayout(item: standardItem, formatter: formatter)
        .render(format.showsDayPeriod ? "8:08:08 PM" : "08:08:08")
      #expect(first.size == result.size && first.spacing == result.spacing)
      #expect(first.spacing < standard.spacing && result.radius == 1)
      #expect(result.points.count > 0 && result.points.count <= 36_000)
      if ProcessInfo.processInfo.environment["CREATWALL_TYPOGRAPHY_PREVIEW_DIR"] != nil {
        print("Fine 300 pt \(format) clock: fixed pitch \(result.spacing), \(result.points.count) points")
      }
    }
  }

  @Test func startedClockUpdatesWithPointerPollingDisabledAndLeavesSettingsUntouched() async throws {
    _ = NSApplication.shared
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let live = DesktopTypographyItem(text: "", fontSize: 48, style: .fine,
      contentSource: .clock, clockFormat: .hourMinuteSecond24)
    let file = directory.appendingPathComponent("components.json")
    try DesktopTypographyService(directory: directory).apply(live)
    let saved = try Data(contentsOf: file)
    let service = DesktopTypographyService(directory: directory)
    #expect(service.items == [live])
    service.start(reduceMotion: true)
    defer { service.shutdown() }
    let first = try #require(service.clockText[live.id])
    let firstRaster = try #require(service.raster(for: live))
    #expect(firstRaster.spacing == 2)
    #expect(!service.isPointerPolling)
    let cutoff = ContinuousClock.now + .seconds(3)
    while service.clockText[live.id] == first, ContinuousClock.now < cutoff {
      try await Task.sleep(for: .milliseconds(50))
    }
    let next = try #require(service.clockText[live.id])
    #expect(next != first)
    if ProcessInfo.processInfo.environment["CREATWALL_TYPOGRAPHY_PREVIEW_DIR"] != nil {
      print("Clock service advanced while pointer polling was disabled: \(first) → \(next)")
    }
    let newRaster = try #require(service.raster(for: live))
    #expect(firstRaster.points != newRaster.points)
    #expect(!service.isPointerPolling)
    #expect(try Data(contentsOf: file) == saved)
    let workspaceEvents = NSWorkspace.shared.notificationCenter
    workspaceEvents.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
    try await Task.sleep(for: .milliseconds(1100))
    #expect(service.clockText[live.id] == next)
    workspaceEvents.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
    #expect(service.clockText[live.id] != next)
    #expect(!service.isPointerPolling)
    #expect(try Data(contentsOf: file) == saved)
    try service.remove(live)
    #expect(service.clockText[live.id] == nil)
    #expect(service.raster(for: live) == nil)
  }

  @Test func applyingAStyleUpdatesItsExistingSlotInsteadOfAddingAnotherComponent() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let service = DesktopTypographyService(directory: directory)
    let first = DesktopTypographyItem(text: "First")
    let fine = DesktopTypographyItem(text: "Fine", style: .fine)
    try service.apply(first)
    try service.apply(fine)
    let replacement = DesktopTypographyItem(text: "用户文案", fontFace: "regular.italic")
    try service.apply(replacement)
    #expect(service.items == [replacement, fine])
    #expect(service.raster(for: first) == nil)
    #expect(DesktopTypographyService(directory: directory).items == [replacement, fine])
    try service.remove(replacement)
    #expect(service.items == [fine])
  }

  @Test func configuredCardsShowLiveDraftsAndCancelWithoutChangingSavedComponents() throws {
    _ = NSApplication.shared
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let service = DesktopTypographyService(directory: directory)
    let item = DesktopTypographyItem(text: "你好\nSaved Ω", fontSize: 60)
    try service.apply(item)
    let stored = try Data(contentsOf: directory.appendingPathComponent("components.json"))
    let savedRaster = try #require(service.cardRaster(for: item))
    var draft = item
    draft.text = "Live ★"
    draft.fontFace = "regular.italic"
    draft.fontSize = 82
    service.previewItem = draft
    let preview = try #require(service.cardRaster(for: draft))
    #expect(preview.points != savedRaster.points)
    #expect(service.items == [item])
    #expect(try Data(contentsOf: directory.appendingPathComponent("components.json")) == stored)

    let host = NSHostingView(rootView: DesktopTypographyPane(service: service, edit: { _ in })
      .frame(width: 692, height: 252).environment(\.colorScheme, .dark).background(Color.black))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 692, height: 252),
      styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    defer { window.contentView = nil; window.close() }
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    host.layoutSubtreeIfNeeded()
    let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: bitmap)
    try savePreview(bitmap, name: "particle-configured-two-cards.png")
    let scale = Double(bitmap.pixelsWide) / 692
    let blueBorder = (12..<80).compactMap { row in
      bitmap.colorAt(x: Int(2 * scale), y: Int(Double(row) * scale))
    }.filter { $0.blueComponent > $0.redComponent + 0.2 }
    #expect(blueBorder.count > 35)
    // An enabled style remains in its original row; no separate instances section.
    let extraRows = (125..<240).flatMap { row in
      (4..<330).compactMap { column in
        bitmap.colorAt(x: Int(Double(column) * scale), y: Int(Double(row) * scale))
      }
    }
    #expect(extraRows.allSatisfy { $0.redComponent < 0.01 && $0.greenComponent < 0.01 && $0.blueComponent < 0.01 })
    service.previewItem = nil
    #expect(try #require(service.cardRaster(for: item)).points == savedRaster.points)
    #expect(DesktopTypographyService(directory: directory).items == [item])
  }

  @Test func actualCardGridRendersTwoSeparatePreviewsAndLeavesTrailingCellsFree() throws {
    _ = NSApplication.shared
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let service = DesktopTypographyService(directory: directory)
    let content = DesktopTypographyPane(service: service, edit: { _ in })
      .frame(width: 692, height: 252).environment(\.colorScheme, .dark)
      .foregroundStyle(.white).background(Color.black)
    let host = NSHostingView(rootView: content)
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 692, height: 252),
      styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    defer { window.contentView = nil; window.close() }
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    host.layoutSubtreeIfNeeded()
    let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: bitmap)
    try savePreview(bitmap, name: "particle-style-cards.png")
    #expect(host.bounds.size == CGSize(width: 692, height: 252))
    let scale = Double(bitmap.pixelsWide) / 692
    func color(at x: Int, _ y: Int) -> NSColor? {
      bitmap.colorAt(x: Int(Double(x) * scale), y: Int(Double(y) * scale))
    }
    let cardWidth = (692.0 - 4 - 3 * 10) / 4
    for column in 0..<2 {
      let start = 2 + Int(Double(column) * (cardWidth + 10))
      let lightDots = (24..<64).flatMap { row in
        (start + 12..<start + Int(cardWidth) - 12).compactMap { column in color(at: column, row) }
      }.count(where: { $0.redComponent > 0.4 })
      #expect(lightDots > 25)
    }
    let base = try #require(color(at: 400, 42))
    let firstCard = try #require(color(at: 9, 15))
    let gap = try #require(color(at: 172, 42))
    #expect(base.redComponent < 0.01)
    #expect(firstCard.redComponent > 0.02)
    #expect(gap.redComponent < 0.01)
  }

  @Test func rasterUsesRealUnicodeGlyphsAndIgnoresTextColor() throws {
    var item = DesktopTypographyItem(fontSize: 64)
    for text in ["中文汉字", "English", "，！？—★©", "👩🏽‍💻🌈"] {
      item.text = text
      let white = try DesktopTypographyRaster.render(item)
      #expect(white.points.count > 10)
      #expect(white.points.allSatisfy { CGRect(origin: .zero, size: white.size).contains($0) })
      item.textColor = DesktopTypographyColor(red: 0, green: 0, blue: 0)
      let black = try DesktopTypographyRaster.render(item)
      #expect(white.points == black.points)
    }
    let thin = try DesktopTypographyRaster.render(DesktopTypographyItem(text: "|", fontSize: 12))
    #expect(!thin.points.isEmpty)
    #expect(thin.points.allSatisfy { CGRect(origin: .zero, size: thin.size).contains($0) })
  }

  @Test func settledParticlesKeepTheReferenceGridGap() throws {
    let item = DesktopTypographyItem(text: "粒子文字 · Design\n你好！✦", fontSize: 80)
    let raster = try DesktopTypographyRaster.render(item)
    let ordered = raster.points.sorted { $0.x < $1.x }
    var tooClose = 0
    var overlapping = 0
    var minimumSpacing: CGFloat = .infinity
    for (index, point) in ordered.enumerated() {
      for neighbor in ordered.dropFirst(index + 1).prefix(while: { $0.x - point.x <= 4 }) {
        let distance = hypot(neighbor.x - point.x, neighbor.y - point.y)
        if distance < 4 { tooClose += 1 }
        if distance < 2 * raster.radius { overlapping += 1 }
        minimumSpacing = min(minimumSpacing, distance)
      }
    }
    #expect(overlapping == 0)
    #expect(tooClose == 0)
    #expect(minimumSpacing == 4)
  }

  @Test func manualNewlinesPreserveEmptyRowsAndAlignment() throws {
    var item = DesktopTypographyItem(text: "中文", fontSize: 48, lineSpacing: 16)
    let single = try DesktopTypographyRaster.render(item)
    item.text = "\r\n中文"
    let leading = try DesktopTypographyRaster.render(item)
    item.text = "中文\n"
    let trailing = try DesktopTypographyRaster.render(item)
    #expect(leading.size == trailing.size)
    #expect(leading.size.height > single.size.height + 48)
    let first = try #require(single.points.map(\.y).min())
    #expect(abs((try #require(leading.points.map(\.y).min())) - first) < 2)
    #expect((try #require(trailing.points.map(\.y).min())) > first + 48)

    item.text = "English · CJK — 中文！\n\n★"
    item.alignment = .left
    let left = try DesktopTypographyRaster.render(item)
    item.alignment = .right
    let right = try DesktopTypographyRaster.render(item)
    #expect(left.size == right.size)
    let lowerLeft = left.points.filter { $0.y < 50 }
    let lowerRight = right.points.filter { $0.y < 50 }
    #expect(try #require(lowerRight.map(\.x).min()) > #require(lowerLeft.map(\.x).min()) + 100)
    #expect(left.points.contains { $0.y > 110 })
    #expect(!left.points.contains { (55..<105).contains($0.y) })
  }

  @Test func installedFaceAndSystemBoldItalicResolve() throws {
    var item = DesktopTypographyItem(fontFamily: "Helvetica", fontSize: 45)
    let faces = DesktopTypographyFonts.installedFaces(in: item.fontFamily)
    item.fontFace = try #require(faces.first?.0)
    #expect(DesktopTypographyFonts.font(for: item).fontName == item.fontFace)
    item.fontFamily = ""
    item.fontFace = "bold.italic"
    let font = DesktopTypographyFonts.font(for: item)
    #expect(font.fontDescriptor.symbolicTraits.contains(.italic))
    #expect(font.fontDescriptor.symbolicTraits.contains(.bold))
    #expect(font.pointSize == 45)
  }

  @Test func boundedRasterRejectsOversizeAndBlankInput() throws {
    let tooLong = DesktopTypographyItem(text: String(repeating: "中文", count: 6_001))
    #expect(throws: DesktopTypographyError.textTooLarge) { try DesktopTypographyRaster.render(tooLong) }
    let tooWide = DesktopTypographyItem(text: String(repeating: "W", count: 400))
    #expect(throws: DesktopTypographyError.textTooLarge) { try DesktopTypographyRaster.render(tooWide) }
    let empty = DesktopTypographyItem(text: " \n\n ")
    #expect(throws: DesktopTypographyError.emptyText) { try DesktopTypographyRaster.render(empty) }
    let dense = DesktopTypographyItem(text: String(repeating: "霧", count: 20), fontSize: 160)
    let raster = try DesktopTypographyRaster.render(dense)
    #expect(raster.points.count <= 18_000)
    #expect(raster.points.count > 1_000)
  }

  @Test func anchorsRespectTheFullScreenCenterAndVisibleEdges() throws {
    for screen in [CGRect(x: 0, y: 0, width: 1440, height: 900),
      CGRect(x: -1728, y: -210, width: 1728, height: 1117),
      CGRect(x: 120, y: 900, width: 1280, height: 800)] {
      let available = CGRect(x: screen.minX + 75, y: screen.minY + 55,
        width: screen.width - 75, height: screen.height - 81)
      let edge = available.insetBy(dx: DesktopTypographyPlacement.edgeInset, dy: DesktopTypographyPlacement.edgeInset)
      for anchor in DesktopTypographyAnchor.allCases {
        let result = try #require(DesktopTypographyPlacement(textSize: CGSize(width: 270, height: 130),
          screenFrame: screen, visibleFrame: available, anchor: anchor, transparent: false))
        #expect(available.contains(result.windowFrame))
        #expect(edge.contains(result.surfaceFrame))
        #expect(result.windowFrame.contains(result.surfaceFrame))
        #expect(result.scale == 1)
        switch anchor {
        case .center:
          #expect(result.surfaceFrame.midX == screen.midX)
          #expect(result.surfaceFrame.midY == screen.midY)
        case .topLeft:
          #expect(result.surfaceFrame.minX == edge.minX)
          #expect(result.surfaceFrame.maxY == edge.maxY)
        case .topRight:
          #expect(result.surfaceFrame.maxX == edge.maxX)
          #expect(result.surfaceFrame.maxY == edge.maxY)
        case .bottomLeft:
          #expect(result.surfaceFrame.minX == edge.minX)
          #expect(result.surfaceFrame.minY == edge.minY)
        case .bottomRight:
          #expect(result.surfaceFrame.maxX == edge.maxX)
          #expect(result.surfaceFrame.minY == edge.minY)
        }
      }
    }
  }

  @Test func oversizePlacementScalesTheWholeBlockAndSeparatesEffectReserve() throws {
    let available = CGRect(x: -640, y: -180, width: 620, height: 330)
    let textSize = CGSize(width: 3_600, height: 1_600)
    let result = try #require(DesktopTypographyPlacement(textSize: textSize,
      screenFrame: available, visibleFrame: available, anchor: .bottomRight, transparent: true))
    #expect(result.scale > 0 && result.scale < 1)
    #expect(available.contains(result.windowFrame))
    #expect(abs(result.surfaceFrame.maxX - (available.maxX - DesktopTypographyPlacement.edgeInset)) < 0.0001)
    #expect(result.surfaceFrame.minY == available.minY + DesktopTypographyPlacement.edgeInset)
    #expect(result.windowFrame.width > result.surfaceFrame.width)
    #expect(result.windowFrame.height > result.surfaceFrame.height)
    let text = CGRect(origin: result.textOrigin,
      size: CGSize(width: textSize.width * result.scale, height: textSize.height * result.scale))
    let local = result.surfaceFrame.offsetBy(dx: -result.windowFrame.minX, dy: -result.windowFrame.minY)
    #expect(local.contains(text))
  }

  @Test func exactCursorHitRepelsAndSpringReturnsDeterministically() {
    let bounds = CGRect(x: -200, y: -200, width: 400, height: 400)
    var particle = DesktopTypographyParticle(origin: .zero)
    let repelled = particle.advance(cursor: CGPoint(x: -30, y: 0), bounds: bounds)
    #expect(repelled)
    #expect(abs(particle.position.x - 9.5625) < 0.0001)
    for _ in 0..<300 { _ = particle.advance(cursor: nil, bounds: bounds) }
    #expect(particle.position == .zero)
    #expect(particle.velocity == .zero)
    let exactHit = particle.advance(cursor: .zero, bounds: bounds)
    #expect(exactHit)
    #expect(particle.position.x.isFinite && particle.position.y.isFinite)
    #expect(particle.position.x > 0)
  }

  @Test func motionStaysWithinTheEffectBounds() {
    let bounds = CGRect(x: 0, y: 0, width: 200, height: 100)
    var particle = DesktopTypographyParticle(origin: CGPoint(x: 5, y: 5))
    for _ in 0..<120 {
      _ = particle.advance(cursor: CGPoint(x: 16, y: 16), bounds: bounds)
      #expect(particle.position.x >= bounds.minX && particle.position.x <= bounds.maxX)
      #expect(particle.position.y >= bounds.minY && particle.position.y <= bounds.maxY)
    }
    for _ in 0..<300 { _ = particle.advance(cursor: nil, bounds: bounds) }
    #expect(particle.position == CGPoint(x: 5, y: 5))
  }

  @Test func applyEditRemoveAndReloadPersistOnlySuccessfulChanges() throws {
    let fixture = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let directory = fixture.appendingPathComponent("DesktopComponents")
    defer { try? FileManager.default.removeItem(at: fixture) }
    let service = DesktopTypographyService(directory: directory)
    let file = directory.appendingPathComponent("components.json")
    #expect(service.items.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: file.path))
    let first = DesktopTypographyItem(text: "无边 · Design\n\n★", preferredDisplay: "a-display-uuid")
    let second = DesktopTypographyItem(text: "Second", style: .fine)
    try service.apply(first)
    try service.apply(second)
    var edited = first
    edited.anchor = .bottomLeft
    edited.background.kind = .gradient
    try service.apply(edited)
    #expect(DesktopTypographyService(directory: directory).items == [edited, second])
    try service.remove(second)
    #expect(DesktopTypographyService(directory: directory).items == [edited])

    let backup = fixture.appendingPathComponent("backup")
    try FileManager.default.moveItem(at: directory, to: backup)
    try Data("ordinary file obstructing the directory".utf8).write(to: directory)
    var failedEdit = edited
    failedEdit.text = "This edit cannot be saved"
    #expect(throws: (any Error).self) { try service.apply(failedEdit) }
    #expect(throws: (any Error).self) { try service.remove(edited) }
    #expect(service.items == [edited])
    #expect(DesktopTypographyService(directory: backup).items == [edited])
  }

  @Test func unreadableLibraryIsNotOverwritten() throws {
    let fixture = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: fixture) }
    let file = fixture.appendingPathComponent("components.json")
    let corrupt = Data("not a json file".utf8)
    try corrupt.write(to: file)
    let service = DesktopTypographyService(directory: fixture)
    #expect(service.error != nil)
    #expect(throws: DesktopTypographyError.unreadableStore) { try service.apply(DesktopTypographyItem()) }
    #expect(try Data(contentsOf: file) == corrupt)
  }

  @Test func nativeBitmapShowsTransparentPixelsBetweenActualParticles() throws {
    _ = NSApplication.shared
    let item = DesktopTypographyItem(text: "粒子文字 · CreatWall\n你好！✦", fontSize: 80)
    let raster = try DesktopTypographyRaster.render(item)
    let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let placement = try #require(DesktopTypographyPlacement(textSize: raster.size, screenFrame: screen,
      visibleFrame: screen, anchor: .center, transparent: true))
    let window = DesktopTypographyWindow(id: item.id)
    defer { window.close() }
    window.configure(item, raster: raster, placement: placement, animated: false)
    #expect(window.ignoresMouseEvents)
    #expect(!window.canBecomeKey && !window.isOpaque && !window.hasShadow)
    #expect(window.level.rawValue > Int(CGWindowLevelForKey(.desktopIconWindow)) - 1)
    #expect(window.level.rawValue < Int(CGWindowLevelForKey(.normalWindow)))
    let view = try #require(window.contentView)
    let region = placement.surfaceFrame.offsetBy(dx: -placement.windowFrame.minX, dy: -placement.windowFrame.minY)
    let representation = try #require(view.bitmapImageRepForCachingDisplay(in: region))
    view.cacheDisplay(in: region, to: representation)
    #expect(representation.colorAt(x: 0, y: 0)?.alphaComponent == 0)
    let samples = stride(from: 0, to: representation.pixelsHigh, by: 2).flatMap { y in
      stride(from: 0, to: representation.pixelsWide, by: 2).compactMap { x in
        representation.colorAt(x: x, y: y)?.alphaComponent
      }
    }
    #expect(samples.contains { $0 > 0.95 })
    #expect(samples.count(where: { $0 == 0 }) > samples.count / 2)
    try savePreview(representation, name: "particle-typography-transparent.png")
  }

  @Test func nativeClockOpacityChangesOnlyTheParticleLayer() throws {
    _ = NSApplication.shared
    var item = DesktopTypographyItem(fontSize: 80, textOpacity: 0.4,
      background: DesktopTypographyBackground(kind: .solid, color: .charcoal, opacity: 0.65),
      contentSource: .clock)
    let raster = try DesktopTypographyRaster.render(item, text: "12:34")
    let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let placement = try #require(DesktopTypographyPlacement(textSize: raster.size, screenFrame: screen,
      visibleFrame: screen, anchor: .center, transparent: false))
    let window = DesktopTypographyWindow(id: item.id)
    defer { window.close() }
    window.configure(item, raster: raster, placement: placement, animated: false)
    let backing = try #require(window.contentView?.subviews.first?.layer)
    let originalFill = try #require(backing.backgroundColor)
    #expect(abs(originalFill.alpha - 0.65) < 0.001)
    #expect(abs(window.particles.alphaValue - 0.4) < 0.001)
    item.textOpacity = 0
    window.configure(item, raster: raster, placement: placement, animated: false, preserveClockMotion: true)
    #expect(window.particles.alphaValue == 0)
    #expect(backing.backgroundColor == originalFill)
    #expect(window.alphaValue == 1)
  }

  @Test func localParticleRedrawMatchesAFullRefreshAndClearsTheReturnTrail() throws {
    let item = DesktopTypographyItem(text: "CreatWall", fontSize: 80, style: .fine)
    let raster = try DesktopTypographyRaster.render(item)
    let screen = try #require(NSScreen.main)
    let frame = screen.visibleFrame.offsetBy(dx: -10_000, dy: -10_000)
    let placement = try #require(DesktopTypographyPlacement(textSize: raster.size, screenFrame: frame,
      visibleFrame: frame, anchor: .center, transparent: true))
    let window = DesktopTypographyWindow(id: item.id)
    defer { window.close() }
    window.show(item, raster: raster, placement: placement, animated: false)
    let view = window.particles
    view.displayIfNeeded()
    let layer = try #require(view.layer)
    func pixels() throws -> Data {
      let context = try #require(CGContext(data: nil, width: Int(view.bounds.width),
        height: Int(view.bounds.height), bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
      layer.render(in: context)
      return Data(bytes: try #require(context.data), count: context.bytesPerRow * context.height)
    }
    let still = try pixels()
    #expect(still.contains { $0 != 0 })
    let cursor = view.particles[view.particles.count / 2].origin
    #expect(view.advance(cursor: cursor))
    view.displayIfNeeded()
    let moved = try pixels()
    #expect(moved != still)
    view.needsDisplay = true
    view.displayIfNeeded()
    #expect(try pixels() == moved)
    for _ in 0..<160 {
      let moving = view.advance(cursor: CGPoint(x: -1000, y: -1000))
      view.displayIfNeeded()
      if !moving { break }
    }
    #expect(try pixels() == still)
  }

  private func savePreview(_ representation: NSBitmapImageRep, name: String) throws {
    guard let path = ProcessInfo.processInfo.environment["CREATWALL_TYPOGRAPHY_PREVIEW_DIR"] else { return }
    let output = URL(fileURLWithPath: path, isDirectory: true)
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    let png = try #require(representation.representation(using: .png, properties: [:]))
    try png.write(to: output.appendingPathComponent(name), options: .atomic)
  }
}
