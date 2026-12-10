import AppKit
import SwiftUI
import Testing
@testable import CreatWall

@Suite(.serialized) @MainActor
struct IslandQuickEditingTests {
  @Test func widgetDragPreviewsWithoutSavingAndTracksCursorAcrossUnequalWidths() {
    let original: [CreatWall.Widget] = [.apps, .system, .mirror, .todos]
    var draft = WidgetOrderDraft(source: .apps, items: original)
    draft.update(240, dateStyle: .flip)
    #expect(original == [.apps, .system, .mirror, .todos])
    #expect(draft.order == [.system, .apps, .mirror, .todos])
    let layout = IslandStripLayout(widgets: draft.order, viewportWidth: 760, dateStyle: .flip, edgeInset: 0)
    let index = draft.order.firstIndex(of: .apps)!
    #expect(abs(layout.frames[index].midX + draft.offset(dateStyle: .flip) - 324) < 0.001)
    draft.update(600, dateStyle: .flip)
    #expect(draft.order == [.system, .mirror, .todos, .apps])
    draft.update(-100, dateStyle: .flip)
    #expect(draft.order == original)
    var reverse = WidgetOrderDraft(source: .todos, items: original)
    reverse.update(-1000, dateStyle: .flip)
    #expect(reverse.order == [.todos, .apps, .system, .mirror])
    #expect(IslandWidgetEditorLayout.controlsHeight == 32)
  }
  @Test func photoOrderAndReferenceRemovalPersistWithoutDeletingOriginals() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = Store(directory: folder)
    let originals = ["A", "B", "C"].map { folder.appendingPathComponent($0 + ".png") }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for url in originals { try Data([1, 2, 3]).write(to: url) }
    store.data.photos = try originals.map { PhotoItem(bookmark: try $0.bookmarkData(options: .withSecurityScope), name: $0.lastPathComponent) }
    let first = store.data.photos[0].id
    let third = store.data.photos[2].id
    store.movePhoto(third, to: 0)
    #expect(store.data.photos.map(\.name) == ["C.png", "A.png", "B.png"])
    store.movePhoto(third, to: 1)
    #expect(store.data.photos.map(\.name) == ["A.png", "C.png", "B.png"])
    store.movePhoto(third, to: -1)
    store.removePhoto(first)
    #expect(Store(directory: folder).data.photos.map(\.name) == ["C.png", "B.png"])
    #expect(originals.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
    #expect(!Page.allCases.map(\.rawValue).contains("photos"))
  }
  @Test func floatingPlacementPreservesScreenCenterAndClearsTopEdge() {
    for screen in [CGRect(x: 0, y: 0, width: 1710, height: 1112),
                   CGRect(x: -1920, y: 80, width: 1920, height: 1080)] {
      for height: CGFloat in [42, 186, 400] {
        let frame = IslandGeometry.centeredFrame(in: screen, size: CGSize(width: 760, height: height), topSpacing: 4)
        #expect(frame.midX == screen.midX)
        #expect(frame.maxY == screen.maxY - 4)
        #expect(frame.height == height)
      }
    }
  }
  @Test func floatingShapeHasRoundedSidesAndKeepsNavigationDock() {
    let rect = CGRect(x: 0, y: 0, width: 760, height: 186)
    let floating = IslandShape(floating: 1, shoulder: 12, cornerRadius: 20, dockWidth: 180, dockHeight: 20, dockGap: 6).path(in: rect)
    let attached = IslandShape(shoulder: 12, cornerRadius: 20).path(in: rect)
    #expect(floating.contains(CGPoint(x: 5, y: 20)))
    #expect(!attached.contains(CGPoint(x: 5, y: 20)))
    #expect(floating.contains(CGPoint(x: 380, y: 180)))
    #expect(!floating.contains(CGPoint(x: 380, y: 163)))
  }
  @Test func floatingCapsuleHasCircularEndsAndMorphPathsShareTopology() {
    let rect = CGRect(x: 0, y: 0, width: 300, height: 40)
    let capsule = IslandShape(floating: 1, shoulder: 12, cornerRadius: 20).path(in: rect)
    #expect(!capsule.contains(CGPoint(x: 2, y: 5)))
    #expect(capsule.contains(CGPoint(x: 2, y: 20)))
    #expect(capsule.contains(CGPoint(x: 20, y: 2)))
    var topologies: [[Int32]] = []
    for progress: CGFloat in [0, 0.5, 1] {
      let path = IslandShape(floating: progress, shoulder: 12, cornerRadius: 14 + progress * 6).path(in: rect)
      var elements: [Int32] = []
      path.cgPath.applyWithBlock { elements.append($0.pointee.type.rawValue) }
      topologies.append(elements)
    }
    #expect(topologies[0] == topologies[1])
    #expect(topologies[1] == topologies[2])
  }
  @Test func floatingSpacingRemovesShouldersAndKeepsCameraClearance() {
    let attached = IslandGeometry(notchWidth: 208, notchHeight: 37.5)
    let floating = IslandGeometry(notchWidth: 208, notchHeight: 37.5, form: .floating)
    #expect(floating.compactWidth == attached.compactWidth - 24)
    #expect(floating.compactLeadingCenter - floating.compactSideWidth / 2 == 8)
    #expect(floating.compactWidth - floating.compactTrailingCenter - floating.compactSideWidth / 2 == 8)
    let cameraLeft = (floating.compactWidth - floating.notchWidth) / 2
    #expect(floating.compactLeadingCenter + floating.compactSideWidth / 2 + floating.compactCameraClearance <= cameraLeft)
    let layout = IslandStripLayout(widgets: [.weather, .apps, .system], viewportWidth: 760, dateStyle: .flip, edgeInset: 16)
    #expect(layout.frames.first?.minX == 16)
    #expect(IslandStripLayout.dockTopInset == IslandStripLayout.dockBottomInset)
  }
  @Test func formSelectionPersistsAndLegacySettingsKeepAttachedDefault() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = Store(directory: folder)
    #expect(store.data.settings.islandForm == nil)
    store.data.settings.islandForm = .floating
    #expect(Store(directory: folder).data.settings.islandForm == .floating)
    var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(Settings())) as? [String: Any])
    object.removeValue(forKey: "islandForm")
    object.removeValue(forKey: "systemActivitiesEnabled")
    let decoded = try JSONDecoder().decode(Settings.self, from: JSONSerialization.data(withJSONObject: object))
    #expect((decoded.islandForm ?? .attached) == .attached)
  }
  @Test func calendarSyncSignatureIgnoresReceiptsButTracksUserEditsAndTargets() {
    var document = Document()
    document.tasks = [TaskItem(title: "Original")]
    let baseline = CalendarSync.contentSignature(document)
    document.tasks[0].eventSyncedAt = Date()
    document.tasks[0].reminderSyncedAt = Date()
    document.tasks[0].eventID = "remote-event"
    #expect(CalendarSync.contentSignature(document) == baseline)
    document.tasks[0].title = "Edited"
    #expect(CalendarSync.contentSignature(document) != baseline)
    let edited = CalendarSync.contentSignature(document)
    document.eventsEnabled = true
    document.eventCalendar = "selected-calendar"
    #expect(CalendarSync.contentSignature(document) != edited)
  }
  @Test func powerConnectionDoesNotClaimChargingOrFullBattery() {
    let metrics = Metrics()
    metrics.battery = 80
    metrics.onExternalPower = true
    metrics.charging = false
    let activities = SystemActivities(metrics: metrics, start: false)
    activities.sample()
    let power = activities.activities.first(where: { $0.id == "charging" })
    #expect(power?.title == L("已连接电源"))
    #expect(power?.symbol == "battery.100percent.bolt")
    metrics.battery = 100
    activities.sample()
    #expect(activities.monitoredActivities.first { $0.id == "monitor:power" }?.symbol == "battery.100percent.bolt")
    #expect(activities.monitoredActivities.first { $0.id == "monitor:power" }?.supportingDetail == "")
    metrics.battery = 80
    metrics.charging = true
    metrics.minutesToFull = 20
    activities.sample()
    #expect(activities.activities.first(where: { $0.id == "charging" })?.title == L("正在充电"))
    metrics.onExternalPower = false
    metrics.charging = false
    activities.sample()
    #expect(!activities.activities.contains(where: { $0.id == "charging" }))
  }
  @Test func compactPowerEventsExpireAndOnlyReappearAtMilestones() {
    var presentation = IslandStatusPresentation()
    let now = Date()
    func status(_ level: Int) -> [IslandActivity] {
      [.init(id: "charging", symbol: "powerplug.fill", title: "Charging", detail: "\(level)%")]
    }
    #expect(presentation.update([], battery: 60, external: false, charging: false, now: now) == nil)
    #expect(presentation.update(status(60), battery: 60, external: true, charging: true, now: now)?.id == "charging")
    #expect(presentation.update(status(61), battery: 61, external: true, charging: true, now: now.addingTimeInterval(7)) == nil)
    #expect(presentation.update(status(80), battery: 80, external: true, charging: true, now: now.addingTimeInterval(8))?.detail == "80%")
    #expect(presentation.update(status(81), battery: 81, external: true, charging: true, now: now.addingTimeInterval(15)) == nil)
    _ = presentation.update(status(79), battery: 79, external: true, charging: true, now: now.addingTimeInterval(16))
    #expect(presentation.update(status(80), battery: 80, external: true, charging: true, now: now.addingTimeInterval(17)) == nil)
    #expect(presentation.update(status(100), battery: 100, external: true, charging: false, now: now.addingTimeInterval(18))?.detail == "100%")
    #expect(presentation.update(status(100), battery: 100, external: true, charging: false, now: now.addingTimeInterval(25)) == nil)
  }
  @Test func existingPowerAndSystemStatesDoNotOccupyCompactSlotOnLaunch() {
    var presentation = IslandStatusPresentation()
    let states = [IslandActivity(id: "charging", symbol: "powerplug.fill", title: "Full", detail: "100%"),
                  IslandActivity(id: "microphone", symbol: "mic.fill", title: "In use", detail: "App")]
    let now = Date()
    #expect(presentation.update(states, battery: 100, external: true, charging: false, now: now) == nil)
    #expect(presentation.update(states, battery: 100, external: true, charging: false, now: now.addingTimeInterval(10)) == nil)
  }
  @Test func otherStateChangesExpireWithoutProgressTicksRestartingThem() {
    var presentation = IslandStatusPresentation()
    let now = Date()
    _ = presentation.update([], battery: nil, external: false, charging: false, now: now)
    let mic = IslandActivity(id: "microphone", symbol: "mic.fill", title: "In use", detail: "App")
    #expect(presentation.update([mic], battery: nil, external: false, charging: false, now: now)?.id == "microphone")
    #expect(presentation.update([mic], battery: nil, external: false, charging: false, now: now.addingTimeInterval(7)) == nil)
    _ = presentation.update([], battery: nil, external: false, charging: false, now: now.addingTimeInterval(8))
    #expect(presentation.update([mic], battery: nil, external: false, charging: false, now: now.addingTimeInterval(9))?.id == "microphone")
    var copying = IslandActivity(id: "file:1", symbol: "doc.on.doc", title: "Copy", detail: "10%")
    _ = presentation.update([mic, copying], battery: nil, external: false, charging: false, now: now.addingTimeInterval(10))
    copying = .init(id: copying.id, symbol: copying.symbol, title: copying.title, detail: "20%")
    #expect(presentation.update([mic, copying], battery: nil, external: false, charging: false, now: now.addingTimeInterval(17)) == nil)
  }
  @Test func compactStatusAndDetailedPanelHaveIndependentLifetimes() {
    let metrics = Metrics()
    metrics.battery = 100; metrics.onExternalPower = true; metrics.charging = false
    let activities = SystemActivities(metrics: metrics, start: false)
    activities.sample()
    #expect(activities.compactActivity == nil)
    #expect(activities.activities.contains { $0.id == "charging" })
    metrics.onExternalPower = false
    activities.sample()
    #expect(activities.compactActivity?.id == "power-change")
  }
  @Test func inlineTitleEditPreservesConcurrentSyncFields() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = Store(directory: folder)
    let original = TaskItem(title: "Original")
    store.data.tasks = [original]
    store.data.tasks[0].notes = "External edit"
    store.data.tasks[0].due = Date()
    store.data.tasks[0].eventID = "remote"
    var edited = original; edited.title = "Inline edit"
    #expect(store.saveTask(edited, original: original, isNew: false))
    #expect(store.data.tasks[0].title == "Inline edit")
    #expect(store.data.tasks[0].notes == "External edit")
    #expect(store.data.tasks[0].due != nil)
    #expect(store.data.tasks[0].eventID == "remote")
  }
  @Test func activityValuesUseTrailingColumnWithoutLosingDescriptions() {
    let charge = IslandActivity(id: "charging", symbol: "powerplug.fill", title: "Charging", detail: "80% · 20 min")
    #expect(charge.trailingValue == "80%")
    #expect(charge.supportingDetail == "20 min")
    let mic = IslandActivity(id: "microphone", symbol: "mic.fill", title: "Mic", detail: "In use")
    #expect(mic.trailingValue == "In use" && mic.supportingDetail.isEmpty)
    let bluetooth = IslandActivity(id: "bluetooth-battery:device", symbol: "battery", title: "Device", detail: "Low · 10%")
    #expect(bluetooth.trailingValue == "10%" && bluetooth.supportingDetail == "Low")
  }

  @Test func microphoneRowPersistsAndMuteOverridesProcessUsage() {
    let idle = IslandActivity.microphone(muted: false, inUse: false)
    let active = IslandActivity.microphone(muted: false, inUse: true)
    let muted = IslandActivity.microphone(muted: true, inUse: true)
    let mutedIdle = IslandActivity.microphone(muted: true, inUse: false)
    #expect(idle.id == active.id && active.id == muted.id)
    #expect(idle.title == L("麦克风") && idle.detail == L("未使用"))
    #expect(active.detail == L("使用中") && active.symbol == "mic.fill")
    #expect(muted.detail == L("已静音") && muted.symbol == "mic.slash.fill")
    #expect(muted == mutedIdle)
    var presentation = IslandStatusPresentation()
    let now = Date()
    #expect(presentation.update([idle], battery: nil, external: false, charging: false, now: now) == nil)
    #expect(presentation.update([active], battery: nil, external: false, charging: false, now: now)?.detail == L("使用中"))
    #expect(presentation.update([muted], battery: nil, external: false, charging: false, now: now)?.detail == L("已静音"))
    #expect(presentation.update([mutedIdle], battery: nil, external: false, charging: false, now: now.addingTimeInterval(7)) == nil)
    #expect(IslandActivity.microphone(muted: nil, inUse: nil).detail == L("无法读取"))
  }

  @Test func idleAndUnknownMicrophoneStatesDoNotTakeOverCompactActivity() {
    var presentation = IslandStatusPresentation()
    let now = Date()
    let idle = IslandActivity.microphone(muted: false, inUse: false)
    let unknown = IslandActivity.microphone(muted: false, inUse: nil)
    let active = IslandActivity.microphone(muted: false, inUse: true)
    let screenshot = IslandActivity(id: "file:screenshot", symbol: "camera.viewfinder",
                                    title: "Screenshot", detail: "Capture.png")
    func update(_ states: [IslandActivity], at second: TimeInterval) -> IslandActivity? {
      presentation.update(states, battery: nil, external: false, charging: false,
                          now: now.addingTimeInterval(second))
    }

    #expect(update([idle], at: 0) == nil)
    #expect(update([unknown, screenshot], at: 1) == screenshot)
    #expect(update([idle, screenshot], at: 2) == screenshot)
    #expect(update([active], at: 3) == active)
    #expect(update([unknown], at: 4) == nil)
    #expect(update([idle], at: 5) == nil)
    #expect(update([active], at: 6) == active)
    #expect(update([idle], at: 7) == nil)
  }

  @Test func microphoneUsageRequiresAReportedInputRoute() {
    func reading(_ processes: [UInt32], running: [UInt32: Bool],
                 devices: [UInt32: [UInt32]]) -> Bool? {
      SystemActivities.microphoneReading(in: processes, inputRunning: { running[$0] },
                                         inputDevices: { devices[$0] })
    }

    #expect(reading([], running: [:], devices: [:]) == false)
    #expect(reading([1], running: [1: false], devices: [1: [78]]) == false)
    #expect(reading([1], running: [:], devices: [1: [78]]) == nil)
    #expect(reading([1], running: [1: true], devices: [1: []]) == nil)
    #expect(reading([1], running: [1: true], devices: [1: [0]]) == nil)
    #expect(reading([1], running: [1: true], devices: [:]) == nil)
    #expect(reading([1], running: [1: true], devices: [1: [89]]) == true)
    #expect(reading([1, 2], running: [1: true, 2: true], devices: [1: [], 2: [78]]) == true)
  }

  @Test func statusPanelListsIdleAndDisabledMonitorsWithoutCreatingCompactEvents() {
    let metrics = Metrics()
    let activities = SystemActivities(metrics: metrics, start: false)
    activities.sample()
    let rows = activities.monitoredActivities
    #expect(rows.filter { $0.id == "microphone" }.count == 1)
    #expect(rows.contains { $0.id == "camera" })
    for id in ["power", "network", "thermal", "caps-lock", "mirroring", "input-source", "frontmost", "bluetooth",
      "file-copying", "file-receiving", "file-downloading", "file-screenshot", "file-printing", "file-backup", "file-volume",
      "timer", "alarm", "stopwatch", "awake"] {
      #expect(rows.contains { $0.id == "monitor:" + id })
    }
    #expect(rows.first { $0.id == "monitor:bluetooth" }?.trailingValue == L("已禁用"))
    #expect(rows.first { $0.id == "monitor:file-copying" }?.trailingValue == L("未设置"))
    #expect(rows.first { $0.id == "monitor:timer" }?.trailingValue == L("未使用"))
    #expect(activities.compactActivity == nil)
  }

  @Test func configuredButUnreadableMonitorsAreNotPresentedAsIdle() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = Store(directory: directory)
    store.data.settings.bluetoothActivitiesEnabled = true
    store.data.settings.fileActivityBookmarks = [Data([0])]
    let activities = SystemActivities(metrics: Metrics(), store: store, start: false)
    activities.sample()
    #expect(activities.monitoredActivities.first { $0.id == "monitor:bluetooth" }?.trailingValue == L("无法读取"))
    #expect(activities.monitoredActivities.first { $0.id == "monitor:file-copying" }?.trailingValue == L("无法读取"))
    store.data.settings.systemActivitiesEnabled = false
    activities.sample()
    #expect(activities.monitoredActivities.isEmpty && activities.compactActivity == nil)
  }

  @Test func disabledIntegrationsStopTheirTransientEvents() {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = Store(directory: directory)
    let activities = SystemActivities(metrics: Metrics(), store: store, start: false)
    activities.announce(id: "volume", symbol: "externaldrive", title: "Connected")
    #expect(activities.compactActivity == nil)
    store.data.settings.extendedSystemActivities = true
    activities.announce(id: "volume", symbol: "externaldrive", title: "Connected")
    #expect(activities.compactActivity?.id == "volume")
    store.data.settings.extendedSystemActivities = false
    activities.sample()
    #expect(activities.compactActivity == nil)
    #expect(activities.monitoredActivities.first { $0.id == "monitor:file-volume" }?.trailingValue == L("已禁用"))
    store.data.settings.bluetoothActivitiesEnabled = true
    activities.announce(id: "bluetooth", symbol: "wave.3.right", title: "Connected")
    #expect(activities.compactActivity?.id == "bluetooth")
    store.data.settings.bluetoothActivitiesEnabled = false
    activities.sample()
    #expect(activities.compactActivity == nil)
    activities.announce(id: "frontmost", symbol: "app", title: "App")
    #expect(activities.compactActivity == nil)
  }

}
