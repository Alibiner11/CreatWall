import Foundation
import SwiftUI
import Testing

@testable import CreatWall

@Test func countdownUsesDeadlineRatherThanTickCount() {
  let now = Date(timeIntervalSince1970: 1000)
  var timer = Countdown(remaining: 1500)
  timer.start(at: now)
  #expect(timer.seconds(at: now.addingTimeInterval(73)) == 1427)
  timer.pause(at: now.addingTimeInterval(73))
  #expect(timer.seconds(at: now.addingTimeInterval(1000)) == 1427)
  timer.start(at: now.addingTimeInterval(1000))
  #expect(timer.seconds(at: now.addingTimeInterval(3000)) == 0)
}
@Test func conflictUsesSeparateModificationTimes() {
  let base = Date(timeIntervalSince1970: 1000)
  #expect(
    SyncDecision.action(local: base, remote: base.addingTimeInterval(10), synced: base) == .pull)
  #expect(
    SyncDecision.action(
      local: base.addingTimeInterval(20), remote: base.addingTimeInterval(10), synced: base)
      == .push)
  #expect(
    SyncDecision.action(local: base, remote: base, synced: base.addingTimeInterval(10))
      == .unchanged)
}
@Test @MainActor func persistenceSurvivesReloadAndCorruptionIsNotOverwritten() throws {
  let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: dir) }
  let first = Store(directory: dir)
  first.addTask("完成真实交付")
  first.addNote(text: "保存与恢复")
  let second = Store(directory: dir)
  #expect(second.data.tasks.first?.title == "完成真实交付")
  #expect(second.data.notes.first?.text == "保存与恢复")
  let corrupt = Data("invalid-json".utf8)
  try corrupt.write(to: first.url)
  let blocked = Store(directory: dir)
  blocked.addTask("不得覆盖损坏文件")
  blocked.save()
  #expect(blocked.error != nil)
  #expect(try Data(contentsOf: first.url) == corrupt)
}
@Test @MainActor func cleanupPreservesPinnedAndNeverDeletesSourceFiles() throws {
  let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: dir) }
  let source = dir.appendingPathComponent("source.txt")
  try Data("keep".utf8).write(to: source)
  let store = Store(directory: dir.appendingPathComponent("data"))
  let old = Date().addingTimeInterval(-40 * 86400)
  store.data.shelf = [
    ShelfItem(name: "old", path: source.path, bookmark: Data(), added: old),
    ShelfItem(name: "pinned", path: source.path, bookmark: Data(), pinned: true, added: old),
  ]
  store.cleanShelf()
  #expect(store.data.shelf.count == 1)
  #expect(store.data.shelf.first?.pinned == true)
  #expect(FileManager.default.fileExists(atPath: source.path))
}

@Test @MainActor func deletingBoundTaskDoesNotReimportOrDeleteRemoteContent() throws {
  let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: dir) }
  let store = Store(directory: dir)
  let task = TaskItem(title: "bound", reminderID: "reminder-test", eventID: "event-test")
  store.data.tasks = [task]
  store.removeTask(task.id)
  let restored = Store(directory: dir)
  #expect(restored.data.tasks.isEmpty)
  #expect(Set(restored.data.ignoredRemoteIDs) == ["reminder-test", "event-test"])
  #expect(restored.data.pendingRemoteDeletes.isEmpty)
}
@Test @MainActor func richTextSurvivesPersistence() throws {
  let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: dir) }
  let store = Store(directory: dir)
  var note = NoteItem(title: "Style", text: "Bold")
  note.rtf = Data(#"{\rtf1\ansi \b Bold}"#.utf8)
  store.data.notes = [note]
  let restored = Store(directory: dir)
  #expect(restored.data.notes.first?.rtf == note.rtf)
  #expect(restored.data.notes.first?.text == "Bold")
}

@Test func allTwelveNativeLocalizationsContainCompleteStringsAndTokens() throws {
  var baseKeys: Set<String>?
  var simplifiedHome = ""
  var traditionalSettings = ""
  for language in Localization.languages {
    let url = try #require(
      Localization.bundle.url(
        forResource: "Localizable", withExtension: "strings", subdirectory: nil,
        localization: language))
    let values = try #require(
      try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
        as? [String: String])
    if let baseKeys { #expect(Set(values.keys) == baseKeys) } else { baseKeys = Set(values.keys) }
    #expect(values.count == 828)
    for (key, value) in values {
      #expect(!value.isEmpty)
      for token in ["{0}", "{1}"] { #expect(key.contains(token) == value.contains(token)) }
    }
    let permissionURL = try #require(
      Localization.bundle.url(
        forResource: "InfoPlist", withExtension: "strings", subdirectory: nil,
        localization: language))
    let permission = try #require(
      try PropertyListSerialization.propertyList(from: Data(contentsOf: permissionURL), format: nil)
        as? [String: String])
    #expect(permission.count == 7)
    if language == "zh-Hans" { simplifiedHome = values["主页"] ?? "" }
    if language == "zh-Hant" { traditionalSettings = values["通用设置"] ?? "" }
  }
  #expect(simplifiedHome == "主页")
  #expect(traditionalSettings == "通用設定")
  #expect(
    Bundle.preferredLocalizations(from: Localization.languages, forPreferences: ["xx-ZZ"]).first
      == "en")
}
@Test @MainActor func focusCompletionRecordsOneRoundAndPreparesBreak() throws {
  let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: dir) }
  let store = Store(directory: dir)
  store.data.settings.focusMinutes = 1
  let clock = FocusClock(store: store)
  clock.countdown = Countdown(remaining: 0, deadline: Date().addingTimeInterval(-2))
  clock.tick()
  #expect(store.data.focusSessions.count == 1)
  #expect(store.data.focusSessions.first?.minutes == 1)
  #expect(clock.stage == 1)
  #expect(!clock.countdown.running)
  clock.tick()
  #expect(store.data.focusSessions.count == 1)
}

@Test func islandContentClearsCameraAreaAndKeepsCompactIndicators() {
  for width in [CGFloat(180), 208, 240] {
    let geometry = IslandGeometry(notchWidth: width, notchHeight: 37.5)
    #expect(geometry.compactWidth > width)
    let leftMax = geometry.compactLeadingCenter + geometry.compactSideWidth / 2
    let rightMin = geometry.compactTrailingCenter - geometry.compactSideWidth / 2
    let cameraLeft = (geometry.compactWidth - width) / 2
    let cameraRight = (geometry.compactWidth + width) / 2
    #expect(leftMax + geometry.compactCameraClearance <= cameraLeft)
    #expect(rightMin - geometry.compactCameraClearance >= cameraRight)
    let leftInset = geometry.compactLeadingCenter - geometry.compactSideWidth / 2 - geometry.compactShoulder
    let rightInset = geometry.compactWidth - geometry.compactShoulder - geometry.compactTrailingCenter - geometry.compactSideWidth / 2
    #expect(leftInset == 8 && rightInset == 8)
    #expect(geometry.compactHeight >= geometry.notchHeight)
    #expect(geometry.toolbarTopInset == 10)
    #expect(geometry.expandedContentTop >= geometry.notchHeight + 4)
    #expect(geometry.expandedHeight == geometry.expandedContentTop + 144)
    #expect(geometry.expandedHeight < geometry.notchHeight + 194)
    #expect(geometry.expandedHeight(forTab: 1) - geometry.expandedHeight == 214)
    #expect(geometry.expandedHeight(forTab: 2) - geometry.expandedHeight == 204)
  }
  let external = IslandGeometry()
  #expect(external.compactWidth >= 240)
  #expect(external.expandedHeight == 176)
}

@Test func cpuLoadColorsChangeAtLoadThresholds() {
  #expect(cpuLoadColor(0) == .green)
  #expect(cpuLoadColor(49.99) == .green)
  #expect(cpuLoadColor(50) == .yellow)
  #expect(cpuLoadColor(79.99) == .yellow)
  #expect(cpuLoadColor(80) == .red)
  #expect(cpuLoadColor(100) == .red)
}

@Test func islandCentersInEveryDisplayCoordinateSpace() {
  let screens: [CGRect] = [
    CGRect(x: 0, y: 0, width: 1280, height: 800),
    CGRect(x: 0, y: 0, width: 1512, height: 982),
    CGRect(x: 0, y: 0, width: 1710, height: 1112),
    CGRect(x: 1710, y: 0, width: 2560, height: 1440),
    CGRect(x: -1920, y: -150, width: 1920, height: 1080),
    CGRect(x: 200, y: 1112, width: 1440, height: 900),
  ]
  for screen in screens {
    for width in [CGFloat(232), 320, 760, 2000] {
      let frame = IslandGeometry.centeredFrame(in: screen, size: CGSize(width: width, height: 232))
      #expect(abs(frame.midX - screen.midX) < 0.001)
      #expect(frame.maxY == screen.maxY)
      #expect(frame.minX >= screen.minX && frame.maxX <= screen.maxX)
    }
    for scale in [CGFloat(1), 2] {
      let frame = IslandGeometry.centeredFrame(
        in: screen, size: CGSize(width: 760, height: 204), topOverlap: 2 / scale)
      #expect(frame.midX == screen.midX)
      #expect(frame.maxY == screen.maxY + 2 / scale)
      #expect(frame.minY == screen.maxY - 204)
    }
  }
}

@Test func islandStripPreservesOrderSpacingAndClampsNavigationAtBothEnds() {
  for width in [CGFloat(600), 760, 1100] {
    let layout = IslandStripLayout(widgets: Widget.allCases, viewportWidth: width, dateStyle: .flip)
    let frames = layout.frames
    #expect(frames.count == Widget.allCases.count)
    #expect(frames.first?.minX == 28)
    for index in 1..<frames.count { #expect(frames[index].minX - frames[index - 1].maxX == 10) }
    #expect(layout.offset(centeredOn: .weather) == 0)
    #expect(layout.offset(centeredOn: .photo) == layout.contentWidth - width)
    #expect(layout.neighbor(offset: 0, direction: -1) == nil)
    #expect(layout.neighbor(offset: layout.contentWidth - width, direction: 1) == nil)
    #expect(layout.visibleWidgets(offset: 0).contains(.weather))
    #expect(!layout.visibleWidgets(offset: 0).contains(.photo))
    #expect(layout.visibleWidgets(offset: layout.contentWidth - width).contains(.photo))
  }
  let empty = IslandStripLayout(widgets: [], viewportWidth: 760, dateStyle: .flip)
  #expect(empty.contentWidth == 760 && empty.visibleWidgets(offset: 0).isEmpty)
  #expect(empty.neighbor(offset: 0, direction: 1) == nil)
  let single = IslandStripLayout(widgets: [.weather], viewportWidth: 760, dateStyle: .flip)
  #expect(single.offset(centeredOn: .weather) == 0)
}

@Test func islandMotionStaysAnchoredAndRetargetsWithoutJumping() {
  let screen = CGRect(x: 0, y: 0, width: 1710, height: 1112)
  let compact = IslandGeometry.centeredFrame(in: screen, size: CGSize(width: 336, height: 41))
  let expanded = IslandGeometry.centeredFrame(in: screen, size: CGSize(width: 760, height: 186), topOverlap: 1)
  let opening = (0...100).map { IslandMotion.progress(CGFloat($0) / 100, expanding: true, closing: false) }
  #expect(opening.first == 0)
  #expect(abs((opening.last ?? 0) - 1) < 0.00001)
  #expect((opening.max() ?? 0) > 1 && (opening.max() ?? 2) < 1.025)
  for progress in opening {
    let frame = IslandMotion.frame(from: compact, to: expanded, screen: screen, progress: progress)
    #expect(abs(frame.midX - screen.midX) < 0.0001)
    #expect(frame.maxY >= screen.maxY)
  }
  let interrupted = IslandMotion.frame(from: compact, to: expanded, screen: screen, progress: opening[23])
  let redirected = IslandMotion.frame(from: interrupted, to: compact, screen: screen, progress: 0)
  #expect(redirected == interrupted)
  var previous: CGFloat = 0
  for step in 0...100 {
    let progress = IslandMotion.progress(CGFloat(step) / 100, expanding: false, closing: true)
    #expect(progress >= previous && progress <= 1)
    let frame = IslandMotion.frame(from: expanded, to: compact, screen: screen, progress: progress)
    #expect(frame.maxY >= screen.maxY)
    #expect(frame.width >= compact.width)
    previous = progress
  }
  #expect(IslandMotion.reveal(0.2, from: 0, expanded: true) == 0)
  #expect(IslandMotion.reveal(1, from: 0, expanded: true) == 1)
  #expect(IslandMotion.reveal(1, from: 1, expanded: false) == 0)
}

@Test func settingsSliderPreservesStepsAndEndpoints() {
  #expect(SliderScale.snap(599, in: 600...1100, step: 20) == 600)
  #expect(SliderScale.snap(771, in: 600...1100, step: 20) == 780)
  #expect(SliderScale.snap(1200, in: 600...1100, step: 20) == 1100)
  #expect(SliderScale.snap(0.45, in: 0.1...1, step: 0.05) == 0.45)
  #expect(abs(SliderScale.snap(0.374, in: 0.1...1, step: 0.05) - 0.35) < 0.000001)
  #expect(abs(SliderScale.snap(0.376, in: 0.1...1, step: 0.05) - 0.4) < 0.000001)
  #expect(SliderScale.snap(1, in: 0.1...1, step: 0.05) == 1)
  #expect(SliderScale.snap(60, in: 1...60, step: 1) == 60)
  #expect(SliderScale.snap(9.9, in: 0...10, step: 4) == 10)
}

@Test func sliderDragAlwaysFollowsDirectionAndUsesOnePointWidthSteps() {
  let range = 600.0...1100.0
  for start in [600.0, 640, 800, 920, 1100] {
    var previous = range.lowerBound
    for pixel in -150...150 {
      let raw = SliderScale.draggedValue(from: start, translation: CGFloat(pixel), trackWidth: 170, in: range)
      let value = SliderScale.snap(raw, in: range, step: 1)
      #expect(value >= previous)
      if pixel < 0 { #expect(value <= start) }
      if pixel > 0 { #expect(value >= start) }
      previous = value
    }
    #expect(SliderScale.draggedValue(from: start, translation: 0, trackWidth: 170, in: range) == start)
  }
  #expect(SliderScale.draggedValue(from: 800, translation: -30, trackWidth: 170, in: range) == 700)
  #expect(SliderScale.draggedValue(from: 800, translation: 30, trackWidth: 170, in: range) == 900)
  #expect(SliderScale.snap(801.1, in: range, step: 1) == 801)
}
