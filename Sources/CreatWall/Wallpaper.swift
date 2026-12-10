import AppKit
import AVFoundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import os

struct WallpaperItem: Codable, Identifiable, Equatable {
  enum Kind: String, Codable { case image, video }
  var id: UUID
  var name: String
  var kind: Kind
  var filename: String
}

private struct WallpaperLibrary: Codable {
  var items: [WallpaperItem] = []
  var displays: [String: UUID] = [:]
}

@MainActor final class WallpaperService: ObservableObject {
  @Published private(set) var items: [WallpaperItem] = []
  @Published private(set) var displays: [String: UUID] = [:]
  @Published private(set) var busy = false
  @Published var error: String?
  let directory: URL
  private let access: () -> Bool
  private var writeBlocked = false
  private var windows: [String: WallpaperVideoWindow] = [:]
  private var observers: [NSObjectProtocol] = []
  private var sleeping = false
  private var displaysSleeping = false
  private var shouldPlay: Bool { !sleeping && !displaysSleeping && canUse }
  private let logger = Logger(subsystem: "com.creatwall.desktop", category: "wallpaper")

  // Current public and developer builds are free. A future verified entitlement provider
  // connects here; import, apply and restored playback all use this same decision.
  nonisolated static var defaultAccess: Bool { true }
  var canUse: Bool { access() }
  init(directory: URL, access: @escaping () -> Bool = { WallpaperService.defaultAccess }) {
    self.directory = directory
    self.access = access
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      let index = directory.appendingPathComponent("library.json")
      if FileManager.default.fileExists(atPath: index.path) {
        let library = try JSONDecoder().decode(WallpaperLibrary.self, from: Data(contentsOf: index))
        items = library.items
        displays = library.displays
      }
    } catch {
      writeBlocked = true
      self.error = L("无法读取壁纸库：{0}。未覆盖原文件。", error.localizedDescription)
    }
  }
  func start() {
    guard observers.isEmpty else { return }
    observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
      object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.restoreVideos() } })
    for (name, sleep, display) in [(NSWorkspace.screensDidSleepNotification, true, true),
      (NSWorkspace.screensDidWakeNotification, false, true), (NSWorkspace.willSleepNotification, true, false),
      (NSWorkspace.didWakeNotification, false, false)] {
      observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) {
        [weak self] _ in Task { @MainActor in
          guard let self else { return }
          if display { self.displaysSleeping = sleep } else { self.sleeping = sleep }
          for window in self.windows.values { window.setPlaying(self.shouldPlay) }
        }
      })
    }
    restoreVideos()
  }
  func shutdown() {
    for observer in observers {
      NotificationCenter.default.removeObserver(observer)
      NSWorkspace.shared.notificationCenter.removeObserver(observer)
    }
    observers.removeAll()
    windows.values.forEach { $0.stop() }
    windows.removeAll()
  }
  private func requireAccess() throws {
    guard canUse else { throw failure(L("壁纸需要有效订阅，当前尚未开放购买。")) }
    guard !writeBlocked else { throw failure(L("壁纸库无法读取，请先处理读取错误。")) }
  }
  private func failure(_ text: String) -> NSError {
    NSError(domain: "CreatWall.Wallpaper", code: 1, userInfo: [NSLocalizedDescriptionKey: text])
  }
  private func save(items: [WallpaperItem], displays: [String: UUID]) throws {
    try JSONEncoder().encode(WallpaperLibrary(items: items, displays: displays))
      .write(to: directory.appendingPathComponent("library.json"), options: .atomic)
    self.items = items
    self.displays = displays
  }
  func url(for item: WallpaperItem) -> URL { directory.appendingPathComponent(item.filename) }
  func thumbnailURL(for item: WallpaperItem) -> URL { directory.appendingPathComponent("\(item.id).jpg") }

  func chooseFiles(presentation: (Bool) -> Void) async {
    do { try requireAccess() } catch { self.error = error.localizedDescription; return }
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.jpeg, .png, .heic, .tiff, .mpeg4Movie, .quickTimeMovie, UTType(filenameExtension: "m4v") ?? .movie]
    panel.allowsMultipleSelection = true
    panel.canChooseDirectories = false
    presentation(true)
    let result = IslandPanel.runFilePicker(panel, aboveIsland: true)
    presentation(false)
    guard result == .OK else { return }
    await importFiles(panel.urls)
  }
  func importFiles(_ urls: [URL]) async {
    guard !busy else { return }
    do { try requireAccess() } catch { self.error = error.localizedDescription; return }
    busy = true
    error = nil
    defer { busy = false }
    for source in urls {
      let granted = source.startAccessingSecurityScopedResource()
      defer { if granted { source.stopAccessingSecurityScopedResource() } }
      let id = UUID()
      let ext = source.pathExtension.lowercased()
      let destination = directory.appendingPathComponent("\(id).\(ext)")
      let thumb = directory.appendingPathComponent("\(id).jpg")
      do {
        try requireAccess()
        guard source.isFileURL else { throw failure(L("请选择本地图片或视频。")) }
        let kind: WallpaperItem.Kind
        switch ext {
        case "jpg", "jpeg", "png", "heic", "tif", "tiff": kind = .image
        case "mp4", "mov", "m4v": kind = .video
        default: throw failure(L("不支持此壁纸格式。"))
        }
        // Copy before decoding: the private library remains usable after the source moves.
        try await Task.detached {
          try FileManager.default.copyItem(at: source, to: destination)
        }.value
        let image: CGImage
        if kind == .image {
          guard let input = CGImageSourceCreateWithURL(destination as CFURL, nil),
            let decoded = CGImageSourceCreateThumbnailAtIndex(input, 0, [
              kCGImageSourceCreateThumbnailFromImageAlways: true,
              kCGImageSourceThumbnailMaxPixelSize: 480,
              kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary)
          else { throw failure(L("无法解码此图片。")) }
          image = decoded
        } else {
          let asset = AVURLAsset(url: destination)
          guard try await asset.load(.isPlayable), !(try await asset.loadTracks(withMediaType: .video)).isEmpty,
            try await asset.load(.duration).seconds.isFinite,
            try await asset.load(.duration).seconds > 0 else { throw failure(L("无法播放此视频。")) }
          let generator = AVAssetImageGenerator(asset: asset)
          generator.appliesPreferredTrackTransform = true
          generator.maximumSize = CGSize(width: 480, height: 300)
          image = try await generator.image(at: .zero).image
        }
        guard let output = CGImageDestinationCreateWithURL(thumb as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
          else { throw failure(L("无法生成壁纸缩略图。")) }
        CGImageDestinationAddImage(output, image, nil)
        guard CGImageDestinationFinalize(output) else { throw failure(L("无法保存壁纸缩略图。")) }
        try requireAccess()
        let item = WallpaperItem(id: id, name: source.lastPathComponent, kind: kind, filename: destination.lastPathComponent)
        try save(items: items + [item], displays: displays)
        logger.info("Imported wallpaper \(id.uuidString, privacy: .public)")
      } catch {
        try? FileManager.default.removeItem(at: destination)
        try? FileManager.default.removeItem(at: thumb)
        self.error = L("导入 {0} 失败：{1}", source.lastPathComponent, error.localizedDescription)
      }
    }
  }
  static func displayKey(_ screen: NSScreen) -> String {
    (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.stringValue ?? "unknown"
  }
  func apply(_ item: WallpaperItem, to screen: NSScreen) {
    do {
      try requireAccess()
      guard items.contains(item), FileManager.default.fileExists(atPath: url(for: item).path) else {
        throw failure(L("找不到壁纸文件，请重新导入。"))
      }
      let key = Self.displayKey(screen)
      let previous = displays
      var next = displays
      next[key] = item.id
      // Persist first: a failed write must leave the current desktop/player intact.
      try save(items: items, displays: next)
      do {
        if item.kind == .image {
          try NSWorkspace.shared.setDesktopImageURL(url(for: item), for: screen,
            options: [.imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue, .allowClipping: true])
          windows.removeValue(forKey: key)?.stop()
        } else {
          let window = WallpaperVideoWindow(screen: screen, url: url(for: item)) { [weak self] message in
            self?.error = message
          }
          windows.removeValue(forKey: key)?.stop()
          windows[key] = window
          window.setPlaying(shouldPlay)
        }
      } catch {
        let applyError = error
        do { try save(items: items, displays: previous) }
        catch { throw failure(L("应用壁纸失败：{0}；恢复壁纸记录失败：{1}", applyError.localizedDescription, error.localizedDescription)) }
        throw applyError
      }
      error = nil
      logger.info("Applied wallpaper \(item.id.uuidString, privacy: .public) display \(key, privacy: .public)")
    } catch { self.error = error.localizedDescription }
  }
  func stopVideo(on screen: NSScreen) {
    let key = Self.displayKey(screen)
    guard windows[key] != nil else { return }
    var next = displays
    next.removeValue(forKey: key)
    do {
      try save(items: items, displays: next)
      windows.removeValue(forKey: key)?.stop()
      error = nil
    } catch { self.error = error.localizedDescription }
  }

  private func restoreVideos() {
    windows.values.forEach { $0.stop() }
    windows.removeAll()
    guard canUse, !writeBlocked else { return }
    for screen in NSScreen.screens {
      if let id = displays[Self.displayKey(screen)], let item = items.first(where: { $0.id == id && $0.kind == .video }) {
        apply(item, to: screen)
      }
    }
  }
}

// Desktop-window layering and AVPlayerLooper setup adapted from WallFlow (MIT).
// See Resources/WallFlow-LICENSE.txt for copyright and permission notice.
@MainActor final class WallpaperVideoWindow: NSWindow {
  let player = AVQueuePlayer()
  var completedLoops: Int { looper?.loopCount ?? 0 }
  private var looper: AVPlayerLooper?
  private var status: NSKeyValueObservation?
  init(screen: NSScreen, url: URL, onError: @escaping (String) -> Void) {
    super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
    level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) - 1)
    collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
    ignoresMouseEvents = true
    isOpaque = true
    backgroundColor = .black
    hasShadow = false
    isReleasedWhenClosed = false
    isRestorable = false
    hidesOnDeactivate = false
    title = "CreatWall Wallpaper"
    let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
    view.wantsLayer = true
    let layer = AVPlayerLayer(player: player)
    layer.videoGravity = .resizeAspectFill
    layer.frame = view.bounds
    layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
    view.layer?.addSublayer(layer)
    contentView = view // Future text decorations can be overlaid here without changing the grid.
    player.isMuted = true
    player.preventsDisplaySleepDuringVideoPlayback = false
    player.allowsExternalPlayback = false
    looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
    status = player.observe(\.status, options: [.new]) { player, _ in
      if player.status == .failed {
        let message = player.error?.localizedDescription ?? L("壁纸视频播放失败。")
        Task { @MainActor in onError(message) }
      }
    }
    orderFrontRegardless()
  }
  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
  func setPlaying(_ play: Bool) { if play { player.play() } else { player.pause() } }
  func stop() { player.pause(); looper?.disableLooping(); looper = nil; player.removeAllItems(); status = nil; close() }
}
