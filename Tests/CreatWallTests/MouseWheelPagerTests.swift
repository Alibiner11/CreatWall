import AppKit
import SwiftUI
import Testing
@testable import CreatWall

@MainActor private func wheelEvent(vertical: Int32, horizontal: Int32 = 0, precise: Bool = false,
                                  timestamp: Double = 1) throws -> NSEvent {
  let cg = try #require(CGEvent(scrollWheelEvent2Source: nil, units: precise ? .pixel : .line, wheelCount: 2,
                               wheel1: vertical, wheel2: horizontal, wheel3: 0))
  cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: precise ? 1 : 0)
  cg.timestamp = UInt64(timestamp * 1_000_000_000)
  return try #require(NSEvent(cgEvent: cg))
}

@Test @MainActor func launcherPagingAcceptsBothAxesAndLimitsEachTouchGestureToOnePage() throws {
  let host = NSHostingView(rootView: AppScrollView {
    Color.clear.frame(width: 700, height: 200)
      .background { MouseWheelPager(mode: .launcher) { _ in }.frame(width: 0, height: 0) }
  }.frame(width: 700, height: 220))
  let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 220),
                        styleMask: .borderless, backing: .buffered, defer: false)
  window.contentView = host
  host.layoutSubtreeIfNeeded()
  defer { window.contentView = nil }
  func marker(in view: NSView) -> MouseWheelPager.Surface? {
    if let surface = view as? MouseWheelPager.Surface { return surface }
    return view.subviews.lazy.compactMap { marker(in: $0) }.first
  }
  let surface = try #require(marker(in: host))
  let scroll = try #require(surface.enclosingScrollView)
  let point = scroll.convert(NSPoint(x: 350, y: 50), to: nil)
  var steps: [Int] = []
  surface.step = { steps.append($0) }
  #expect(surface.consume(try wheelEvent(vertical: -1), at: point))
  #expect(steps == [1])
  #expect(surface.consume(try wheelEvent(vertical: 1, timestamp: 2), at: point))
  #expect(steps == [1, -1])
  #expect(surface.consume(try wheelEvent(vertical: 0, horizontal: -15, precise: true, timestamp: 3), at: point))
  #expect(steps.count == 2)
  #expect(surface.consume(try wheelEvent(vertical: 0, horizontal: -20, precise: true, timestamp: 3.02), at: point))
  #expect(steps == [1, -1, 1])
  #expect(surface.consume(try wheelEvent(vertical: 0, horizontal: -80, precise: true, timestamp: 3.1), at: point))
  #expect(steps.count == 3)
  #expect(surface.consume(try wheelEvent(vertical: 0, horizontal: 40, precise: true, timestamp: 4), at: point))
  #expect(steps == [1, -1, 1, -1])
  #expect(surface.consume(try wheelEvent(vertical: -40, precise: true, timestamp: 5), at: point))
  #expect(steps.last == 1 && steps.count == 5)
}

@Test @MainActor func mousePagingMapsBothWheelTypesAndLeavesHorizontalGesturesAlone() throws {
  for precise in [false, true] {
    #expect(MouseWheelPager.direction(for: try wheelEvent(vertical: -1, precise: precise)) == 1)
    #expect(MouseWheelPager.direction(for: try wheelEvent(vertical: 1, precise: precise)) == -1)
    #expect(MouseWheelPager.direction(for: try wheelEvent(vertical: 0, horizontal: -1, precise: precise)) == nil)
  }
}

@Test @MainActor func mousePagingRoutesFromActualSwiftUIScrollHostAndStopsWhenDisabled() throws {
  let layout = IslandStripLayout(widgets: Widget.allCases, viewportWidth: 700, dateStyle: .flip)
  var offset: CGFloat = 0
  var targets: [CreatWall.Widget] = []
  let host = NSHostingView(rootView: AppScrollView(.horizontal) {
    Color.clear.frame(width: 1400, height: 112)
      .background {
        MouseWheelPager { direction in
          if let target = layout.neighbor(offset: offset, direction: direction) {
            targets.append(target)
            offset = layout.offset(centeredOn: target)
          }
        }.frame(width: 0, height: 0)
      }
  }.frame(width: 700, height: 122))
  let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 122),
                        styleMask: .borderless, backing: .buffered, defer: false)
  window.contentView = host
  host.layoutSubtreeIfNeeded()
  defer { window.contentView = nil }
  func marker(in view: NSView) -> MouseWheelPager.Surface? {
    if let surface = view as? MouseWheelPager.Surface { return surface }
    return view.subviews.lazy.compactMap { marker(in: $0) }.first
  }
  let surface = try #require(marker(in: host))
  let scroll = try #require(surface.enclosingScrollView)
  let point = scroll.convert(NSPoint(x: 350, y: 50), to: nil)
  #expect(surface.consume(try wheelEvent(vertical: -1, precise: true), at: point))
  #expect(targets.count == 1 && offset > 0)
  let advanced = offset
  #expect(surface.consume(try wheelEvent(vertical: -1, precise: true, timestamp: 1.05), at: point))
  #expect(targets.count == 1) // One physical wheel burst is throttled.
  #expect(surface.consume(try wheelEvent(vertical: 1, timestamp: 2), at: point))
  #expect(targets.count == 2 && offset < advanced)
  #expect(!surface.consume(try wheelEvent(vertical: 0, horizontal: -1, precise: true), at: point))
  #expect(!surface.consume(try wheelEvent(vertical: -1), at: NSPoint(x: -20, y: -20)))
  surface.enabled = false
  #expect(!surface.consume(try wheelEvent(vertical: -1, timestamp: 3), at: point))
  #expect(targets.count == 2)
}

@Test @MainActor func mousePagingLeavesOverflowingInnerEditorsInControlEvenWithHiddenScrollers() throws {
  let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 122),
                        styleMask: .borderless, backing: .buffered, defer: false)
  let outer = NSScrollView(frame: NSRect(x: 0, y: 0, width: 700, height: 122))
  let document = NSView(frame: NSRect(x: 0, y: 0, width: 1400, height: 112))
  let surface = MouseWheelPager.Surface(frame: .zero)
  var steps = 0
  surface.step = { _ in steps += 1 }
  document.addSubview(surface)
  let inner = NSScrollView(frame: NSRect(x: 50, y: 0, width: 200, height: 100))
  inner.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 500))
  inner.hasVerticalScroller = false
  document.addSubview(inner)
  outer.documentView = document
  window.contentView = outer
  defer { window.contentView = nil }
  let point = inner.convert(NSPoint(x: 70, y: 40), to: nil)
  #expect(!surface.consume(try wheelEvent(vertical: -1, precise: true), at: point))
  #expect(steps == 0)
}

@Test @MainActor func launcherPaneRoutesWheelIntoItsDisplayedApplicationPage() throws {
  let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: directory) }
  let store = Store(directory: directory)
  let catalog = AppCatalog()
  catalog.apps = (1...43).map {
    ApplicationItem(name: String(format: "Application %02d", $0),
      url: directory.appendingPathComponent("App\($0).app"), icon: NSImage(size: NSSize(width: 36, height: 36)))
  }
  store.data.appOrder = catalog.apps.map(\.id)
  let host = NSHostingView(rootView: LauncherPane(store: store, catalog: catalog, showPreview: false)
    .frame(width: 700, height: 320).environment(\.colorScheme, .dark))
  let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 320),
                        styleMask: .borderless, backing: .buffered, defer: false)
  window.contentView = host
  defer { window.contentView = nil }
  host.layoutSubtreeIfNeeded()
  func marker(in view: NSView) -> MouseWheelPager.Surface? {
    if let surface = view as? MouseWheelPager.Surface { return surface }
    return view.subviews.lazy.compactMap { marker(in: $0) }.first
  }
  func snapshot() throws -> Data {
    host.layoutSubtreeIfNeeded()
    let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: bitmap)
    return try #require(bitmap.representation(using: .png, properties: [:]))
  }
  let first = try snapshot()
  let surface = try #require(marker(in: host))
  #expect(surface.mode == .launcher && surface.enabled)
  let scroll = try #require(surface.enclosingScrollView)
  let point = scroll.convert(NSPoint(x: scroll.bounds.midX, y: scroll.bounds.midY), to: nil)
  #expect(surface.consume(try wheelEvent(vertical: -1), at: point))
  RunLoop.main.run(until: Date().addingTimeInterval(0.3))
  let next = try snapshot()
  #expect(next != first)
  let currentSurface = try #require(marker(in: host))
  #expect(currentSurface.consume(try wheelEvent(vertical: 0, horizontal: 40, precise: true, timestamp: 2), at: point))
  RunLoop.main.run(until: Date().addingTimeInterval(0.3))
  #expect(try snapshot() != next)
}

@Test @MainActor func settingsAndFullscreenLaunchersKeepFooterAtTheBottomAcrossPages() throws {
  for fullscreen in [false, true] {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = Store(directory: directory)
    let catalog = AppCatalog()
    catalog.apps = (1...(fullscreen ? 39 : 25)).map {
      ApplicationItem(name: String(format: "Application %02d", $0),
        url: directory.appendingPathComponent("App\($0).app"), icon: NSImage(size: NSSize(width: 48, height: 48)))
    }
    store.data.appOrder = catalog.apps.map(\.id)
    let size = NSSize(width: fullscreen ? 1400 : 900, height: fullscreen ? 1000 : 720)
    let host = NSHostingView(rootView: LauncherPane(store: store, catalog: catalog, fullscreen: fullscreen)
      .frame(width: size.width, height: size.height).foregroundStyle(.black).background(.white)
      .environment(\.colorScheme, .light))
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                          styleMask: .borderless, backing: .buffered, defer: false)
    window.contentView = host
    defer { window.contentView = nil }
    func marker(in view: NSView) -> MouseWheelPager.Surface? {
      if let surface = view as? MouseWheelPager.Surface { return surface }
      return view.subviews.lazy.compactMap { marker(in: $0) }.first
    }
    func snapshot() throws -> NSBitmapImageRep {
      host.layoutSubtreeIfNeeded()
      let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
      host.cacheDisplay(in: host.bounds, to: bitmap)
      return bitmap
    }
    func footerRows(_ bitmap: NSBitmapImageRep) -> [Int] {
      let scale = CGFloat(bitmap.pixelsHigh) / size.height
      let firstRow = bitmap.pixelsHigh - Int(90 * scale)
      return (firstRow..<bitmap.pixelsHigh).filter { y in
        (0..<bitmap.pixelsWide).contains { x in
          guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return false }
          return min(color.redComponent, color.greenComponent, color.blueComponent) < 0.7
        }
      }
    }
    let first = try snapshot()
    let originalRows = footerRows(first)
    #expect(!originalRows.isEmpty)
    #expect((originalRows.last ?? 0) > first.pixelsHigh - 30)
    let surface = try #require(marker(in: host))
    #expect(surface.enabled && surface.mode == .launcher)
    let scroll = try #require(surface.enclosingScrollView)
    let point = scroll.convert(NSPoint(x: scroll.bounds.midX, y: scroll.bounds.midY), to: nil)
    #expect(surface.consume(try wheelEvent(vertical: -1), at: point))
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    let last = try snapshot()
    #expect(footerRows(last) == originalRows)
    #expect(first.representation(using: .png, properties: [:]) != last.representation(using: .png, properties: [:]))
    #expect(try #require(marker(in: host)).consume(
      try wheelEvent(vertical: 0, horizontal: 40, precise: true, timestamp: 2), at: point))
    RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    #expect(footerRows(try snapshot()) == originalRows)
  }
}
