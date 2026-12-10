import AppKit
import Combine
import SwiftUI
import Testing
@testable import CreatWall

@MainActor private final class PageDeckFixture: ObservableObject {
  @Published var page = 0
  var taps: [Int] = []
}

private struct PageDeckFixtureView: View {
  @ObservedObject var fixture: PageDeckFixture
  var body: some View {
    IslandPageDeck(count: 4, selection: fixture.page) { page, _ in
      PageDeckFixturePage(page: page) { count in fixture.taps.append(page * 100 + count) }
        .islandPageLayer(.content)
    }
  }
}

private struct PageDeckDirectionFixture: View {
  @ObservedObject var fixture: PageDeckFixture

  var body: some View {
    IslandPageDeck(count: 3, selection: fixture.page) { page, _ in
      ZStack {
        Color.clear
        if page == 1 { Rectangle().fill(Color.green).frame(width: 40, height: 32) }
      }.islandPageLayer(.content)
    }.background(Color.black)
  }
}

private struct PageDeckFixturePage: View {
  let page: Int
  let record: (Int) -> Void
  @State private var count = 0
  var body: some View {
    Button {
      count += 1
      record(count)
    } label: {
      Rectangle().fill([Color.red, .green, .blue, .purple][page]).contentShape(Rectangle())
    }.buttonStyle(.plain)
  }
}

private struct LayeredIslandFixtureView: View {
  @ObservedObject var fixture: PageDeckFixture
  let model: AppModel
  let size: CGSize

  var body: some View {
    IslandBody(store: model.store, metrics: model.metrics, model: model, expanded: true,
      expandedLayoutWidth: size.width, nativeContent: true, expand: {}, collapse: {},
      tabSelection: $fixture.page)
      .frame(width: size.width, height: size.height)
      .foregroundStyle(.white)
      .background(Color.black)
  }
}

private struct StationaryToolbarFixture: View {
  @ObservedObject var fixture: PageDeckFixture
  var body: some View {
    IslandPageDeck(count: 2, selection: fixture.page) { page, _ in
      VStack {
        Rectangle().fill(page == 0 ? Color.green : Color.blue)
          .frame(width: 80, height: 12).islandPageLayer(.toolbar)
        Spacer()
      }.padding(.top, 20)
    }.background(Color.black)
  }
}

@Suite(.serialized) @MainActor
struct IslandPageTransitionTests {
  @Test func toolbarRemainsAtItsBaselineDuringFadeAndRapidReversal() async throws {
    guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
    _ = NSApplication.shared
    let fixture = PageDeckFixture()
    let size = CGSize(width: 360, height: 130)
    let host = NSHostingView(rootView: StationaryToolbarFixture(fixture: fixture)
      .frame(width: size.width, height: size.height))
    let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -10_000, y: -10_000), size: size),
      styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderFront(nil)
    defer { window.contentView = nil; window.close() }
    host.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(90))
    func center(_ image: NSBitmapImageRep, green: Bool) -> CGFloat? {
      let ys = (0..<image.pixelsHigh).filter { y in
        guard let c = image.colorAt(x: image.pixelsWide / 2, y: y) else { return false }
        let value = green ? c.greenComponent : c.blueComponent
        return value > 0.04 && value > max(c.redComponent, green ? c.blueComponent : c.greenComponent) * 1.5
      }
      guard let first = ys.first, let last = ys.last else { return nil }
      return CGFloat(first + last) * size.height / CGFloat(image.pixelsHigh * 2)
    }
    let baseline = try #require(center(snapshot(host), green: true))
    fixture.page = 1
    var observed: [CGFloat] = []
    for index in 0..<20 {
      if index == 3 { fixture.page = 0 }
      if index == 6 { fixture.page = 1 }
      try await Task.sleep(for: .milliseconds(16))
      let image = try snapshot(host)
      observed += [center(image, green: true), center(image, green: false)].compactMap { $0 }
    }
    print("TOOLBAR_BASELINE baseline=\(baseline) observed=\(observed)")
    #expect(observed.count >= 12)
    #expect(observed.allSatisfy { abs($0 - baseline) < 0.51 })
  }

  @Test func islandToolbarControlsUseMatchingHeightsAndKeepTheirWidths() async throws {
    _ = NSApplication.shared
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store = Store(directory: directory)
    store.data.settings.widgets = []
    store.data.settings.windowManagementEnabled = false
    let suite = "CreatWall.ToolbarSizing.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    let model = AppModel(store: store, weather: Weather(defaults: defaults, automaticallyRefresh: false))
    let fixture = PageDeckFixture()
    let size = CGSize(width: 600, height: 390)
    let host = NSHostingView(rootView: LayeredIslandFixtureView(fixture: fixture, model: model, size: size)
      .environment(\.colorScheme, .dark))
    let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -10_000, y: -10_000), size: size),
      styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderFront(nil)
    defer {
      window.contentView = nil
      window.close()
      defaults.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(at: directory)
    }
    host.layoutSubtreeIfNeeded()

    for (page, name, count) in [(1, "launcher", 3), (2, "files", 2), (3, "wallpaper", 2)] {
      fixture.page = page
      try await Task.sleep(for: .milliseconds(290))
      let image = try snapshot(host)
      try export(image, as: "toolbar-\(name).png")
      let scale = CGFloat(image.pixelsWide) / size.width
      func visible(_ x: Int, _ y: Int) -> Bool {
        guard let c = image.colorAt(x: x, y: y) else { return false }
        return max(c.redComponent, c.greenComponent, c.blueComponent) > 0.03
      }

      // The trailing control stays at the right edge even if a long locale
      // needs a separate row for wallpaper actions.
      let trailingX = Int((size.width - (page == 3 ? 49 : 52)) * scale)
      let searchRows = Int(40 * scale)..<Int(112 * scale)
      let topRow = try #require(searchRows.first { visible(trailingX, $0) })
      let endRow = try #require((topRow..<searchRows.upperBound).first { !visible(trailingX, $0) })
      let center = (topRow + endRow) / 2
      var segments: [Range<Int>] = []
      var start: Int?
      for x in 0..<image.pixelsWide {
        if visible(x, center) {
          if start == nil { start = x }
        } else if let left = start {
          if x - left > Int(20 * scale) { segments.append(left..<x) }
          start = nil
        }
      }
      let controls = segments.suffix(count)
      try #require(controls.count == count)
      let rows = try controls.map { control in
        let x = (control.lowerBound + control.upperBound) / 2
        let lit = ((center - Int(16 * scale))...(center + Int(16 * scale))).filter { visible(x, $0) }
        let top = CGFloat(try #require(lit.first)) / scale
        let bottom = CGFloat(try #require(lit.last) + 1) / scale
        return CGRect(x: CGFloat(control.lowerBound) / scale, y: top,
          width: CGFloat(control.count) / scale, height: bottom - top)
      }
      print("ISLAND_TOOLBAR_SIZE \(name) \(rows)")
      #expect(rows.allSatisfy { abs($0.height - 29) < 0.75 })
      #expect(rows.allSatisfy { abs($0.midY - rows[0].midY) < 0.75 })
      if page == 1 {
        #expect(rows[0].width > 75)
        #expect(rows.dropFirst().allSatisfy { abs($0.width - $0.height) < 0.75 })
      } else if page == 2 {
        #expect(abs(rows[0].width - 130) < 1)
        #expect(rows[1].width > 60)
      } else {
        if NSScreen.screens.count <= 1 {
          let font = NSFont.systemFont(ofSize: 12, weight: .medium)
          let applyWidth = (L("应用壁纸") as NSString).size(withAttributes: [.font: font]).width
          let importWidth = (L("导入壁纸") as NSString).size(withAttributes: [.font: font]).width
          #expect(rows[0].width >= applyWidth + 24 - 1)
          #expect(rows[1].width >= importWidth + 24 + 12 + 6 - 1)
        }
      }
    }
  }

  @Test func launcherAndFileSearchShareTheSameVerticalBaseline() async throws {
    _ = NSApplication.shared
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store = Store(directory: directory)
    store.data.settings.widgets = []
    store.data.settings.windowManagementEnabled = false
    let suite = "CreatWall.ToolbarBaseline.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    let model = AppModel(store: store, weather: Weather(defaults: defaults, automaticallyRefresh: false))
    let fixture = PageDeckFixture()
    let size = CGSize(width: 692, height: 380)
    let host = NSHostingView(rootView: LayeredIslandFixtureView(fixture: fixture, model: model, size: size))
    let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -10_000, y: -10_000), size: size),
      styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderFront(nil)
    defer {
      window.contentView = nil; window.close()
      defaults.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(at: directory)
    }
    host.layoutSubtreeIfNeeded()
    var centers: [CGFloat] = []
    for page in [1, 2] {
      fixture.page = page
      try await Task.sleep(for: .milliseconds(300))
      let image = try snapshot(host)
      let scale = CGFloat(image.pixelsWide) / size.width
      let start = Int(IslandGeometry().expandedContentTop + 6)
      let end = start + 48
      let ys = (start..<end).filter { y in
        guard let c = image.colorAt(x: Int(200 * scale), y: Int(CGFloat(y) * scale)) else { return false }
        return c.redComponent > 0.012 && c.redComponent < 0.25
          && abs(c.redComponent - c.greenComponent) < 0.02 && abs(c.redComponent - c.blueComponent) < 0.02
      }
      centers.append(CGFloat(try #require(ys.first) + #require(ys.last)) / 2)
    }
    print("ACTUAL_SEARCH_BASELINES \(centers)")
    #expect(abs(centers[0] - centers[1]) < 0.51)
  }

  @Test func departingMiddlePageChangesDirectionWithoutJumpingOrVanishing() async throws {
    guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
    _ = NSApplication.shared
    let fixture = PageDeckFixture()
    fixture.page = 1
    let size = CGSize(width: 360, height: 130)
    let host = NSHostingView(rootView: PageDeckDirectionFixture(fixture: fixture)
      .frame(width: size.width, height: size.height).environment(\.layoutDirection, .leftToRight))
    let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -10_000, y: -10_000), size: size),
      styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderFront(nil)
    defer { window.contentView = nil; window.close() }
    host.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(85))

    func markerCenter(in image: NSBitmapImageRep) -> CGFloat? {
      let points = (0..<image.pixelsWide).filter { x in
        guard let pixel = image.colorAt(x: x, y: image.pixelsHigh / 2) else { return false }
        return pixel.greenComponent > 0.14 && pixel.greenComponent > max(pixel.redComponent, pixel.blueComponent) * 1.5
      }
      guard let first = points.first, let last = points.last else { return nil }
      return CGFloat(first + last) * size.width / CGFloat(2 * image.pixelsWide)
    }

    let baseline = try #require(markerCenter(in: snapshot(host)))
    fixture.page = 0
    host.layoutSubtreeIfNeeded()
    var before: (CGFloat, NSBitmapImageRep)?
    for _ in 0..<7 {
      try await Task.sleep(for: .milliseconds(12))
      let frame = try snapshot(host)
      if let x = markerCenter(in: frame), x > baseline + 2 {
        before = (x, frame)
        break
      }
    }
    let departure = try #require(before)
    fixture.page = 2
    host.layoutSubtreeIfNeeded()
    var after: [NSBitmapImageRep] = []
    for _ in 0..<2 {
      try await Task.sleep(for: .milliseconds(14))
      after.append(try snapshot(host))
    }
    try export(departure.1, as: "retarget-before.png")
    try export(after[0], as: "retarget-after.png")
    let centers = after.map(markerCenter(in:))
    print("ISLAND_DIRECTION \(baseline) -> \(departure.0) -> \(centers)")
    let observed = [departure.0] + centers.compactMap { $0 }
    #expect(observed.count == 3)
    #expect(zip(observed, observed.dropFirst()).allSatisfy { abs($0 - $1) < 9 })
    try await Task.sleep(for: .milliseconds(245))
    #expect(try markerCenter(in: snapshot(host)) == nil)
  }

  @Test func nativePageStackPreservesPageStateAndRoutesRapidClicksOnlyToTheCurrentPage() async throws {
    _ = NSApplication.shared
    let fixture = PageDeckFixture()
    let size = CGSize(width: 360, height: 130)
    let host = NSHostingView(rootView: PageDeckFixtureView(fixture: fixture).frame(width: size.width, height: size.height))
    let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -10_000, y: -10_000), size: size),
      styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.makeKeyAndOrderFront(nil)
    defer { window.contentView = nil; window.close() }
    host.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(70))
    try click(CGPoint(x: size.width / 2, y: size.height / 2), in: window, host: host)
    for page in [1, 3, 2] {
      fixture.page = page
      host.layoutSubtreeIfNeeded()
      try await Task.sleep(for: .milliseconds(30))
    }
    // Click during the visible part of the new content layer's entrance.
    try await Task.sleep(for: .milliseconds(75))
    try click(CGPoint(x: size.width / 2, y: size.height / 2), in: window, host: host)
    fixture.page = 0
    host.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(280))
    try click(CGPoint(x: size.width / 2, y: size.height / 2), in: window, host: host)
    #expect(fixture.taps == [1, 201, 2])
    let bitmap = try snapshot(host)
    let color = try #require(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2))
    #expect(color.redComponent > color.greenComponent + 0.4)
    #expect(color.redComponent > color.blueComponent + 0.4)
  }

  @Test func actualWallpaperSubtabsAnimateContentAndSettleOnOnlyTheLatestPage() async throws {
    _ = NSApplication.shared
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let service = WallpaperService(directory: directory.appendingPathComponent("Wallpapers"))
    let typography = DesktopTypographyService(directory: directory.appendingPathComponent("DesktopComponents"))
    let size = CGSize(width: 692, height: 252)
    let content = WallpaperPane(service: service, typography: typography, presentation: { _ in })
      .frame(width: size.width, height: size.height).environment(\.colorScheme, .dark)
      .foregroundStyle(.white).background(Color.black)
    let host = NSHostingView(rootView: content)
    let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -10_000, y: -10_000), size: size),
      styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.makeKeyAndOrderFront(nil)
    defer { window.contentView = nil; window.close() }
    host.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(70))
    let wallpaper = try snapshot(host)
    let tabWidth = (L("壁纸") as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold)]).width
    let headerY: CGFloat = host.isFlipped ? 13 : size.height - 13
    let componentTab = CGPoint(x: tabWidth + 38, y: headerY)
    let wallpaperTab = CGPoint(x: 15, y: headerY)
    try click(componentTab, in: window, host: host)
    try await Task.sleep(for: .milliseconds(70))
    let entering = try snapshot(host)
    try click(wallpaperTab, in: window, host: host)
    try await Task.sleep(for: .milliseconds(30))
    try click(componentTab, in: window, host: host)
    try await Task.sleep(for: .milliseconds(280))
    let components = try snapshot(host)
    let scale = Double(components.pixelsWide) / size.width
    func cardPixel(_ image: NSBitmapImageRep) throws -> NSColor {
      // Sample inside the card, away from the header and rounded top edge.
      try #require(image.colorAt(x: Int(15 * scale), y: Int(52 * scale)))
    }
    let beforeRed = try cardPixel(wallpaper).redComponent
    let afterRed = try cardPixel(components).redComponent
    print("WALLPAPER_SUBTAB flipped=\(host.isFlipped) headerY=\(headerY) card red before=\(beforeRed) after=\(afterRed)")
    #expect(beforeRed < 0.02)
    #expect(afterRed > 0.04)
    try export(wallpaper, as: "wallpaper-subtab-before.png")
    try export(entering, as: "wallpaper-subtab-entering.png")
    try export(components, as: "wallpaper-subtab-components.png")
  }

  @Test func actualIslandToolbarLeadsTheRetainedWallpaperSubtabContentOnReentry() async throws {
    guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
    _ = NSApplication.shared
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store = Store(directory: directory)
    store.data.settings.widgets = []
    store.data.settings.windowManagementEnabled = false
    let suite = "CreatWall.IslandPageLayers.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    let model = AppModel(store: store, weather: Weather(defaults: defaults, automaticallyRefresh: false))
    let fixture = PageDeckFixture()
    let size = CGSize(width: 692, height: 380)
    let host = NSHostingView(rootView: LayeredIslandFixtureView(fixture: fixture, model: model, size: size))
    let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -10_000, y: -10_000), size: size),
      styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.makeKeyAndOrderFront(nil)
    defer {
      window.contentView = nil
      window.close()
      defaults.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(at: directory)
    }
    host.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(70))
    fixture.page = 3
    try await Task.sleep(for: .milliseconds(270))
    let top: CGFloat = IslandGeometry().expandedContentTop + 10
    let firstTabWidth = (L("壁纸") as NSString)
      .size(withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold)]).width
    let tabY = host.isFlipped ? top + 13 : size.height - top - 13
    try click(CGPoint(x: 34 + firstTabWidth + 38, y: tabY), in: window, host: host)
    try await Task.sleep(for: .milliseconds(270))

    func light(_ bitmap: NSBitmapImageRep, x: Range<Int>, y: Range<Int>) -> CGFloat {
      let ratio = CGFloat(bitmap.pixelsWide) / size.width
      var sum: CGFloat = 0
      for row in stride(from: y.lowerBound, to: y.upperBound, by: 2) {
        for column in stride(from: x.lowerBound, to: x.upperBound, by: 2) {
          sum += bitmap.colorAt(x: Int(CGFloat(column) * ratio), y: Int(CGFloat(row) * ratio))?.redComponent ?? 0
        }
      }
      return sum
    }
    func toolbar(_ bitmap: NSBitmapImageRep) -> CGFloat {
      light(bitmap, x: 37..<197, y: Int(top)..<Int(top + 24))
    }
    func cards(_ bitmap: NSBitmapImageRep) -> CGFloat {
      light(bitmap, x: 44..<185, y: Int(top + 42)..<Int(top + 88))
    }

    let ready = try snapshot(host)
    let fullToolbar = toolbar(ready), fullContent = cards(ready)
    #expect(fullToolbar > 20 && fullContent > 20)
    fixture.page = 0
    try await Task.sleep(for: .milliseconds(270))
    let hidden = try snapshot(host)
    #expect(toolbar(hidden) < 1 && cards(hidden) < 1)
    fixture.page = 3
    host.layoutSubtreeIfNeeded()
    var leadingFrame: NSBitmapImageRep?
    var middleFrame: NSBitmapImageRep?
    var visibleFractions: [String] = []
    for _ in 0..<9 {
      try await Task.sleep(for: .milliseconds(10))
      let frame = try snapshot(host)
      let controls = toolbar(frame) / fullToolbar
      let results = cards(frame) / fullContent
      visibleFractions.append(String(format: "%.3f/%.3f", controls, results))
      if leadingFrame == nil && controls > 0.025 && results < 0.01 { leadingFrame = frame }
      if middleFrame == nil && controls > 0.3 && results > 0.02 && results < 0.65 { middleFrame = frame }
    }
    print("ISLAND_LAYER_PROGRESS toolbar/content: \(visibleFractions.joined(separator: ", "))")
    #expect(leadingFrame != nil)
    #expect(middleFrame != nil)
    // Switching away while the content is still revealing cannot bring that
    // retained nested subtab back onto the selected Files page later.
    fixture.page = 1
    try await Task.sleep(for: .milliseconds(16))
    fixture.page = 3
    try await Task.sleep(for: .milliseconds(16))
    fixture.page = 2
    try await Task.sleep(for: .milliseconds(280))
    let files = try snapshot(host)
    #expect(cards(files) < fullContent * 0.02)

    if let leadingFrame { try export(leadingFrame, as: "island-layers-toolbar-first.png") }
    if let middleFrame { try export(middleFrame, as: "island-layers-content-entering.png") }
    try export(ready, as: "island-layers-retained-components.png")
  }

  @Test func compactHoverScalesTheNativeHostAndMaskTogetherThroughReversal() async throws {
    _ = NSApplication.shared
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store = Store(directory: directory)
    store.data.settings.windowManagementEnabled = false
    store.data.settings.hoverExpand = false
    store.data.settings.autoCollapse = false
    let suite = "CreatWall.CompactHover.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    let model = AppModel(store: store, weather: Weather(defaults: defaults, automaticallyRefresh: false))
    let screen = try #require(NSScreen.screens.first)
    let controller = IslandController(model: model, screen: screen, present: false)
    defer { controller.close(); defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: directory) }
    let surface = try #require(controller.panel.contentView)
    let compact = try #require(surface.subviews.first { $0.identifier?.rawValue == "CreatWall.Island.CompactContent" })
    let host = try #require(compact.subviews.first)
    let mask = try #require(surface.layer?.mask as? CAShapeLayer)
    surface.layoutSubtreeIfNeeded()
    let baseline = host.convert(host.bounds, to: surface)
    let originalMask = try #require(mask.path).boundingBoxOfPath
    try export(snapshot(surface), as: "compact-normal.png")

    func transforms() throws -> [CGAffineTransform] {
      let animation = try #require(compact.layer?.animation(forKey: "transform") as? CAKeyframeAnimation)
      let values = try #require(animation.values as? [NSValue])
      return values.map { CATransform3DGetAffineTransform($0.caTransform3DValue) }
    }

    controller.enter(true)
    if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
      let matrices = try transforms()
      let animation = try #require(mask.animation(forKey: "path") as? CAKeyframeAnimation)
      let paths = try #require(animation.values as? [CGPath])
      #expect(matrices.count == paths.count && animation.duration == 0.18)
      for index in [0, paths.count / 2, paths.count - 1] {
        let scale = matrices[index].a
        let box = paths[index].boundingBoxOfPath
        #expect(abs(box.width - originalMask.width * scale) < 0.01)
        #expect(abs(box.height - originalMask.height * scale) < 0.01)
        #expect(matrices[index].ty == 0)
      }
      try await Task.sleep(for: .milliseconds(55))
      controller.enter(false)
      let reversed = try transforms()
      #expect(try #require(reversed.first).a >= 1)
      #expect(try #require(reversed.first).a <= IslandMotion.compactHoverScale)
      #expect(try #require(reversed.last).a == 1)
      controller.enter(true)
    }
    try await Task.sleep(for: .milliseconds(230))
    let hovered = host.convert(host.bounds, to: surface)
    try export(snapshot(surface), as: "compact-hover.png")
    #expect(abs(hovered.width - baseline.width * IslandMotion.compactHoverScale) < 0.01)
    #expect(abs(hovered.height - baseline.height * IslandMotion.compactHoverScale) < 0.01)
    #expect(abs(hovered.minY - baseline.minY) < 0.01)
    #expect(abs(controller.panel.frame.maxY - screen.frame.maxY) <= 1 / screen.backingScaleFactor)
    let hit = CGPoint(x: hovered.midX, y: hovered.maxY - 0.5)
    #expect(compact.hitTest(hit) != nil)

    controller.expand()
    try await Task.sleep(for: .milliseconds(75))
    controller.collapse(manual: true)
    try await Task.sleep(for: .milliseconds(310))
    #expect(controller.mode == .compact)
    #expect(abs(host.convert(host.bounds, to: surface).width - hovered.width) < 0.01)
    controller.enter(false)
    try await Task.sleep(for: .milliseconds(230))
    #expect(abs(host.convert(host.bounds, to: surface).width - baseline.width) < 0.01)
    #expect(mask.animation(forKey: "path") == nil)
  }

  @Test func compactHostStaysAlignedWithThePresentedMaskDuringHoverMotion() async throws {
    guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
    _ = NSApplication.shared
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store = Store(directory: directory)
    store.data.settings.windowManagementEnabled = false
    store.data.settings.hoverExpand = false
    store.data.settings.autoCollapse = false
    let suite = "CreatWall.CompactHoverPresentation.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    let model = AppModel(store: store, weather: Weather(defaults: defaults, automaticallyRefresh: false))
    let screen = try #require(NSScreen.screens.first)
    let controller = IslandController(model: model, screen: screen, present: false)
    defer { controller.close(); defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: directory) }
    let surface = try #require(controller.panel.contentView)
    let compact = try #require(surface.subviews.first { $0.identifier?.rawValue == "CreatWall.Island.CompactContent" })
    let host = try #require(compact.subviews.first)
    let root = try #require(surface.layer)
    let mask = try #require(root.mask as? CAShapeLayer)
    let compactLayer = try #require(compact.layer)
    let hostLayer = try #require(host.layer)

    // An ordered, non-interactive desktop-level fixture has an actual CA
    // presentation tree without intercepting mouse input on the live desktop.
    controller.panel.ignoresMouseEvents = true
    controller.panel.alphaValue = 0.01
    controller.panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
    controller.panel.orderFrontRegardless()
    surface.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(120))

    func verifyFrames(_ phase: String, count: Int) async throws {
      var samples: [(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat)] = []
      for _ in 0..<count {
        try await Task.sleep(for: .milliseconds(15))
        let presentedRoot = try #require(root.presentation())
        let presentedMask = try #require(mask.presentation()?.path?.boundingBoxOfPath)
        let presentedCompact = try #require(compactLayer.presentation())
        let presentedHost = try #require(hostLayer.presentation())
        let scale = presentedCompact.affineTransform().a
        guard scale > 1.002, scale < IslandMotion.compactHoverScale - 0.002 else { continue }
        let box = presentedHost.convert(presentedHost.bounds, to: presentedRoot)
        samples.append((abs(box.midX - presentedMask.midX), abs(box.minY - presentedMask.minY),
          abs(box.width - presentedMask.width), abs(box.height - presentedMask.height)))
      }
      #expect(samples.count >= 2, "\(phase)")
      let maxX = samples.map(\.x).max() ?? .infinity
      let maxY = samples.map(\.y).max() ?? .infinity
      let maxWidth = samples.map(\.width).max() ?? .infinity
      let maxHeight = samples.map(\.height).max() ?? .infinity
      let pixel = 1 / screen.backingScaleFactor
      print("COMPACT_PRESENTATION \(phase) count=\(samples.count) dx=\(maxX) dy=\(maxY) dw=\(maxWidth) dh=\(maxHeight)")
      #expect(maxX <= pixel && maxY <= pixel, "\(phase)")
      #expect(maxWidth < 0.05 && maxHeight < 0.05, "\(phase)")
    }

    controller.enter(true)
    try await verifyFrames("enter", count: 5)
    controller.enter(false)
    try await verifyFrames("reverse before settle", count: 11)
    controller.enter(true)
    try await Task.sleep(for: .milliseconds(230))
    controller.enter(false)
    try await verifyFrames("exit from settled hover", count: 11)
  }

  private func click(_ point: CGPoint, in window: NSWindow, host: NSView) throws {
    host.layoutSubtreeIfNeeded()
    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
      let event = try #require(NSEvent.mouseEvent(with: type, location: host.convert(point, to: nil), modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
      NSApp.sendEvent(event)
    }
  }

  private func snapshot(_ view: NSView) throws -> NSBitmapImageRep {
    view.layoutSubtreeIfNeeded()
    let image = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: image)
    return image
  }

  private func export(_ image: NSBitmapImageRep, as name: String) throws {
    guard let path = ProcessInfo.processInfo.environment["CREATWALL_ISLAND_PREVIEW_DIR"] else { return }
    let data = try #require(image.representation(using: .png, properties: [:]))
    try data.write(to: URL(fileURLWithPath: path, isDirectory: true).appendingPathComponent(name), options: .atomic)
  }

  @Test func pageChangeUpdatesNativeGeometryBeforeReturningToCaller() async throws {
    _ = NSApplication.shared
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store = Store(directory: directory)
    store.data.settings.widgets = [.todos, .shortcuts, .weather, .system, .notes]
    store.data.settings.autoCollapse = false
    store.data.settings.windowManagementEnabled = false
    let suite = "CreatWall.PageTransitions.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    let model = AppModel(store: store, weather: Weather(defaults: defaults, automaticallyRefresh: false))
    let screen = try #require(NSScreen.screens.first)
    let controller = IslandController(model: model, screen: screen, present: false)
    controller.pinned = true
    defer { controller.close(); defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: directory) }
    controller.expand()
    let openingDuration = controller.panel.contentView?.layer?.mask?.animation(forKey: "path")?.duration
    controller.panel.contentView?.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(550))
    let geometry = IslandGeometry(screen: screen)
    let strip = IslandStripLayout(widgets: store.data.settings.widgets, viewportWidth: controller.expandedWidth, dateStyle: .flip)
    for tab in [1, 2, 3, 0, 1, 0] {
      let started = CACurrentMediaTime()
      controller.selectedTab = tab
      let expected = Double(geometry.expandedHeight(forTab: tab, stripHeight: strip.contentHeight))
      print("PAGE_SWITCH tab=\(tab) expected=\(expected) content=\(controller.contentHeight) panel=\(controller.panel.frame.height) elapsed_ms=\((CACurrentMediaTime()-started)*1000)")
      #expect(controller.contentHeight == expected)
      if let openingDuration, let animation = controller.panel.contentView?.layer?.mask?.animation(forKey: "path"), tab != 3 {
        #expect(animation.duration < openingDuration)
      }
      controller.panel.contentView?.layoutSubtreeIfNeeded()
      try await Task.sleep(for: .milliseconds(30))
    }
    for from in 0...3 {
      for to in 0...3 where to != from {
        controller.selectedTab = from
        controller.selectedTab = to
        #expect(controller.contentHeight == Double(geometry.expandedHeight(forTab: to, stripHeight: strip.contentHeight)))
      }
    }
    controller.selectedTab = 0
    try await Task.sleep(for: .milliseconds(600))
    #expect(controller.selectedTab == 0)
    #expect(controller.contentHeight == Double(geometry.expandedHeight(forTab: 0, stripHeight: strip.contentHeight)))
    let final = IslandGeometry.centeredFrame(in: screen.frame, size: CGSize(width: controller.expandedWidth, height: controller.contentHeight),
      topOverlap: 2 / screen.backingScaleFactor)
    print("PAGE_FINAL mode=\(controller.mode) tab=\(controller.selectedTab) expected=\(final) actual=\(controller.panel.frame) content=\(controller.contentHeight) animations=\(controller.panel.contentView?.layer?.mask?.animationKeys() ?? [])")
    #expect(abs(controller.panel.frame.height - final.height) <= 1 / screen.backingScaleFactor)
    controller.previewWidth(1100)
    let wide = IslandStripLayout(widgets: store.data.settings.widgets, viewportWidth: controller.expandedWidth, dateStyle: .flip)
    #expect(controller.contentHeight == Double(geometry.expandedHeight(forTab: 0, stripHeight: wide.contentHeight)))
    controller.selectedTab = 1
    let withoutFolders = controller.contentHeight
    store.data.folders = [AppFolder(name: "Folder", apps: [])]
    try await Task.sleep(for: .milliseconds(100))
    #expect(controller.contentHeight == withoutFolders + Double(IslandGeometry.launcherFolderRowHeight + 12))
    store.data.folders = []
    try await Task.sleep(for: .milliseconds(100))
    #expect(controller.contentHeight == withoutFolders)
    store.data.settings.islandForm = .floating
    try await Task.sleep(for: .milliseconds(450))
    #expect(abs(controller.panel.frame.maxY - (screen.frame.maxY - 4)) <= 1 / screen.backingScaleFactor)
  }
  @Test func formMorphAnimatesPositionAndCanReverseWithoutSnapping() async throws {
    _ = NSApplication.shared
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store = Store(directory: directory)
    store.data.settings.windowManagementEnabled = false
    store.data.settings.autoCollapse = false
    let suite = "CreatWall.FormMorph.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    let model = AppModel(store: store, weather: Weather(defaults: defaults, automaticallyRefresh: false))
    let screen = try #require(NSScreen.screens.first)
    let controller = IslandController(model: model, screen: screen, present: false)
    controller.pinned = true
    defer { controller.close(); defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: directory) }
    let attached = controller.panel.frame
    store.data.settings.islandForm = .floating
    try await Task.sleep(for: .milliseconds(50))
    if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
      let animation = try #require(controller.panel.contentView?.layer?.mask?.animation(forKey: "path") as? CAKeyframeAnimation)
      let paths = try #require(animation.values as? [CGPath])
      #expect(animation.duration == 0.32)
      let first = try #require(paths.first).boundingBoxOfPath
      let last = try #require(paths.last).boundingBoxOfPath
      #expect(abs(first.width - attached.width) <= 1 / screen.backingScaleFactor)
      #expect(last.width < first.width)
      #expect(last.minY > first.minY)
      #expect(paths[paths.count / 2].boundingBoxOfPath.minY > first.minY)
      store.data.settings.islandForm = .attached
      try await Task.sleep(for: .milliseconds(30))
      let reversed = try #require(controller.panel.contentView?.layer?.mask?.animation(forKey: "path") as? CAKeyframeAnimation)
      let reversePaths = try #require(reversed.values as? [CGPath])
      let resumed = try #require(reversePaths.first).boundingBoxOfPath
      #expect(resumed.width < first.width)
      #expect(resumed.width > last.width)
    } else { store.data.settings.islandForm = .attached }
    try await Task.sleep(for: .milliseconds(450))
    #expect(abs(controller.panel.frame.maxY - screen.frame.maxY) <= 1 / screen.backingScaleFactor)
    #expect(abs(controller.panel.frame.width - attached.width) <= 1 / screen.backingScaleFactor)
    // At this width the smaller floating insets remove the need for a dock.
    // The old dock must shrink with the shell rather than disappear in frame 1.
    store.data.settings.widgets = [.weather, .apps, .system]
    let strip = IslandStripLayout(widgets: store.data.settings.widgets, viewportWidth: 760, dateStyle: .flip)
    store.data.settings.width = Double(strip.naturalWidth - 12)
    try await Task.sleep(for: .milliseconds(50))
    controller.expand()
    try await Task.sleep(for: .milliseconds(550))
    let previousPath = try #require(controller.panel.contentView?.layer?.mask as? CAShapeLayer).path
    store.data.settings.islandForm = .floating
    try await Task.sleep(for: .milliseconds(40))
    if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
      let animation = try #require(controller.panel.contentView?.layer?.mask?.animation(forKey: "path") as? CAKeyframeAnimation)
      let paths = try #require(animation.values as? [CGPath])
      let first = try #require(paths.first)
      let previousPath = try #require(previousPath)
      let gap = CGPoint(x: 28, y: previousPath.boundingBoxOfPath.maxY - 10)
      #expect(!previousPath.contains(gap))
      #expect(first.contains(gap) == previousPath.contains(gap))
    }
    try await Task.sleep(for: .milliseconds(450))
    #expect(controller.mode == .expanded)
    #expect(abs(controller.panel.frame.maxY - (screen.frame.maxY - 4)) <= 1 / screen.backingScaleFactor)
  }

}
