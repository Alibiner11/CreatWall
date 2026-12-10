import AppKit
import Foundation
import Testing
@testable import CreatWall

@Suite(.serialized) @MainActor
struct IslandToolsAndFilesTests {
  func fixture() -> (Store, URL) {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    return (Store(directory: directory), directory)
  }
  @Test func independentCountdownsPauseResumeAndPersist() throws {
    let (store, directory) = fixture()
    defer { try? FileManager.default.removeItem(at: directory) }
    let tools = IslandTools(store: store, start: false, audible: false)
    tools.addCountdown(seconds: 60); tools.addCountdown(seconds: 180)
    #expect(tools.state.timers.count == 2)
    let first = try #require(tools.state.timers.first)
    #expect(first.seconds(at: tools.now) <= first.duration)
    let pauseAt = try #require(first.deadline).addingTimeInterval(-40)
    tools.toggleTimer(first.id, at: pauseAt)
    #expect(tools.state.timers[0].deadline == nil)
    #expect(abs(tools.state.timers[0].remaining - 40) < 0.01)
    let resumeAt = pauseAt.addingTimeInterval(20)
    tools.toggleTimer(first.id, at: resumeAt)
    #expect(tools.state.timers[0].deadline == resumeAt.addingTimeInterval(40))
    #expect(Store(directory: directory).data.islandTools?.timers.count == 2)
    tools.removeTimer(first.id)
    #expect(tools.state.timers.count == 1)
  }
  @Test func deadlinesHandleSleepAndDoNotRepeatCompletion() {
    let (store, directory) = fixture()
    defer { try? FileManager.default.removeItem(at: directory) }
    let tools = IslandTools(store: store, start: false, audible: false)
    var completions: [String] = []
    tools.onFinished = { completions.append($0) }
    tools.addCountdown(seconds: 1)
    tools.tick(at: Date().addingTimeInterval(120))
    tools.tick(at: Date().addingTimeInterval(180))
    #expect(tools.state.timers.isEmpty)
    #expect(completions.count == 1)
    #expect(Store(directory: directory).data.islandTools?.timers.isEmpty == true)
  }
  @Test func stopwatchFreezesWhilePausedAndKeepsLaps() {
    let (store, directory) = fixture()
    defer { try? FileManager.default.removeItem(at: directory) }
    let tools = IslandTools(store: store, start: false, audible: false)
    let start = Date()
    tools.toggleStopwatch(at: start)
    tools.tick(at: start.addingTimeInterval(10)); tools.lap()
    tools.toggleStopwatch(at: start.addingTimeInterval(12))
    tools.tick(at: start.addingTimeInterval(100))
    #expect(tools.stopwatchElapsed == 12)
    #expect(tools.state.laps == [10])
    tools.toggleStopwatch(at: start.addingTimeInterval(110))
    tools.tick(at: start.addingTimeInterval(115))
    #expect(tools.stopwatchElapsed == 17)
  }
  @Test func backupParsingDistinguishesIdleAndUnknownProgress() throws {
    let idle = Data("Backup session status:\n{ Running = 0; Percent = \\\"-1\\\"; }".replacingOccurrences(of: "\\\"", with: "\"").utf8)
    #expect(FileActivities.decodeBackup(idle) == nil)
    let running = Data("Backup session status:\n{ Running = 1; Percent = \\\"0.25\\\"; BackupPhase = Copying; }".replacingOccurrences(of: "\\\"", with: "\"").utf8)
    let reading = try #require(FileActivities.decodeBackup(running))
    #expect(reading.fraction == 0.25)
    let unknown = Data("{ Running = 1; Percent = \\\"-1\\\"; }".replacingOccurrences(of: "\\\"", with: "\"").utf8)
    #expect(FileActivities.decodeBackup(unknown)?.fraction == nil)
  }
  @Test func downloadProgressUsesMetadataAndDoesNotReadSymlinkedMetadata() throws {
    let (_, directory) = fixture()
    defer { try? FileManager.default.removeItem(at: directory) }
    let package = directory.appendingPathComponent("Fixture.download")
    try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
    let metadata = package.appendingPathComponent("Info.plist")
    let data = try PropertyListSerialization.data(fromPropertyList: ["DownloadEntryProgressBytesSoFar": 250,
      "DownloadEntryProgressTotalToLoad": 1000], format: .xml, options: 0)
    try data.write(to: metadata)
    let reading = FileActivities.readDownloads(in: [directory])
    #expect(reading.0.values.first?.fraction == 0.25)
    #expect(reading.1 == nil)
    let external = directory.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".plist")
    defer { try? FileManager.default.removeItem(at: external) }
    try data.write(to: external)
    try FileManager.default.removeItem(at: metadata)
    try FileManager.default.createSymbolicLink(at: metadata, withDestinationURL: external)
    #expect(FileActivities.readDownloads(in: [directory]).0.values.first?.fraction == nil)
  }
  @Test func nativeProgressSubscriptionDeliversAndCancelsThePublishedOperation() async throws {
    let (store, directory) = fixture()
    defer { try? FileManager.default.removeItem(at: directory) }
    store.data.settings.fileActivityBookmarks = [try directory.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)]
    let files = FileActivities(store: store)
    #expect(files.folders.count == 1)
    let progress = Progress(totalUnitCount: 100)
    progress.kind = .file; progress.fileOperationKind = .copying
    progress.fileURL = directory.appendingPathComponent("Native progress fixture")
    progress.completedUnitCount = 25; progress.isCancellable = true
    progress.publish()
    defer { progress.unpublish() }
    for _ in 0..<30 {
      if files.items.contains(where: { $0.kind == .copying }) { break }
      CFRunLoopRunInMode(.defaultMode, 0.05, false)
      try await Task.sleep(for: .milliseconds(100))
    }
    let item = try #require(files.items.first(where: { $0.kind == .copying }))
    #expect(item.fraction == 0.25)
    files.cancel(item)
    for _ in 0..<20 {
      if progress.isCancelled { break }
      try await Task.sleep(for: .milliseconds(50))
    }
    #expect(progress.isCancelled)
  }
  @Test func nestedProgressIsDiscoveredAndFolderAccessCanBeRevoked() async throws {
    let (store, directory) = fixture()
    defer { try? FileManager.default.removeItem(at: directory) }
    store.data.settings.fileActivityBookmarks = [try directory.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)]
    let files = FileActivities(store: store)
    let nested = directory.appendingPathComponent("Nested/Target")
    try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
    try Data().write(to: nested.appendingPathComponent("trigger"))
    // Deliver real FSEvents before publishing to the newly discovered directory.
    for _ in 0..<15 {
      CFRunLoopRunInMode(.defaultMode, 0.05, false)
      try await Task.sleep(for: .milliseconds(100))
    }
    let progress = Progress(totalUnitCount: 100)
    progress.kind = .file; progress.fileOperationKind = .copying
    progress.fileURL = nested.appendingPathComponent("Nested fixture")
    progress.completedUnitCount = 35; progress.publish()
    defer { progress.unpublish() }
    for _ in 0..<30 {
      if files.items.contains(where: { $0.title == "Nested fixture" }) { break }
      CFRunLoopRunInMode(.defaultMode, 0.05, false)
      try await Task.sleep(for: .milliseconds(100))
    }
    #expect(files.items.contains(where: { $0.title == "Nested fixture" && $0.fraction == 0.35 }))
    files.clearFolders()
    for _ in 0..<15 {
      if files.folders.isEmpty { break }
      try await Task.sleep(for: .milliseconds(50))
    }
    #expect(files.folders.isEmpty)
    #expect(files.items.allSatisfy { $0.kind != .copying })
    progress.completedUnitCount = 55
    try await Task.sleep(for: .milliseconds(300))
    files.sample()
    #expect(files.items.allSatisfy { $0.kind != .copying })
  }
  @Test func disabledActivitiesDoNotSubscribeToSavedFoldersAtStartup() throws {
    let (store, directory) = fixture()
    defer { try? FileManager.default.removeItem(at: directory) }
    store.data.settings.fileActivityBookmarks = [try directory.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)]
    store.data.settings.systemActivitiesEnabled = false
    let files = FileActivities(store: store)
    #expect(files.folders.isEmpty)
    #expect(files.items.isEmpty)
  }
  @Test func mountedFolderRecoversMonitoringWithoutChangingSavedGrant() async throws {
    let (store, directory) = fixture()
    defer { try? FileManager.default.removeItem(at: directory) }
    let watched = directory.appendingPathComponent("Watched")
    try FileManager.default.createDirectory(at: watched, withIntermediateDirectories: true)
    let bookmark = try watched.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
    store.data.settings.fileActivityBookmarks = [bookmark]
    try FileManager.default.removeItem(at: watched)
    let files = FileActivities(store: store)
    for _ in 0..<30 {
      if files.error != nil { break }
      try await Task.sleep(for: .milliseconds(50))
    }
    #expect(files.error != nil)
    try FileManager.default.createDirectory(at: watched, withIntermediateDirectories: true)
    NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didMountNotification, object: nil)
    for _ in 0..<30 {
      if files.error == nil && files.folders.count == 1 { break }
      try await Task.sleep(for: .milliseconds(50))
    }
    #expect(files.error == nil)
    #expect(files.folders.count == 1)
    #expect(store.data.settings.fileActivityBookmarks?.count == 1)
  }
  @Test func directoryReadFailureRecoversWithoutHidingUnrelatedOperationErrors() async throws {
    let (store, directory) = fixture()
    defer { try? FileManager.default.removeItem(at: directory) }
    let watched = directory.appendingPathComponent("Watched")
    try FileManager.default.createDirectory(at: watched, withIntermediateDirectories: true)
    store.data.settings.fileActivityBookmarks = [try watched.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)]
    let files = FileActivities(store: store)
    try FileManager.default.removeItem(at: watched)
    for _ in 0..<30 {
      files.sample()
      try await Task.sleep(for: .milliseconds(50))
      if files.folderReadError != nil { break }
    }
    #expect(files.folderReadError != nil)
    try FileManager.default.createDirectory(at: watched, withIntermediateDirectories: true)
    for _ in 0..<30 {
      files.sample()
      try await Task.sleep(for: .milliseconds(50))
      if files.folderReadError == nil { break }
    }
    #expect(files.folderMonitoringError == nil && files.error == nil)
    files.error = "Unrelated operation error"
    files.sample()
    try await Task.sleep(for: .milliseconds(100))
    #expect(files.folderMonitoringError == nil && files.error == "Unrelated operation error")
  }

}
