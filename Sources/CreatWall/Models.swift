import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

enum Page: String, CaseIterable, Identifiable, Codable {
  case home, launcher, files, notes, translate, todos, focus, weather, system, shortcuts,
    notifications, windows, settings
  var id: String { rawValue }
  var title: String {
    switch self {
    case .home: L("主页")
    case .launcher: L("应用启动台")
    case .files: L("文件暂存")
    case .notes: L("笔记与摘录")
    case .translate: L("翻译与朗读")
    case .todos: L("日历与待办")
    case .focus: L("番茄钟")
    case .weather: L("日历天气")
    case .system: L("系统面板")
    case .shortcuts: L("快捷指令")
    case .notifications: L("实时通知")
    case .windows: L("桌面窗口管理")
    case .settings: L("通用设置")
    }
  }
  var icon: String {
    switch self {
    case .home: "house.fill"
    case .launcher: "square.grid.3x3.fill"
    case .files: "folder.fill"
    case .notes: "note.text"
    case .translate: "character.bubble.fill"
    case .todos: "checklist"
    case .focus: "timer"
    case .weather: "cloud.sun.fill"
    case .system: "gauge.with.dots.needle.67percent"
    case .shortcuts: "command"
    case .notifications: "bell.fill"
    case .windows: "sidebar.left"
    case .settings: "gearshape.fill"
    }
  }
}
enum Widget: String, CaseIterable, Identifiable, Codable {
  case weather, apps, system, mirror, todos, shortcuts, notes, focus, photo
  var id: String { rawValue }
  var islandWidth: CGFloat {
    switch self {
    case .weather: DateCardStyle.flip.preferredWidth
    case .apps: 168
    case .system: 184
    case .mirror: 120
    case .todos: 176
    case .shortcuts: 138
    case .notes: 206
    case .focus: 106
    case .photo: 116
    }
  }
  func islandWidth(for dateCardStyle: DateCardStyle) -> CGFloat {
    self == .weather ? dateCardStyle.preferredWidth : islandWidth
  }
  var title: String {
    switch self {
    case .weather: L("日历天气")
    case .apps: L("快捷启动")
    case .system: L("系统面板")
    case .mirror: L("镜子")
    case .todos: L("待办事项")
    case .shortcuts: L("快捷指令")
    case .notes: L("临时笔记")
    case .focus: L("番茄钟")
    case .photo: L("照片")
    }
  }
  var page: Page? {
    switch self {
    case .weather: .weather
    case .apps: .launcher
    case .system: .system
    case .mirror, .photo: nil
    case .todos: .todos
    case .shortcuts: .shortcuts
    case .notes: .notes
    case .focus: .focus
    }
  }
  var icon: String { self == .mirror ? "camera.fill" : (page?.icon ?? "photo.fill") }
  var color: Color { page.map(Style.color) ?? Color(red: 0.91, green: 0.64, blue: 0.38) }

}
struct TaskItem: Codable, Identifiable, Equatable {
  var id = UUID()
  var title: String
  var status = 0
  var priority = 0
  var due: Date?
  var notes = ""
  var category = ""
  var tags = ""
  var modified = Date()
  var reminderID: String?
  var eventID: String?
  var reminderSyncedAt: Date?
  var eventSyncedAt: Date?
  var reminderDeleted = false
  var eventDeleted = false
}
struct NoteItem: Codable, Identifiable {
  var id = UUID()
  var title = L("未命名笔记")
  var text = ""
  var rtf: Data?
  var isClip = false
  var modified = Date()
}
struct ShelfItem: Codable, Identifiable {
  var id = UUID()
  var name: String
  var path: String
  var bookmark: Data
  var pinned = false
  var group = "inbox"
  var added = Date()
}
struct AppFolder: Codable, Identifiable {
  var id = UUID()
  var name: String
  var apps: [String]
}
struct PhotoItem: Codable, Identifiable {
  var id = UUID()
  var bookmark: Data
  var name: String
}
struct FocusSession: Codable, Identifiable {
  var id = UUID()
  var task: String
  var minutes: Int
  var date = Date()
}
enum DateCardStyle: String, Codable, CaseIterable, Identifiable {
  case flip, analogCalendar, weatherForecast, weatherDashboard, tileCalendar, dotCalendar
  var id: String { rawValue }
  var preferredWidth: CGFloat {
    switch self {
    case .flip: 196
    case .analogCalendar: 232
    case .weatherForecast: 216
    case .weatherDashboard: 248
    case .tileCalendar: 224
    case .dotCalendar: 196
    }
  }
  var title: String {
    switch self {
    case .flip: L("翻页时钟")
    case .analogCalendar: L("指针时钟与月历")
    case .weatherForecast: L("天气预报卡片")
    case .weatherDashboard: L("天气时钟拼图")
    case .tileCalendar: L("方格月历")
    case .dotCalendar: L("点阵月历")
    }
  }
}
enum SystemCardStyle: String, Codable, CaseIterable, Identifiable {
  case bars, rings, arcs
  var id: String { rawValue }
  var title: String {
    switch self {
    case .bars: L("条形仪表")
    case .rings: L("三环仪表")
    case .arcs: L("半圆仪表")
    }
  }
}
enum FocusDialStyle: String, Codable, CaseIterable, Identifiable {
  case sunburst, graphite
  var id: String { rawValue }
  var title: String { self == .sunburst ? L("橙黄圆弧") : L("石墨刻度") }
}
enum IslandForm: String, Codable, CaseIterable, Identifiable {
  case attached, floating
  var id: String { rawValue }
  var title: String { self == .attached ? L("贴顶刘海") : L("悬浮胶囊") }
  var topSpacing: CGFloat { self == .floating ? 4 : 0 }
}
enum IslandBackground: String, Codable, CaseIterable, Identifiable {
  case black, frosted, liquid, simulated
  var id: String { rawValue }
  var title: String {
    switch self {
    case .black: L("纯黑色")
    case .frosted: L("毛玻璃")
    case .liquid: L("液态玻璃")
    case .simulated: L("仿液态")
    }
  }
}
struct Settings: Codable {
  var islandBackground: IslandBackground? = nil
  var effectiveIslandBackground: IslandBackground { islandBackground ?? (glass ? .liquid : .black) }
  mutating func setIslandBackground(_ mode: IslandBackground) { islandBackground = mode; glass = mode != .black }

  var islandForm: IslandForm? = nil
  var systemActivitiesEnabled: Bool? = nil
  var frontmostAppIntegration: Bool? = nil
  var frontmostAppDuration: Double? = nil
  var fileActivityBookmarks: [Data]? = nil
  var extendedSystemActivities: Bool? = nil
  var bluetoothActivitiesEnabled: Bool? = nil

  var shortcutDefaultsInitialized: Bool? = nil
  var focusDialStyle: FocusDialStyle? = nil
  var systemCardStyle: SystemCardStyle? = nil
  // Optional so documents saved before style selection retain the original clock.
  var dateCardStyle: DateCardStyle? = nil
  var windowSidebarShortcut: WindowSidebarShortcut? = nil
  var windowManagementEnabled: Bool? = nil
  var compactItems: CompactSelection? = nil
  var widgets: [Widget] = [
    .weather, .apps, .system, .mirror, .todos, .shortcuts, .notes, .focus, .photo,
  ]
  var hoverExpand = false
  var hoverDelay = 0.45
  var autoCollapse = true
  var width = 760.0
  var allScreens = false
  var glass = true
  // Read legacy saved values; placement now always uses the display center.
  var horizontalOffset = 0.0
  var focusMinutes = 25
  var shortBreak = 5
  var longBreak = 15
  var rounds = 4
  var autoStart = false
  var dailyGoal = 120
  var cleanupDays = 7
  var healthEnabled = false
  var healthInterval = 60
  var quietStart = 22
  var quietEnd = 8
  var quietEnabled = true
  var batteryAlert = true
  var lowBattery = 20
  var diskAlert = true
  var diskThreshold = 10
  var weatherAlert = false
  var launchAtLogin = false
  // Preserve the workspace field so older builds can still read this document.
  var showAtLaunch = true
  var hideMenuIcon = false
}
struct Document: Codable {
  var islandTools: IslandToolState? = nil
  var tasks: [TaskItem] = []
  var notes: [NoteItem] = []
  var shelf: [ShelfItem] = []
  var favoriteApps: [String] = []
  var appOrder: [String] = []
  var folders: [AppFolder] = []
  var photos: [PhotoItem] = []
  var focusSessions: [FocusSession] = []
  var pinnedShortcuts: [String] = []
  var settings = Settings()
  var ignoredRemoteIDs: [String] = []
  var reminderCalendar = ""
  var eventCalendar = ""
  var remindersEnabled = false
  var eventsEnabled = false
  var pendingRemoteDeletes: [String] = []
}
struct Countdown {
  var remaining: TimeInterval
  var deadline: Date?
  var running: Bool { deadline != nil }
  func seconds(at date: Date) -> TimeInterval {
    max(0, deadline.map { $0.timeIntervalSince(date) } ?? remaining)
  }
  mutating func start(at date: Date) { deadline = date.addingTimeInterval(remaining) }
  mutating func pause(at date: Date) {
    remaining = seconds(at: date)
    deadline = nil
  }
}
struct SyncDecision {
  enum Action: Equatable { case push, pull, unchanged }
  static func action(local: Date, remote: Date, synced: Date?) -> Action {
    guard let synced else { return local >= remote ? .push : .pull }
    if remote > synced && remote > local { return .pull }
    if local > synced { return .push }
    return .unchanged
  }
}
@MainActor final class Store: ObservableObject {
  @Published var data = Document() { didSet { save() } }
  @Published var error: String?
  @Published var page: Page = .home
  @Published var selectedNote: UUID?
  let url: URL
  private(set) var isFirstLaunch = false
  init(directory: URL? = nil) {
    let dir =
      directory
      ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("CreatWall")
    url = dir.appendingPathComponent("workspace.json")
    do {
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      if FileManager.default.fileExists(atPath: url.path) {
        data = try JSONDecoder().decode(Document.self, from: Data(contentsOf: url))
      } else {
        isFirstLaunch = true
      }
    } catch {
      self.writeBlocked = true
      self.error = L("无法读取本地数据：{0}。未覆盖原文件。", error.localizedDescription)
    }
  }
  private var writeBlocked = false
  func save() {
    guard !writeBlocked else { return }
    do {
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
      try encoder.encode(data).write(to: url, options: .atomic)
    } catch { self.error = L("保存失败：{0}", error.localizedDescription) }
  }
  // Apply only fields edited by the user, keeping any sync results received while the sheet was open.
  @discardableResult
  func saveTask(_ edited: TaskItem, original: TaskItem, isNew: Bool) -> Bool {
    if isNew {
      guard !data.tasks.contains(where: { $0.id == edited.id }) else { return false }
      var task = edited
      task.modified = Date()
      data.tasks.append(task)
      return true
    }
    guard let i = data.tasks.firstIndex(where: { $0.id == edited.id }) else { return false }
    var task = data.tasks[i]
    if edited.title != original.title { task.title = edited.title }
    if edited.status != original.status { task.status = edited.status }
    if edited.priority != original.priority { task.priority = edited.priority }
    if edited.due != original.due { task.due = edited.due }
    if edited.notes != original.notes { task.notes = edited.notes }
    if edited.category != original.category { task.category = edited.category }
    if edited.tags != original.tags { task.tags = edited.tags }
    if task != data.tasks[i] { task.modified = Date(); data.tasks[i] = task }
    return true
  }
  func noteBinding(for note: NoteItem) -> Binding<NoteItem> {
    Binding(get: { self.data.notes.first(where: { $0.id == note.id }) ?? note }, set: { updated in
      guard let i = self.data.notes.firstIndex(where: { $0.id == note.id }) else { return }
      var updated = updated
      updated.id = note.id
      updated.modified = Date()
      self.data.notes[i] = updated
    })
  }
  func moveApp(_ source: String, before target: String, catalog: [String]) {
    guard source != target, catalog.contains(source), catalog.contains(target) else { return }
    var order = data.appOrder
    let known = Set(order)
    order.append(contentsOf: catalog.filter { !known.contains($0) })
    order.removeAll { $0 == source }
    guard let index = order.firstIndex(of: target) else { return }
    order.insert(source, at: index)
    data.appOrder = order
  }
  func removeTask(_ id: UUID) {
    if let t = data.tasks.first(where: { $0.id == id }) {
      if let v = t.reminderID { data.ignoredRemoteIDs.append(v) }
      if let v = t.eventID { data.ignoredRemoteIDs.append(v) }
    }
    data.tasks.removeAll { $0.id == id }
  }
  func initializeShortcutDefaults(from names: [String]) {
    guard data.settings.shortcutDefaultsInitialized != true else { return }
    guard !data.pinnedShortcuts.isEmpty || !names.isEmpty else { return }
    var next = data
    if next.pinnedShortcuts.isEmpty { next.pinnedShortcuts = Array(names.shuffled().prefix(2)) }
    next.settings.shortcutDefaultsInitialized = true
    data = next
  }
  func setPinnedShortcuts(_ names: [String]) {
    var next = data
    next.pinnedShortcuts = Array(names.prefix(2))
    next.settings.shortcutDefaultsInitialized = true
    data = next
  }
  func addTask(_ title: String) {
    let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !t.isEmpty else { return }
    data.tasks.append(TaskItem(title: t))
  }
  func addNote(clip: Bool = false, text: String = "") {
    let note = NoteItem(title: clip ? L("新摘录") : L("新笔记"), text: text, isClip: clip)
    data.notes.append(note)
    selectedNote = note.id
  }
  func noteToTask(_ id: UUID, showTasksInWorkbench: Bool) {
    guard let n = data.notes.first(where: { $0.id == id }) else { return }
    addTask(n.text.isEmpty ? n.title : String(n.text.prefix(160)))
    if showTasksInWorkbench { page = .todos }
  }
  func addFiles(_ urls: [URL]) {
    for u in urls where !data.shelf.contains(where: { $0.path == u.path }) {
      let access = u.startAccessingSecurityScopedResource()
      defer { if access { u.stopAccessingSecurityScopedResource() } }
      do {
        let bookmark = try u.bookmarkData(
          options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        data.shelf.append(ShelfItem(name: u.lastPathComponent, path: u.path, bookmark: bookmark))
      } catch { self.error = L("无法暂存 {0}：{1}", u.lastPathComponent, error.localizedDescription) }
    }
  }
  func resolve(_ item: ShelfItem) -> URL? {
    var stale = false
    do {
      let u = try URL(
        resolvingBookmarkData: item.bookmark, options: [.withSecurityScope, .withoutUI],
        relativeTo: nil, bookmarkDataIsStale: &stale)
      if (stale || u.path != item.path), let i = data.shelf.firstIndex(where: { $0.id == item.id }) {
        let a = u.startAccessingSecurityScopedResource()
        defer { if a { u.stopAccessingSecurityScopedResource() } }
        var refreshed = data.shelf[i]
        refreshed.bookmark = try u.bookmarkData(
          options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        refreshed.path = u.path
        refreshed.name = u.lastPathComponent
        data.shelf[i] = refreshed
      }
      return u
    } catch {
      self.error = L("文件授权已失效，请重新添加 {0}", item.name)
      return nil
    }
  }
  func chooseFiles(aboveIsland: Bool = false) {
    let p = NSOpenPanel()
    p.canChooseDirectories = true
    p.allowsMultipleSelection = true
    if IslandPanel.runFilePicker(p, aboveIsland: aboveIsland) == .OK { addFiles(p.urls) }
  }
  func choosePhotos(aboveIsland: Bool = false) {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.image]
    panel.allowsMultipleSelection = true
    guard IslandPanel.runFilePicker(panel, aboveIsland: aboveIsland) == .OK else { return }
    for url in panel.urls {
      let access = url.startAccessingSecurityScopedResource()
      defer { if access { url.stopAccessingSecurityScopedResource() } }
      do {
        data.photos.append(PhotoItem(bookmark: try url.bookmarkData(options: .withSecurityScope,
          includingResourceValuesForKeys: nil, relativeTo: nil), name: url.lastPathComponent))
      } catch { self.error = error.localizedDescription }
    }
  }
  func movePhoto(_ id: UUID, to destination: Int) {
    guard let source = data.photos.firstIndex(where: { $0.id == id }),
      data.photos.indices.contains(destination), source != destination else { return }
    var photos = data.photos
    photos.insert(photos.remove(at: source), at: destination)
    data.photos = photos
  }
  func removePhoto(_ id: UUID) { data.photos.removeAll { $0.id == id } }
  func cleanShelf(now: Date = Date()) {
    let days = data.settings.cleanupDays
    guard days > 0 else { return }
    data.shelf.removeAll { !$0.pinned && now.timeIntervalSince($0.added) > Double(days) * 86400 }
  }
}
