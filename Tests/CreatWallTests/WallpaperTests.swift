import AppKit
import AVFoundation
import ImageIO
import Testing
@testable import CreatWall

@MainActor struct WallpaperTests {
  func fixture() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("wallpaper-test-\(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return root
  }
  func image(at url: URL) throws {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 20,
      bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    try bitmap.representation(using: .png, properties: [:])!.write(to: url)
  }
  @Test func importedCopyAndThumbnailSurviveSourceRemovalAndRestart() async throws {
    let root = try fixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let source = root.appendingPathComponent("source.png")
    try image(at: source)
    let directory = root.appendingPathComponent("library")
    let service = WallpaperService(directory: directory)
    #expect(service.canUse)
    await service.importFiles([source])
    #expect(service.error == nil)
    let item = try #require(service.items.first)
    try FileManager.default.removeItem(at: source)
    let restored = WallpaperService(directory: directory)
    #expect(restored.items == [item])
    #expect(NSImage(contentsOf: restored.url(for: item)) != nil)
    #expect(NSImage(contentsOf: restored.thumbnailURL(for: item)) != nil)
  }
  @Test func corruptMediaDoesNotEnterLibraryAndBatchContinues() async throws {
    let root = try fixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let bad = root.appendingPathComponent("bad.mp4")
    try Data("not media".utf8).write(to: bad)
    let good = root.appendingPathComponent("good.png")
    try image(at: good)
    let service = WallpaperService(directory: root.appendingPathComponent("library"))
    await service.importFiles([bad, good])
    #expect(service.items.count == 1)
    #expect(service.items.first?.name == "good.png")
    #expect(service.error != nil)
    #expect(try FileManager.default.contentsOfDirectory(atPath: service.directory.path).count == 3)
  }
  @Test func deniedAccessCannotImportOrApply() async throws {
    let root = try fixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let source = root.appendingPathComponent("source.png")
    try image(at: source)
    var allowed = true
    let service = WallpaperService(directory: root.appendingPathComponent("library"), access: { allowed })
    await service.importFiles([source])
    let item = try #require(service.items.first)
    allowed = false
    await service.importFiles([source])
    #expect(service.items.count == 1)
    #expect(service.error != nil)
    if let screen = NSScreen.main {
      let before = NSWorkspace.shared.desktopImageURL(for: screen)
      service.apply(item, to: screen)
      #expect(NSWorkspace.shared.desktopImageURL(for: screen) == before)
      #expect(service.displays.isEmpty)
    }
    service.start()
    service.shutdown()
  }
  @Test func unreadableIndexIsPreserved() async throws {
    let root = try fixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let index = root.appendingPathComponent("library.json")
    let original = Data("broken index".utf8)
    try original.write(to: index)
    let source = root.appendingPathComponent("source.png")
    try image(at: source)
    let service = WallpaperService(directory: root)
    await service.importFiles([source])
    #expect(service.items.isEmpty)
    #expect(try Data(contentsOf: index) == original)
  }
  @Test func wallpaperPageHasRoomForScrollableGrid() {
    let geometry = IslandGeometry()
    #expect(geometry.expandedHeight(forTab: 3) == geometry.expandedHeight(forTab: 2))
  }
  @Test func wallpaperPagesFitViewportAndClampAfterResize() {
    let layout = WallpaperPageLayout(size: CGSize(width: 692, height: 290), itemCount: 24)
    #expect(layout.columns == 4)
    #expect(layout.rows == 2)
    #expect(layout.pageSize == 8)
    #expect(layout.pageCount == 3)
    #expect(layout.clampedPage(-1) == 0)
    #expect(layout.clampedPage(3) == 2)
    let narrow = WallpaperPageLayout(size: CGSize(width: 310, height: 160), itemCount: 9)
    #expect(narrow.columns == 2 && narrow.rows == 1 && narrow.pageCount == 5)
    #expect(WallpaperPageLayout(size: .zero, itemCount: 0).pageCount == 1)
    #expect(WallpaperPageLayout(size: CGSize(width: 692, height: 290), itemCount: 8).pageCount == 1)
  }

}
