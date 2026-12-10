import AppKit
import SwiftUI
import Testing
@testable import CreatWall

@Suite(.serialized) @MainActor
struct FocusProgressTests {
  private func store() -> Store {
    let store = Store(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    store.data.settings.focusMinutes = 1
    return store
  }

  @Test func elapsedRingFillsIncreasingAreaAndClosesAtCompletion() throws {
    let store = store()
    defer { try? FileManager.default.removeItem(at: store.url.deletingLastPathComponent()) }
    let clock = FocusClock(store: store)
    let output = ProcessInfo.processInfo.environment["CREATWALL_WIDGET_PREVIEW_DIR"].map { URL(fileURLWithPath: $0) }
    for style in FocusDialStyle.allCases {
    var areas: [Int] = []
    for percent in [0, 25, 50, 75, 100] {
      clock.countdown = Countdown(remaining: 60 * (1 - Double(percent) / 100))
      let renderer = ImageRenderer(content: FocusWidget(clock: clock, style: style).background(Color(white: 0.035)))
      renderer.scale = 3
      let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
      #expect(bitmap.pixelsWide == 318 && bitmap.pixelsHigh == 336)
      var filled = 0
      for y in 0..<bitmap.pixelsHigh { for x in 0..<bitmap.pixelsWide {
        let r = hypot(Double(x) / 3 - 53, Double(y) / 3 - 56)
        if r > 33 && r < 46,
           let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
           (style == .sunburst
             ? color.redComponent > 0.7 && color.greenComponent > 0.25 && color.blueComponent < 0.25
             : color.redComponent > 0.4 && color.greenComponent > 0.4 && color.blueComponent > 0.4) {
          filled += 1
        }
      } }
      areas.append(filled)
      if percent == 100 {
        // The old design always left this point at twelve o'clock empty.
        let top = try #require(bitmap.colorAt(x: 159, y: 51)?.usingColorSpace(.deviceRGB))
        #expect(top.redComponent > 0.4 && top.greenComponent > 0.25)
      }
      if let output {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: output.appendingPathComponent("\(style.rawValue)-progress-\(percent).png"))
      }
    }
    for (previous, next) in zip(areas, areas.dropFirst()) { #expect(next > previous + 1000) }
    }
  }

  @Test func naturalCompletionKeepsFullRingUntilNextStartOrReset() {
    let store = store()
    defer { try? FileManager.default.removeItem(at: store.url.deletingLastPathComponent()) }
    let clock = FocusClock(store: store)
    clock.countdown = Countdown(remaining: 0, deadline: Date().addingTimeInterval(-1))
    clock.tick()
    #expect(clock.completed && clock.fraction == 1)
    #expect(clock.text == "00:00")
    #expect(clock.stage == 1 && !clock.countdown.running)
    #expect(store.data.focusSessions.count == 1)
    clock.tick()
    #expect(clock.fraction == 1 && store.data.focusSessions.count == 1)
    clock.toggle()
    #expect(!clock.completed && clock.countdown.running && clock.fraction < 0.01)
    clock.reset()
    #expect(!clock.completed && !clock.countdown.running && clock.fraction == 0)
    clock.finish(record: false)
    #expect(!clock.completed && clock.fraction == 0)
    store.data.settings.autoStart = true
    clock.countdown = Countdown(remaining: 0, deadline: Date().addingTimeInterval(-1))
    clock.tick()
    #expect(!clock.completed && clock.countdown.running && clock.fraction < 0.01)
    clock.reset()
  }

  @Test func liveTimerPublishesProgressAndPauseFreezesIt() async throws {
    let store = store()
    defer { try? FileManager.default.removeItem(at: store.url.deletingLastPathComponent()) }
    let clock = FocusClock(store: store)
    let host = NSHostingView(rootView: FocusWidget(clock: clock))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 106, height: 112), styleMask: .borderless, backing: .buffered, defer: false)
    window.contentView = host
    defer { window.contentView = nil }
    func snapshot() throws -> Data {
      host.layoutSubtreeIfNeeded()
      let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
      host.cacheDisplay(in: host.bounds, to: bitmap)
      return try #require(bitmap.representation(using: .png, properties: [:]))
    }
    var updates = 0
    let observation = clock.objectWillChange.sink { updates += 1 }
    defer { observation.cancel() }
    clock.toggle()
    try await Task.sleep(for: .milliseconds(100))
    let before = try snapshot()
    updates = 0
    try await Task.sleep(for: .milliseconds(1200))
    #expect(updates >= 2 && clock.fraction > 0.015)
    let after = try snapshot()
    #expect(before != after)
    clock.toggle()
    let paused = clock.fraction
    try await Task.sleep(for: .milliseconds(400))
    #expect(clock.fraction == paused)
    clock.toggle()
    try await Task.sleep(for: .milliseconds(400))
    #expect(clock.fraction > paused)
    clock.reset()
  }
}

@Test func dateStylesUseTheirOwnWidthsInTheContinuousStrip() {
  for style in DateCardStyle.allCases {
    #expect(style.preferredWidth > 180)
    for width in [CGFloat(600), 760, 1100] {
      let layout = IslandStripLayout(widgets: Widget.allCases, viewportWidth: width, dateStyle: style)
      #expect(layout.frames.first?.width == style.preferredWidth)
      for widget in Widget.allCases {
        let offset = layout.offset(centeredOn: widget)
        #expect(offset >= 0 && offset <= layout.contentWidth - width)
        #expect(layout.visibleWidgets(offset: offset).contains(widget))
      }
    }
  }
}
