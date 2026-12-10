import AppKit
import CCUPS
import Combine
import Foundation
import Darwin
import CoreServices
import SwiftUI

struct FileActivityItem: Identifiable, Equatable, Sendable {
  enum Kind: String, Sendable { case copying, receiving, downloading, printing, backup, screenshot, volume }
  let id: String
  let kind: Kind
  let title: String
  let detail: String
  var fraction: Double?
  var url: URL?
  var cancellable = false
  var createdAt: Date?
}

// NSProgress and the native print queue provide metadata. File contents are only
// loaded after the user explicitly selects an image action such as Copy or Preview.
private final class FileActivityEventContext {
  weak var owner: FileActivities?
  init(_ owner: FileActivities) { self.owner = owner }
}
@MainActor final class FileActivities: ObservableObject {
  @Published private(set) var items: [FileActivityItem] = []
  @Published private(set) var folders: [URL] = []
  @Published var error: String?
  @Published private(set) var folderReadError: String?
  @Published private(set) var folderConfigurationError: String?
  var folderMonitoringError: String? { folderConfigurationError ?? folderReadError }
  @Published private(set) var printingReadable: Bool?
  @Published private(set) var backupReadable: Bool?
  @Published private(set) var volumesReadable: Bool?
  private weak var store: Store?
  private var subscriptions = Set<AnyCancellable>()
  private var progressSubscribers: [Any] = []
  private var eventStream: FSEventStreamRef?
  private var directoryGeneration = UUID()
  private var dynamicSubscribers: [URL: (subscriber: Any, changedAt: Date)] = [:]
  private var progressObjects: [String: Progress] = [:]
  private var timer: Timer?
  private var bookmarkSignature: [Data] = []
  private var downloads: [String: FileActivityItem] = [:]
  private var printItems: [FileActivityItem] = []
  private var volumeItems: [FileActivityItem] = []
  private var screenshotBaseline: Set<String>?
  private var latestScreenshot: FileActivityItem?
  private var backupItem: FileActivityItem?
  private var pollingBackup = false
  private var pollingPrinting = false
  private var pollingDownloads = false
  private var tick = 0

  init(store: Store?, start: Bool = true) {
    self.store = store
    guard start else { return }
    if let store {
      store.$data.receive(on: RunLoop.main).sink { [weak self] document in
        guard let self else { return }
        let bookmarks = document.settings.systemActivitiesEnabled == false ? [] : document.settings.fileActivityBookmarks ?? []
        if bookmarks != self.bookmarkSignature { self.configureFolders(bookmarks) }
      }.store(in: &subscriptions)
      configureFolders(store.data.settings.systemActivitiesEnabled == false ? [] : store.data.settings.fileActivityBookmarks ?? [])
    }
    for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
      NSWorkspace.shared.notificationCenter.publisher(for: name).receive(on: RunLoop.main)
        .sink { [weak self] _ in
          guard let self, let settings = self.store?.data.settings, !(settings.fileActivityBookmarks ?? []).isEmpty else { return }
          self.configureFolders(settings.systemActivitiesEnabled == false ? [] : settings.fileActivityBookmarks ?? [])
        }.store(in: &subscriptions)
    }
    let polling = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.sample() }
    }
    timer = polling
    RunLoop.main.add(polling, forMode: .common)
  }
  isolated deinit {
    timer?.invalidate()
    if let eventStream { FSEventStreamStop(eventStream); FSEventStreamInvalidate(eventStream); FSEventStreamRelease(eventStream) }
    progressSubscribers.forEach { Progress.removeSubscriber($0) }
    dynamicSubscribers.values.forEach { Progress.removeSubscriber($0.subscriber) }
    folders.forEach { $0.stopAccessingSecurityScopedResource() }
  }
  func chooseFolders() {
    let picker = NSOpenPanel()
    picker.canChooseDirectories = true; picker.canChooseFiles = false; picker.allowsMultipleSelection = true
    picker.message = L("选择需要显示下载、拷贝和隔空投送进度的目录。仅读取名称、大小和系统进度。")
    guard IslandPanel.runFilePicker(picker, aboveIsland: true) == .OK else { return }
    do {
      let bookmarks = try picker.urls.map { try $0.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) }
      store?.data.settings.fileActivityBookmarks = bookmarks
    } catch { self.error = error.localizedDescription }
  }
  func clearFolders() { store?.data.settings.fileActivityBookmarks = [] }
  private func configureFolders(_ bookmarks: [Data]) {
    error = nil
    directoryGeneration = UUID()
    folderReadError = nil
    folderConfigurationError = nil
    if let eventStream {
      FSEventStreamStop(eventStream); FSEventStreamInvalidate(eventStream); FSEventStreamRelease(eventStream)
      self.eventStream = nil
    }
    dynamicSubscribers.values.forEach { Progress.removeSubscriber($0.subscriber) }; dynamicSubscribers = [:]
    progressSubscribers.forEach { Progress.removeSubscriber($0) }
    progressSubscribers = []; progressObjects = [:]; downloads = [:]
    screenshotBaseline = nil; latestScreenshot = nil
    folders.forEach { $0.stopAccessingSecurityScopedResource() }
    var resolved: [URL] = []
    var refreshed: [Data] = []
    for data in bookmarks {
      do {
        var stale = false
        let url = try URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI, .withoutMounting], relativeTo: nil, bookmarkDataIsStale: &stale)
        _ = url.startAccessingSecurityScopedResource()
        resolved.append(url)
        refreshed.append(stale ? try url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) : data)
      } catch {
        folderConfigurationError = error.localizedDescription
        self.error = error.localizedDescription
        refreshed.append(data)
      }
    }
    folders = resolved; bookmarkSignature = refreshed
    if refreshed != bookmarks { store?.data.settings.fileActivityBookmarks = refreshed }
    for url in resolved { progressSubscribers.append(subscribe(to: url)) }
    watchDirectoryChanges()
    sample()
  }
  private func subscribe(to url: URL) -> Any {
    let generation = directoryGeneration
    return Progress.addSubscriber(forFileURL: url) { [weak self] progress in
      let id = UUID().uuidString
      Task { @MainActor in
        guard let self, self.directoryGeneration == generation else { return }
        self.progressObjects[id] = progress; self.rebuild()
      }
      return { [weak self] in Task { @MainActor in
        guard let self, self.directoryGeneration == generation else { return }
        self.progressObjects.removeValue(forKey: id); self.rebuild()
      } }
    }
  }
  private func watchDirectoryChanges() {
    guard !folders.isEmpty else { return }
    let box = FileActivityEventContext(self)
    var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(box).toOpaque(),
      retain: { pointer in
        guard let pointer else { return nil }
        _ = Unmanaged<FileActivityEventContext>.fromOpaque(pointer).retain()
        return pointer
      }, release: { pointer in
        if let pointer { Unmanaged<FileActivityEventContext>.fromOpaque(pointer).release() }
      }, copyDescription: nil)
    guard let stream = FSEventStreamCreate(kCFAllocatorDefault, { _, info, _, paths, _, _ in
      guard let info else { return }
      let box = Unmanaged<FileActivityEventContext>.fromOpaque(info).takeUnretainedValue()
      let values = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as NSArray
      let changed = values.compactMap { $0 as? String }
      Task { @MainActor [weak owner = box.owner] in owner?.subscribeChangedDirectories(changed) }
    }, &context, folders.map(\.path) as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3,
      FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot)) else {
      folderConfigurationError = L("无法监测目录活动"); error = folderConfigurationError; return
    }
    eventStream = stream
    FSEventStreamSetDispatchQueue(stream, .global(qos: .utility))
    if !FSEventStreamStart(stream) {
      FSEventStreamInvalidate(stream); FSEventStreamRelease(stream); eventStream = nil
      folderConfigurationError = L("无法监测目录活动")
      error = folderConfigurationError
    }
  }
  private func subscribeChangedDirectories(_ paths: [String]) {
    let rootPaths = folders.map { $0.standardizedFileURL.path }
    let parents = Set(paths.map { URL(fileURLWithPath: $0).deletingLastPathComponent().standardizedFileURL })
    for directory in parents {
      guard rootPaths.contains(where: { directory.path == $0 || directory.path.hasPrefix($0 + "/") }),
        !folders.contains(where: { $0.standardizedFileURL == directory }) else { continue }
      if dynamicSubscribers[directory] != nil { dynamicSubscribers[directory]?.changedAt = Date(); continue }
      if dynamicSubscribers.count >= 256 {
        let active = Set(progressObjects.values.compactMap {
          (($0.userInfo[.fileURLKey] as? URL) ?? $0.fileURL)?.deletingLastPathComponent().standardizedFileURL
        })
        guard let oldest = dynamicSubscribers.filter({ !active.contains($0.key) }).min(by: { $0.value.changedAt < $1.value.changedAt })?.key else {
          error = L("文件活动较多，请缩小监测目录范围。"); continue
        }
        if let subscriber = dynamicSubscribers.removeValue(forKey: oldest) { Progress.removeSubscriber(subscriber.subscriber) }
      }
      dynamicSubscribers[directory] = (subscribe(to: directory), Date())
    }
  }
  func sample() {
    guard store?.data.settings.systemActivitiesEnabled != false else {
      if !items.isEmpty { items = [] }; return
    }
    sampleDownloads()
    tick += 1
    if store?.data.settings.extendedSystemActivities == true {
      if tick % 5 == 1 { samplePrinting(); sampleBackup(); sampleVolumes() }
    } else { printItems = []; backupItem = nil; volumeItems = [] }
    rebuild()
  }
  private func rebuild() {
    guard store?.data.settings.systemActivitiesEnabled != false else {
      if !items.isEmpty { items = [] }; return
    }
    var next = progressObjects.compactMap { id, progress -> FileActivityItem? in
      guard !progress.isCancelled, !progress.isFinished else { return nil }
      let kind: FileActivityItem.Kind
      // A cross-process NSProgress proxy can return nil from fileOperationKind
      // while its published userInfo contains the operation and URL.
      let operation = (progress.userInfo[.fileOperationKindKey] as? String) ?? progress.fileOperationKind?.rawValue
      switch operation {
      case Progress.FileOperationKind.copying.rawValue, Progress.FileOperationKind.duplicating.rawValue: kind = .copying
      case Progress.FileOperationKind.receiving.rawValue: kind = .receiving
      case Progress.FileOperationKind.downloading.rawValue, Progress.FileOperationKind.decompressingAfterDownloading.rawValue: kind = .downloading
      default: return nil
      }
      let url = (progress.userInfo[.fileURLKey] as? URL) ?? progress.fileURL
      let title = url?.lastPathComponent ?? progress.localizedDescription ?? L("文件操作")
      return FileActivityItem(id: id, kind: kind, title: title,
        detail: progress.localizedAdditionalDescription ?? "", fraction: progress.isIndeterminate ? nil : min(1, max(0, progress.fractionCompleted)),
        url: url, cancellable: progress.isCancellable)
    }
    next += downloads.values.sorted { $0.id < $1.id }
    next += printItems
    next += volumeItems
    if let latestScreenshot { next.append(latestScreenshot) }
    if let backupItem { next.append(backupItem) }
    next.sort { $0.id < $1.id }
    if next != items { items = next }
  }
  private func sampleDownloads() {
    guard !pollingDownloads else { return }
    pollingDownloads = true
    let directories = folders
    let generation = directoryGeneration
    Task {
      let reading = await Task.detached(priority: .utility) { Self.readDownloads(in: directories) }.value
      self.pollingDownloads = false
      guard self.directoryGeneration == generation else { return }
      let screenshotIDs = Set(reading.0.filter { $0.value.kind == .screenshot }.keys)
      if let baseline = self.screenshotBaseline {
        let added = screenshotIDs.subtracting(baseline)
        if var newest = added.compactMap({ reading.0[$0] }).max(by: { ($0.createdAt ?? .distantPast) < ($1.createdAt ?? .distantPast) }) {
          newest.createdAt = Date()
          self.latestScreenshot = newest
        }
      }
      self.screenshotBaseline = screenshotIDs
      self.downloads = reading.0.filter { $0.value.kind != .screenshot }
      let previousError = self.folderReadError
      self.folderReadError = reading.1
      if self.error == previousError { self.error = reading.1 }
      else if let error = reading.1 { self.error = error }
      self.rebuild()
    }
  }
  nonisolated static func readDownloads(in directories: [URL]) -> ([String: FileActivityItem], String?) {
    var readError: String?
    var next: [String: FileActivityItem] = [:]
    for directory in directories {
      do {
        for url in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey, .isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles]) {
          let ext = url.pathExtension.lowercased()
          if ["png", "jpg", "jpeg", "heic", "tiff"].contains(ext) {
            let isScreenshot = url.path.withCString { path in
              "com.apple.metadata:kMDItemIsScreenCapture".withCString { key in getxattr(path, key, nil, 0, 0, XATTR_NOFOLLOW) >= 0 }
            }
            if isScreenshot, let metadata = try? url.resourceValues(forKeys: [.creationDateKey, .isSymbolicLinkKey]), metadata.isSymbolicLink != true {
              next["screenshot:" + url.path] = FileActivityItem(id: "screenshot:" + url.path, kind: .screenshot,
                title: L("截图"), detail: url.lastPathComponent, url: url, createdAt: metadata.creationDate)
            }
            continue
          }
          guard ["download", "crdownload", "part"].contains(ext) else { continue }
          let values = try url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey, .isSymbolicLinkKey])
          guard values.isSymbolicLink != true else { continue }
          var received = Int64(values.fileSize ?? 0)
          var total: Int64?
          if ext == "download", values.isDirectory == true {
            let info = url.appendingPathComponent("Info.plist")
            if let metadata = try? info.resourceValues(forKeys: [.fileSizeKey, .isSymbolicLinkKey]),
               metadata.isSymbolicLink != true, (metadata.fileSize ?? Int.max) <= 1_048_576,
               let data = try? Data(contentsOf: info),
               let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
              total = (plist["DownloadEntryProgressTotalToLoad"] as? NSNumber)?.int64Value
              received = (plist["DownloadEntryProgressBytesSoFar"] as? NSNumber)?.int64Value ?? received
            }
          }
          let fraction = total.flatMap { $0 > 0 ? min(1, max(0, Double(received) / Double($0))) : nil }
          next[url.path] = FileActivityItem(id: "download:" + url.path, kind: .downloading,
            title: url.deletingPathExtension().lastPathComponent,
            detail: ByteCountFormatter.string(fromByteCount: received, countStyle: .file), fraction: fraction, url: url)
        }
      } catch { readError = error.localizedDescription }
    }
    return (next, readError)
  }
  private func samplePrinting() {
    guard !pollingPrinting else { return }
    pollingPrinting = true
    Task {
      let reading = await Task.detached(priority: .utility) { Self.readPrintJobs() }.value
      self.pollingPrinting = false
      if self.store?.data.settings.extendedSystemActivities == true {
        self.printingReadable = reading != nil
        self.printItems = reading ?? []
        if reading == nil { self.error = L("无法读取本机打印队列") }
        else if self.error == L("无法读取本机打印队列") { self.error = nil }
      }
      self.rebuild()
    }
  }
  nonisolated static func readPrintJobs() -> [FileActivityItem]? {
    var jobs: UnsafeMutablePointer<cups_job_t>?
    let count = cupsGetJobs2(nil, &jobs, nil, 1, CUPS_WHICHJOBS_ACTIVE)
    guard count >= 0, cupsLastError().rawValue < IPP_STATUS_ERROR_BAD_REQUEST.rawValue else { return nil }
    defer { cupsFreeJobs(count, jobs) }
    guard let jobs else { return [] }
    return (0..<Int(count)).map { index in
      let job = jobs[index]
      let state: String
      switch job.state {
      case IPP_JSTATE_HELD: state = L("打印已暂停")
      case IPP_JSTATE_PROCESSING: state = L("正在打印")
      case IPP_JSTATE_STOPPED: state = L("打印机已停止")
      default: state = L("打印排队中")
      }
      return .init(id: "print:\(job.id)", kind: .printing,
        title: job.title.map { String(cString: $0) } ?? L("打印任务"),
        detail: state + " · " + (job.dest.map { String(cString: $0) } ?? ""), cancellable: true)
    }
  }
  private func sampleBackup() {
    guard !pollingBackup else { return }
    pollingBackup = true
    Task {
      let reading = await Task.detached(priority: .utility) { () -> (Bool, FileActivityItem?) in
        let response = Self.runTimeMachine(["status"])
        return (response.1 == 0, response.1 == 0 ? Self.decodeBackup(response.0) : nil)
      }.value
      self.backupReadable = reading.0
      self.backupItem = self.store?.data.settings.extendedSystemActivities == true ? reading.1 : nil
      self.pollingBackup = false
      self.rebuild()
    }
  }
  nonisolated private static func runTimeMachine(_ arguments: [String]) -> (Data, Int32) {
    let process = Process(); let pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/tmutil"); process.arguments = arguments
    process.standardOutput = pipe; process.standardError = pipe
    let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
    do {
      try process.run()
      DispatchQueue.global().asyncAfter(deadline: .now() + 3, execute: timeout)
      let data = pipe.fileHandleForReading.readDataToEndOfFile()
      process.waitUntilExit(); timeout.cancel()
      return (data, process.terminationStatus)
    } catch { timeout.cancel(); return (Data(error.localizedDescription.utf8), -1) }
  }
  nonisolated static func decodeBackup(_ data: Data) -> FileActivityItem? {
    guard let text = String(data: data, encoding: .utf8), let start = text.firstIndex(of: "{"),
      let plist = try? PropertyListSerialization.propertyList(from: Data(text[start...].utf8), format: nil) as? [String: Any],
      (plist["Running"] as? NSNumber)?.boolValue == true || plist["Running"] as? String == "1" else { return nil }
    let percent = (plist["Percent"] as? NSNumber)?.doubleValue ?? (plist["Percent"] as? String).flatMap(Double.init)
    return .init(id: "backup", kind: .backup, title: L("时间机器备份"),
      detail: L("正在备份"), fraction: percent.flatMap { $0 >= 0 ? min(1, $0) : nil }, cancellable: true)
  }
  private func sampleVolumes() {
    let keys: Set<URLResourceKey> = [.volumeIsInternalKey, .volumeIsEjectableKey, .volumeAvailableCapacityKey, .volumeLocalizedNameKey]
    let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys), options: [])
    volumesReadable = volumes != nil
    volumeItems = (volumes ?? []).compactMap { url in
      guard let values = try? url.resourceValues(forKeys: keys), values.volumeIsInternal == false else { return nil }
      let detail = values.volumeAvailableCapacity.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) + " " + L("可用") } ?? ""
      return FileActivityItem(id: "volume:" + url.path, kind: .volume,
        title: values.volumeLocalizedName ?? url.lastPathComponent, detail: detail, url: url,
        cancellable: values.volumeIsEjectable == true)
    }
  }
  func eject(_ item: FileActivityItem) {
    guard item.kind == .volume, item.cancellable, let url = item.url,
      volumeItems.contains(where: { $0.id == item.id }) else { return }
    Task {
      let failure = await Task.detached(priority: .utility) { () -> String? in
        do { try NSWorkspace.shared.unmountAndEjectDevice(at: url); return nil }
        catch { return error.localizedDescription }
      }.value
      if let failure { self.error = failure }
      self.sampleVolumes(); self.rebuild()
    }
  }
  func previewScreenshot(_ item: FileActivityItem) {
    guard item.kind == .screenshot, let url = item.url,
      let preview = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Preview") else { return }
    NSWorkspace.shared.open([url], withApplicationAt: preview, configuration: .init()) { [weak self] _, error in
      if let error { Task { @MainActor in self?.error = error.localizedDescription } }
    }
  }
  func copyScreenshot(_ item: FileActivityItem) {
    guard item.kind == .screenshot, let url = item.url, let image = NSImage(contentsOf: url) else { return }
    NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects([image])
  }
  func trashScreenshot(_ item: FileActivityItem) {
    guard item.kind == .screenshot, let url = item.url else { return }
    do { try FileManager.default.trashItem(at: url, resultingItemURL: nil); latestScreenshot = nil; rebuild() }
    catch { self.error = error.localizedDescription }
  }
  func cancel(_ item: FileActivityItem) {
    if item.kind == .backup, backupItem != nil {
      Task {
        let result = await Task.detached(priority: .utility) { Self.runTimeMachine(["stopbackup"]) }.value
        if result.1 != 0 { self.error = String(data: result.0, encoding: .utf8) ?? L("无法停止备份") }
        else { self.backupItem = nil }
        self.rebuild()
      }
      return
    }
    if let progress = progressObjects[item.id], progress.isCancellable { progress.cancel(); rebuild(); return }
    guard item.kind == .printing, let id = Int32(item.id.dropFirst("print:".count)),
      printItems.contains(where: { $0.id == item.id }) else { return }
    let status = cupsCancelJob2(nil, nil, id, 0)
    if status.rawValue >= IPP_STATUS_ERROR_BAD_REQUEST.rawValue { error = L("无法取消打印任务") }
    samplePrinting(); rebuild()
  }
}


struct FileActivityList: View {
  @ObservedObject var files: FileActivities
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      ForEach(files.items) { item in
        GroupCard("", background: .white.opacity(0.07)) {
          HStack(alignment: .top, spacing: 11) {
            SymbolBadge(symbol: symbol(for: item.kind), color: Style.color(.files))
            Text(item.title).font(.system(size: 13)).lineLimit(2).frame(minHeight: 28, alignment: .leading)
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 3) {
              if let fraction = item.fraction {
                Text("\(Int(fraction * 100))%").font(.system(size: 13, weight: .medium)).monospacedDigit().lineLimit(1)
                  .frame(minHeight: 28, alignment: .trailing)
              }
              if !item.detail.isEmpty {
                Text(item.detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
                  .multilineTextAlignment(.trailing)
              }
            }.frame(minHeight: 28, alignment: .trailing)
          }
          if let fraction = item.fraction { ProgressView(value: fraction).tint(Style.blue) }
          ChipLayout(spacing: 6) {
            if let url = item.url {
              Button(L("在访达中显示")) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
            if item.kind == .volume {
              if let url = item.url { Button(L("打开")) { NSWorkspace.shared.open(url) } }
              if item.cancellable { Button(L("推出")) { files.eject(item) } }
            } else if item.cancellable {
              Button(item.kind == .backup ? L("停止备份") : L("取消")) { files.cancel(item) }
            }
            if item.kind == .screenshot {
              Menu {
                Button(L("复制")) { files.copyScreenshot(item) }
                Button(L("用预览标注")) { files.previewScreenshot(item) }
                Button(L("移到废纸篓")) { files.trashScreenshot(item) }
              } label: { Label(L("更多操作"), systemImage: "chevron.down") }
                .menuStyle(.button).menuIndicator(.hidden).buttonStyle(PillButtonStyle()).fixedSize()
            }
          }
        }
      }
      if let error = files.error { Text(error).font(.system(size: 11)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
    }.buttonStyle(PillButtonStyle())
  }
  private func symbol(for kind: FileActivityItem.Kind) -> String {
    switch kind {
    case .copying: "doc.on.doc.fill"
    case .receiving: "airplayaudio"
    case .downloading: "arrow.down.circle.fill"
    case .printing: "printer.fill"
    case .backup: "clock.arrow.circlepath"
    case .screenshot: "camera.viewfinder"
    case .volume: "externaldrive.fill"
    }
  }
}
