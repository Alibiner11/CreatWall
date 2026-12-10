import AppKit
import AVFoundation
import CoreVideo
import XCTest
@testable import CreatWall

@MainActor final class WallpaperLiveTests: XCTestCase {
  func waitForDesktop(_ url: URL, screen: NSScreen) async throws {
    for _ in 0..<40 {
      if NSWorkspace.shared.desktopImageURL(for: screen) == url { return }
      try await Task.sleep(for: .milliseconds(100))
    }
    XCTFail("Desktop did not acknowledge image: \(url.lastPathComponent)")
  }
  func testRealDesktopImageVideoLoopAndRestore() async throws {
    try XCTSkipUnless(ProcessInfo.processInfo.environment["CREATWALL_WALLPAPER_LIVE_TEST"] == "1",
      "Opt-in test temporarily changes the desktop and restores its original image.")
    _ = NSApplication.shared
    let screen = try XCTUnwrap(NSScreen.main)
    let original = try XCTUnwrap(NSWorkspace.shared.desktopImageURL(for: screen))
    let options = NSWorkspace.shared.desktopImageOptions(for: screen) ?? [:]
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("wallpaper-live-\(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let service = WallpaperService(directory: root.appendingPathComponent("library"))
    defer {
      service.shutdown()
      try? NSWorkspace.shared.setDesktopImageURL(original, for: screen, options: options)
      try? FileManager.default.removeItem(at: root)
    }
    let still = root.appendingPathComponent("still.png")
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 96, pixelsHigh: 64,
      bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: still)
    let movie = root.appendingPathComponent("loop.mp4")
    let writer = try AVAssetWriter(outputURL: movie, fileType: .mp4)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
      AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 96, AVVideoHeightKey: 64])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input,
      sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
        kCVPixelBufferWidthKey as String: 96, kCVPixelBufferHeightKey as String: 64])
    writer.add(input)
    XCTAssertTrue(writer.startWriting())
    writer.startSession(atSourceTime: .zero)
    for frame in 0..<12 {
      while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(10)) }
      var buffer: CVPixelBuffer?
      CVPixelBufferPoolCreatePixelBuffer(nil, try XCTUnwrap(adaptor.pixelBufferPool), &buffer)
      let pixel = try XCTUnwrap(buffer)
      CVPixelBufferLockBaseAddress(pixel, [])
      memset(CVPixelBufferGetBaseAddress(pixel), Int32(frame * 20), CVPixelBufferGetDataSize(pixel))
      CVPixelBufferUnlockBaseAddress(pixel, [])
      XCTAssertTrue(adaptor.append(pixel, withPresentationTime: CMTime(value: Int64(frame), timescale: 30)))
    }
    input.markAsFinished()
    await writer.finishWriting()
    XCTAssertEqual(writer.status, .completed)
    await service.importFiles([still, movie])
    XCTAssertEqual(service.items.count, 2, service.error ?? "")
    let image = try XCTUnwrap(service.items.first { $0.kind == .image })
    service.apply(image, to: screen)
    XCTAssertNil(service.error)
    try await waitForDesktop(service.url(for: image), screen: screen)
    let video = try XCTUnwrap(service.items.first { $0.kind == .video })
    service.apply(video, to: screen)
    XCTAssertNil(service.error)
    service.start()
    let window = try XCTUnwrap(NSApp.windows.compactMap { $0 as? WallpaperVideoWindow }.first { $0.isVisible })
    XCTAssertTrue(window.ignoresMouseEvents)
    XCTAssertFalse(window.canBecomeKey)
    XCTAssertLessThan(window.level.rawValue, Int(CGWindowLevelForKey(.desktopIconWindow)))
    for _ in 0..<40 {
      if window.completedLoops >= 2 { break }
      try await Task.sleep(for: .milliseconds(100))
    }
    XCTAssertGreaterThanOrEqual(window.completedLoops, 2)
    XCTAssertEqual(window.player.status, .readyToPlay)
    // A system wake does not imply the displays have woken as well.
    let center = NSWorkspace.shared.notificationCenter
    center.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
    center.post(name: NSWorkspace.willSleepNotification, object: nil)
    center.post(name: NSWorkspace.didWakeNotification, object: nil)
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertEqual(window.player.rate, 0, "Keep video paused until the display wakes")
    center.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertGreaterThan(window.player.rate, 0)
    // A failed catalog write must not stop the selected video or change the desktop.
    let index = service.directory.appendingPathComponent("library.json")
    let backup = service.directory.appendingPathComponent("library.backup")
    try FileManager.default.moveItem(at: index, to: backup)
    try FileManager.default.createDirectory(at: index, withIntermediateDirectories: false)
    service.apply(image, to: screen)
    XCTAssertNotNil(service.error)
    XCTAssertTrue(window.isVisible, "Catalog write failure must preserve the running wallpaper")
    service.stopVideo(on: screen)
    XCTAssertNotNil(service.error)
    XCTAssertTrue(window.isVisible, "Failed stop persistence must preserve the current video")
    try FileManager.default.removeItem(at: index)
    try FileManager.default.moveItem(at: backup, to: index)
    service.shutdown()
    XCTAssertFalse(window.isVisible)
    let restarted = WallpaperService(directory: service.directory)
    restarted.start()
    let restored = try XCTUnwrap(NSApp.windows.compactMap { $0 as? WallpaperVideoWindow }.first { $0.isVisible })
    restarted.stopVideo(on: screen)
    XCTAssertFalse(restored.isVisible)
    XCTAssertTrue(restarted.displays.isEmpty)
    restarted.shutdown()
    try NSWorkspace.shared.setDesktopImageURL(original, for: screen, options: options)
    try await waitForDesktop(original, screen: screen)
  }
}
