import AppKit
import SwiftUI
import XCTest
@testable import CreatWall

@MainActor final class WallpaperIslandTests: XCTestCase {
  func testIslandHorizontalPagesAndPickerCancel() async throws {
    try XCTSkipUnless(ProcessInfo.processInfo.environment["CREATWALL_WALLPAPER_LIVE_TEST"] == "1")
    _ = NSApplication.shared
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("wallpaper-island-\(UUID())")
    let store = Store(directory: root)
    store.data.settings.autoCollapse = false
    store.data.settings.hoverExpand = false
    let suite = "wallpaper-island-\(UUID())"
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    let model = AppModel(store: store, weather: Weather(defaults: defaults, automaticallyRefresh: false))
    let controller = IslandController(model: model, screen: try XCTUnwrap(NSScreen.main))
    defer {
      controller.close()
      defaults.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(at: root)
    }
    let fixture = root.appendingPathComponent("sample.png")
    let image = NSImage(size: NSSize(width: 240, height: 140), flipped: false) { rect in
      NSColor.systemTeal.setFill(); rect.fill()
      NSColor.systemIndigo.setFill(); NSBezierPath(ovalIn: rect.insetBy(dx: 40, dy: 25)).fill()
      return true
    }
    let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil)))
    try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: fixture)
    await model.wallpapers.importFiles(Array(repeating: fixture, count: 24))
    XCTAssertEqual(model.wallpapers.items.count, 24)
    controller.expand()
    try await Task.sleep(for: .milliseconds(750))
    func click(_ point: NSPoint) throws {
      let surface = try XCTUnwrap(controller.panel.contentView)
      let location = surface.convert(point, to: nil)
      for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: controller.panel.windowNumber,
          context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
        NSApp.sendEvent(event)
      }
    }
    try click(NSPoint(x: 183, y: IslandGeometry(screen: controller.screen).toolbarTopInset + 11))
    try await Task.sleep(for: .milliseconds(400))
    XCTAssertEqual(controller.selectedTab, 3)
    let surface = try XCTUnwrap(controller.panel.contentView)
    surface.layoutSubtreeIfNeeded()
    func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    let scroll = try XCTUnwrap(descendants(surface).compactMap { $0 as? NSScrollView }.first {
      ($0.documentView?.bounds.width ?? 0) > $0.contentView.bounds.width + 100
    })
    XCTAssertFalse(scroll.hasVerticalScroller)
    XCTAssertFalse(scroll.hasHorizontalScroller)
    let before = scroll.contentView.bounds.origin.x
    let pager = try XCTUnwrap(descendants(scroll).compactMap { $0 as? MouseWheelPager.Surface }.first { $0.enabled })
    let wheel = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -240, wheel2: 0, wheel3: 0))
    let location = scroll.convert(NSPoint(x: scroll.bounds.midX, y: scroll.bounds.midY), to: nil)
    XCTAssertTrue(pager.consume(try XCTUnwrap(NSEvent(cgEvent: wheel)), at: location))
    try await Task.sleep(for: .milliseconds(400))
    XCTAssertGreaterThan(scroll.contentView.bounds.origin.x, before)
    // Three pages of eight wallpapers: click the first bottom dot to return.
    try click(NSPoint(x: surface.bounds.midX - 14, y: surface.bounds.height - 20))
    try await Task.sleep(for: .milliseconds(400))
    XCTAssertEqual(scroll.contentView.bounds.origin.x, before, accuracy: 1)
    if let capture = ProcessInfo.processInfo.environment["CREATWALL_WALLPAPER_CAPTURE"] {
      let snapshot = try XCTUnwrap(surface.bitmapImageRepForCachingDisplay(in: surface.bounds))
      surface.cacheDisplay(in: surface.bounds, to: snapshot)
      try XCTUnwrap(snapshot.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: capture))
    }
    var foundPicker = false
    let cancel = Timer(timeInterval: 0.3, repeats: true) { _ in
      if let picker = NSApp.modalWindow as? NSOpenPanel {
        foundPicker = true
        XCTAssertTrue(picker.allowsMultipleSelection)
        XCTAssertFalse(picker.canChooseDirectories)
        picker.cancel(nil)
      }
    }
    RunLoop.main.add(cancel, forMode: .modalPanel)
    try click(NSPoint(x: controller.panel.contentView!.bounds.width - 76,
      y: IslandGeometry(screen: controller.screen).expandedContentTop + 24))
    for _ in 0..<20 {
      if foundPicker { break }
      try await Task.sleep(for: .milliseconds(100))
    }
    cancel.invalidate()
    XCTAssertTrue(foundPicker)
    XCTAssertEqual(model.wallpapers.items.count, 24)
    XCTAssertEqual(controller.panel.level, .statusBar)
  }
}
