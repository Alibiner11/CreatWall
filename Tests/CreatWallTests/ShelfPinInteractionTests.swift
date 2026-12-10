import AppKit
import SwiftUI
import Testing
@testable import CreatWall

@Suite(.serialized) @MainActor
struct ShelfPinInteractionTests {
  @Test func clickingSameFilePinTwiceDoesNotPinItsNeighbor() async throws {
    _ = NSApplication.shared
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store = Store(directory: directory)
    defer { try? FileManager.default.removeItem(at: directory) }
    for name in ["First", "Second", "Third"] {
      let folder = directory.appendingPathComponent(name, isDirectory: true)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      store.addFiles([folder])
    }
    let pane = FilesPane(store: store, compact: true)
    let host = NSHostingView(rootView: pane.frame(width: 700, height: 360).environment(\.colorScheme, .dark))
    let window = NSWindow(contentRect: NSRect(x: 180, y: 180, width: 700, height: 360),
      styleMask: [.titled], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.makeKeyAndOrderFront(nil)
    defer { window.contentView = nil; window.close() }
    try await Task.sleep(for: .milliseconds(200))
    host.layoutSubtreeIfNeeded()
    let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: bitmap)
    try #require(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: "/tmp/creatwall-shelf-pin.png"))
    let originalOrder = pane.items.map(\.id)
    var expected = Set<UUID>()
    for rank in [1, 1, 2, 0, 2] {
      host.layoutSubtreeIfNeeded()
      // Centers observed in the rendered 700pt fixture; native events test
      // the hit area as well as dispatch to the correct file on repeated clicks.
      let point = host.convert(NSPoint(x: 26 + 140 * rank, y: 141), to: nil)
      for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        let event = try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
          context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
        NSApp.sendEvent(event)
      }
      try await Task.sleep(for: .milliseconds(150))
      let target = originalOrder[rank]
      if expected.contains(target) { expected.remove(target) } else { expected.insert(target) }
      #expect(pane.items.map(\.id) == originalOrder)
      #expect(Set(store.data.shelf.filter(\.pinned).map(\.id)) == expected)
    }
    let reloaded = Store(directory: directory)
    #expect(Set(reloaded.data.shelf.filter(\.pinned).map(\.id)) == expected)
    #expect(reloaded.data.shelf.map(\.id) == store.data.shelf.map(\.id))
  }
}
