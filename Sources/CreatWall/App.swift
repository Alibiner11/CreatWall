import AppKit
import AppBundle
import Carbon
import Combine
import SwiftUI
import os
#if DEBUG
import Darwin
#endif

@main struct CreatWallApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
  init() {
    #if DEBUG
      enforceFixtureEnvironment()
    #endif
  }
  var body: some Scene {
    let _ = Localization.language
    SwiftUI.Settings { EmptyView() }.commands {
      CommandGroup(replacing: .appSettings) {
        Button(L("展开 / 收起灵动岛")) { delegate.toggleIsland() }.keyboardShortcut(
          "2", modifiers: [.control, .option])
        Button(L("打开窗口侧栏")) { delegate.openWindowSidebar() }
      }
    }
  }
}

#if DEBUG
/// Only signed test artifacts contain this marker. Re-exec before creating any
/// models so ProcessInfo sees isolation even when LaunchServices starts the app.
private func enforceFixtureEnvironment() {
  func reject(_ reason: String) -> Never {
    fputs("[creatwall-fixture] refused startup: \(reason)\n", stderr)
    _exit(78)
  }
  guard let marker = Bundle.main.object(forInfoDictionaryKey: "CreatWallFixtureEnvironment") else { return }
  let rootKeys = ["CREATWALL_TEST_DATA_DIR", "CREATWALL_WINDOW_MANAGEMENT_TEST_ROOT"]
  let pidKey = "CREATWALL_WINDOW_TEST_PIDS"
  guard let overrides = marker as? [String: String], Set(overrides.keys) == Set(rootKeys + [pidKey]),
        let expectedPath = Bundle.main.object(forInfoDictionaryKey: "CreatWallFixtureExecutablePath") as? String,
        expectedPath.hasPrefix("/"), !expectedPath.contains("\0") else { reject("invalid fixture marker") }
  let temporaryRoots = [FileManager.default.temporaryDirectory, URL(fileURLWithPath: "/tmp")]
    .map { $0.resolvingSymlinksInPath().standardizedFileURL.path }
  for key in rootKeys {
    guard let value = overrides[key], value.hasPrefix("/"), !value.contains("\0") else { reject("invalid fixture root") }
    let path = URL(fileURLWithPath: value).resolvingSymlinksInPath().standardizedFileURL.path
    guard temporaryRoots.contains(where: { path.hasPrefix($0 + "/") }) else { reject("fixture root is outside temporary directories") }
  }
  let identifiers = overrides[pidKey]!.split(separator: ",", omittingEmptySubsequences: false)
  guard !identifiers.isEmpty else { reject("missing fixture process identifier") }
  for identifier in identifiers {
    guard let pid = Int32(identifier), pid > 0 else { reject("invalid fixture process identifier") }
    var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
    guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0,
          String(cString: buffer) == expectedPath else { reject("fixture process is missing or has a different executable") }
  }
  let existing = ProcessInfo.processInfo.environment
  guard overrides.contains(where: { existing[$0.key] != $0.value }) else {
    let log = URL(fileURLWithPath: overrides["CREATWALL_WINDOW_MANAGEMENT_TEST_ROOT"]!)
      .appendingPathComponent("fixture-runtime.log")
    _ = freopen(log.path, "a", stderr)
    setvbuf(stderr, nil, _IONBF, 0)
    return
  }
  guard let executable = Bundle.main.executableURL?.path else { reject("missing executable") }
  var arguments = CommandLine.arguments.map { strdup($0) } + [nil]
  var environment = existing.merging(overrides, uniquingKeysWith: { _, isolated in isolated })
    .map { strdup("\($0.key)=\($0.value)") } + [nil]
  executable.withCString { path in
    arguments.withUnsafeMutableBufferPointer { argv in
      environment.withUnsafeMutableBufferPointer { envp in
        _ = execve(path, argv.baseAddress!, envp.baseAddress!)
      }
    }
  }
  reject("could not restart with fixture environment")
}
#endif

final class IslandPanel: NSPanel {
  var acceptsFocus = false
  override var canBecomeKey: Bool { acceptsFocus }
  override var canBecomeMain: Bool { false }

  static func runFilePicker(_ picker: NSOpenPanel, aboveIsland: Bool) -> NSApplication.ModalResponse {
    // In an accessory app runModal resets the picker to modalPanel level (8),
    // even after assigning a higher level. Keep our status-bar surfaces below
    // that native level for the whole modal session instead.
    let surfaces = NSApp.windows.filter {
      $0.isVisible && ($0 is IslandPanel || $0.identifier?.rawValue.hasPrefix("CreatWall.IslandDialog.") == true || $0.identifier?.rawValue == "CreatWall.FilePreview" || $0.identifier?.rawValue == "CreatWall.PhotoManager"
        || $0.identifier?.rawValue.hasPrefix("WinMux.workspaceSidebar.") == true)
    }.map { ($0, $0.level) }
    let previousKeyWindow = NSApp.keyWindow
    for (window, _) in surfaces { window.level = .floating }
    picker.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
    defer {
      for (window, level) in surfaces { window.level = level }
      if aboveIsland, NSApp.isActive, let window = previousKeyWindow, window.isVisible,
        window.contentView != nil, window is IslandPanel {
        window.makeKeyAndOrderFront(nil)
      }
    }
    // A nonactivating island can be key while another app is still frontmost.
    // The native file picker needs the host to own keyboard and mouse focus.
    if NSWorkspace.shared.frontmostApplication?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
      NSApp.activate(ignoringOtherApps: true)
    }
    return picker.runModal()
  }
}
final class LauncherWindow: NSWindow {
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { true }
}
@MainActor final class IslandController: ObservableObject {
  enum Mode { case compact, expanded }
  @Published var mode: Mode = .compact
  @Published private(set) var contentHeight = Double(IslandGeometry().expandedHeight)
  @Published var showingActivities = false { didSet { refreshProtection() } }
  @Published var showingPhotos = false { didSet { refreshProtection() } }
  @Published var arrangingWidgets = false {
    didSet { refreshProtection(); resize(animated: true) }
  }
  @Published var toolSetup: IslandToolSetup? { didSet { refreshProtection() } }
  @Published var pinned = false {
    didSet { if !pinned { scheduleAutomaticCollapseIfNeeded() } }
  }
  @Published private(set) var protecting = false
  @Published var hovered = false
  @Published var selectedTab = 0 {
    didSet {
      guard selectedTab != oldValue else { return }
      finishCurrentEditing()
      resize(animated: true)
    }
  }
  private var contentProtection: [Bool: Bool] = [:]
  private var trackingMenus = Set<ObjectIdentifier>()
  let model: AppModel
  let screen: NSScreen
  let panel: IslandPanel
  private var hoverWork: DispatchWorkItem?
  private var hoverGeneration = 0
  private let presentsWindow: Bool
  private var closed = false
  private var mouseMonitor: Any?
  private var keyMonitor: Any?
  private var localMouseMonitor: Any?
  private var subscriptions = Set<AnyCancellable>()
  private var surface: IslandSurface!
  private var targetFrame: CGRect?
  private var renderedForm: IslandForm?
  private var widthDraft: CGFloat?
  var form: IslandForm { model.store.data.settings.islandForm ?? .attached }
  var expandedWidth: CGFloat { min(widthDraft ?? CGFloat(model.store.data.settings.width), screen.frame.width - 30) }
  init(model: AppModel, screen: NSScreen, present: Bool = true) {
    self.model = model
    self.screen = screen
    self.presentsWindow = present
    contentHeight = Double(IslandGeometry(screen: screen).expandedHeight)
    panel = IslandPanel(
      contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
      defer: false)
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.level = .statusBar
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.acceptsMouseMovedEvents = true
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    panel.identifier = NSUserInterfaceItemIdentifier("CreatWall.Island")
    surface = IslandSurface(controller: self)
    panel.contentView = surface
    resize(animated: false)
    if present { panel.orderFrontRegardless() }
    let layoutChanges = model.store.$data.map { document -> (settings: Settings, hasFolders: Bool) in
      (settings: document.settings, hasFolders: !document.folders.isEmpty)
    }
    layoutChanges.removeDuplicates { lhs, rhs in
      let a = lhs.settings, b = rhs.settings
      return lhs.hasFolders == rhs.hasFolders && a.width == b.width && a.widgets == b.widgets
        && a.dateCardStyle == b.dateCardStyle && a.islandForm == b.islandForm
        && a.effectiveIslandBackground == b.effectiveIslandBackground
    }.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in
      self?.resize(animated: false)
    }.store(in: &subscriptions)
    for (name, active) in [(NSMenu.didBeginTrackingNotification, true), (NSMenu.didEndTrackingNotification, false)] {
      NotificationCenter.default.publisher(for: name).sink { [weak self] note in
        guard let self, !self.closed, let menu = note.object as? NSMenu else { return }
        if active {
          guard self.protecting || self.panel.isKeyWindow || self.hovered else { return }
          self.trackingMenus.insert(ObjectIdentifier(menu))
        } else { self.trackingMenus.remove(ObjectIdentifier(menu)) }
        self.refreshProtection()
      }.store(in: &subscriptions)
    }
    NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)
      .receive(on: RunLoop.main).sink { [weak self] notification in
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
          app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        self?.dismissActivitiesForExternalInteraction()
      }.store(in: &subscriptions)
    mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .mouseMoved, .leftMouseDragged]) {
      [weak self] event in
      Task { @MainActor in
        guard let self, let surface = self.surface else { return }
        self.synchronizePointer()
        guard event.type == .leftMouseDown || event.type == .rightMouseDown else { return }
        self.dismissActivitiesForExternalInteraction()
        guard !surface.containsScreenPoint(NSEvent.mouseLocation),
          self.panel.attachedSheet == nil, !self.protecting, !self.pinned
        else { return }
        self.collapse()
      }
    }
    localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [
      .leftMouseDown, .rightMouseDown,
      .mouseMoved, .leftMouseDragged,
    ]) { [weak self] event in
      Task { @MainActor in
        guard let self else { return }
        self.synchronizePointer()
        guard event.type == .leftMouseDown || event.type == .rightMouseDown,
          event.window !== self.panel, !self.protecting, !self.pinned else { return }
        self.collapse()
      }
      return event
    }
    keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      guard let self else { return event }
      return self.handleKeyDown(event)
    }
  }
  func dismissActivitiesForExternalInteraction() {
    guard showingActivities || showingPhotos else { return }
    showingActivities = false
    showingPhotos = false
  }
  func handleKeyDown(_ event: NSEvent) -> NSEvent? {
    if event.keyCode == 53, event.window === panel, panel.attachedSheet == nil,
       NSApp.modalWindow == nil {
      if showingActivities || showingPhotos {
        showingActivities = false
        showingPhotos = false
        return nil
      }
      if arrangingWidgets { arrangingWidgets = false; return nil }
      guard !protecting else { return event }
      Task { @MainActor [weak self] in self?.collapse(manual: true) }
      return nil
    }
    return event
  }

  func enter(_ active: Bool) {
    // AppKit tracks menus beyond the island mask. Do not invalidate their
    // SwiftUI source at the background edge; resample when tracking finishes.
    guard !closed, trackingMenus.isEmpty, hovered != active else { return }
    hovered = active
    Logger(subsystem: "com.creatwall.desktop", category: "island").info("hover active=\(active)")
    cancelHoverWork()
    if mode == .compact { resize(animated: true) }
    if !active { scheduleAutomaticCollapseIfNeeded(); return }
    guard mode == .compact, model.store.data.settings.hoverExpand else { return }
    let generation = hoverGeneration
    let work = DispatchWorkItem { [weak self] in
      guard let self, self.hoverGeneration == generation, self.hovered,
        self.model.store.data.settings.hoverExpand else { return }
      self.expand()
    }
    hoverWork = work
    DispatchQueue.main.asyncAfter(
      deadline: .now() + model.store.data.settings.hoverDelay, execute: work)
  }
  private func cancelHoverWork() {
    hoverGeneration += 1
    hoverWork?.cancel()
    hoverWork = nil
  }
  private func scheduleAutomaticCollapseIfNeeded() {
    guard mode == .expanded, !hovered, model.store.data.settings.autoCollapse else { return }
    cancelHoverWork()
    let generation = hoverGeneration
    let work = DispatchWorkItem { [weak self] in
      guard let self, self.hoverGeneration == generation, !self.hovered,
        self.model.store.data.settings.autoCollapse else { return }
      self.collapse()
    }
    hoverWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: work)
  }
  func synchronizePointer() {
    guard presentsWindow, let surface else { return }
    enter(surface.containsScreenPoint(NSEvent.mouseLocation))
  }
  func expand() {
    guard !closed, mode != .expanded else { return }
    cancelHoverWork()
    showingActivities = false
    Logger(subsystem: "com.creatwall.desktop", category: "island").info("expand requested")
    mode = .expanded
    panel.acceptsFocus = true
    model.islandExpanded?(self)
    resize(animated: true)
    if presentsWindow { panel.makeKeyAndOrderFront(nil) }
  }
  func collapse(manual: Bool = false) {
    guard !closed, mode == .expanded, !protecting, (!pinned || manual), panel.attachedSheet == nil, NSApp.modalWindow == nil
    else { return }
    finishCurrentEditing()
    guard panel.makeFirstResponder(nil) else { return }
    cancelHoverWork()
    if manual { pinned = false; cancelHoverWork() }
    Logger(subsystem: "com.creatwall.desktop", category: "island").info("collapse requested")
    mode = .compact
    resize(animated: true)
    panel.resignKey()
    panel.acceptsFocus = false
  }
  private func finishCurrentEditing() {
    if let editor = panel.firstResponder as? NSTextView {
      if let coordinator = editor.delegate as? RichEditor.Coordinator { coordinator.finishEditing(nil) }
      else { editor.unmarkText() }
    }
    panel.makeFirstResponder(nil)
  }
  func protect(_ active: Bool, expandedContent: Bool) {
    guard !closed else { return }
    contentProtection[expandedContent] = active
    refreshProtection()
  }
  private func refreshProtection() {
    let wasProtecting = protecting
    protecting = contentProtection.values.contains(true) || !trackingMenus.isEmpty || toolSetup != nil || showingActivities || showingPhotos || arrangingWidgets
    if wasProtecting && !protecting {
      synchronizePointer()
      scheduleAutomaticCollapseIfNeeded()
    }
  }
  func previewWidth(_ width: Double?) {
    widthDraft = width.map { CGFloat($0) }
    resize(animated: false)
  }
  func resize(animated: Bool) {
    guard let surface else { return }
    let expanded = mode == .expanded
    let geometry = IslandGeometry(screen: screen, form: form)
    let layout = IslandStripLayout(widgets: model.store.data.settings.widgets, viewportWidth: expandedWidth,
      dateStyle: model.store.data.settings.dateCardStyle ?? .flip, edgeInset: form == .floating ? 16 : IslandStripLayout.inset)
    let desiredHeight = Double(geometry.expandedHeight(forTab: selectedTab, stripHeight: layout.contentHeight + (arrangingWidgets ? IslandWidgetEditorLayout.controlsHeight : 0),
      launcherHasFolders: !model.store.data.folders.isEmpty))
    if contentHeight != desiredHeight { contentHeight = desiredHeight }
    let compactScale = hovered ? IslandMotion.compactHoverScale : 1
    let width = expanded ? expandedWidth : geometry.compactWidth * compactScale
    let height = expanded ? min(contentHeight, screen.visibleFrame.height - 25) : geometry.compactHeight * compactScale
    // Keep the native window boundary two physical pixels above the display.
    // The visible bottom edge and collapsed camera geometry stay unchanged.
    let frame = IslandGeometry.centeredFrame(
      in: screen.frame, size: CGSize(width: width, height: height),
      topOverlap: expanded && form == .attached ? 2 / screen.backingScaleFactor : 0, topSpacing: form.topSpacing)
    surface.updateAppearance()
    let formChanged = renderedForm != nil && renderedForm != form
    if targetFrame == frame && !formChanged { return }
    targetFrame = frame
    renderedForm = form
    surface.transition(to: frame, controller: self, animated: animated || formChanged)
  }
  func close() {
    closed = true
    finishCurrentEditing()
    surface?.stop()
    surface = nil
    cancelHoverWork()
    if let localMouseMonitor { NSEvent.removeMonitor(localMouseMonitor) }
    if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
    if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
    localMouseMonitor = nil
    mouseMonitor = nil
    keyMonitor = nil
    subscriptions.removeAll()
    panel.contentView = nil
    panel.close()
  }
}
struct IslandHost: View {
  @ObservedObject var controller: IslandController
  var nativeExpanded: Bool
  var body: some View {
    IslandBody(
      store: controller.model.store, metrics: controller.model.metrics, model: controller.model,
      expanded: nativeExpanded,
      interactiveExpanded: controller.mode == .expanded,
      expandedLayoutWidth: controller.expandedWidth,
      expandedLayoutHeight: CGFloat(controller.contentHeight),
      nativeContent: nativeExpanded, geometry: IslandGeometry(screen: controller.screen, form: controller.form),
      expand: { controller.expand() },
      collapse: {
        controller.collapse(manual: true)
      }, tabSelection: Binding(get: { controller.selectedTab }, set: { controller.selectedTab = $0 }),
      protected: { controller.protect($0, expandedContent: nativeExpanded) },
      activitiesPresented: Binding(get: { controller.showingActivities }, set: { controller.showingActivities = $0 }),
      photosPresented: Binding(get: { controller.showingPhotos }, set: { controller.showingPhotos = $0 }),
      widgetEditing: Binding(get: { controller.arrangingWidgets }, set: { controller.arrangingWidgets = $0 })
    ).contextMenu {
      IslandQuickSettings(controller: controller, store: controller.model.store)
    }.popover(item: Binding(get: { nativeExpanded ? controller.toolSetup : nil }, set: { controller.toolSetup = $0 })) { setup in
      IslandToolsSetupView(setup: setup, tools: controller.model.tools).appLanguage()
    }
  }
}
@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
  var model: AppModel!
  var islands: [IslandController] = []
  var window: NSWindow?
  var launcher: NSWindow?
  var item: NSStatusItem?
  var observers: [NSObjectProtocol] = []
  var subscriptions = Set<AnyCancellable>()
  var hotKey: EventHotKeyRef?
  var hotKeyHandler: EventHandlerRef?
  var windowsHotKey: EventHotKeyRef?
  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.accessory)
    model = AppModel()
    model.wallpapers.start()
    model.desktopTypography.start()
    WinMuxHostSettings.setStartAtLogin = { _ in
      throw NSError(domain: "CreatWall.Login", code: 1,
        userInfo: [NSLocalizedDescriptionKey:
          L("开机启动由 CreatWall 的设置管理，请使用已有的开机启动开关。")])
    }
    WinMuxHostSettings.shortcutConflict = { [weak self] value in
      let shortcut = WindowSidebarShortcut(value)
      if shortcut.conflictsWithIsland {
        return L("此快捷键用于展开灵动岛，请选择其他组合。")
      }
      let sidebar = self?.model.store.data.settings.windowSidebarShortcut ?? .standard
      return sidebar.keyCode >= 0 && shortcut == sidebar ? L("此快捷键已被占用，请重新设置。") : nil
    }
    model.islandExpanded = { [weak self] current in
      self?.islands.filter { $0 !== current }.forEach { $0.collapse() }
    }
    model.previewIslandWidth = { [weak self] width in
      self?.islands.forEach { $0.previewWidth(width) }
    }
    model.showSettings = { [weak self] in self?.openWorkbench() }
    model.showFullscreen = { [weak self] in self?.openLauncher() }
    item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    item?.isVisible = false
    let menuIcon = AppBrand.image.copy() as! NSImage
    menuIcon.size = NSSize(width: 20, height: 20)
    item?.button?.image = menuIcon
    item?.button?.imageScaling = .scaleProportionallyDown
    let menu = NSMenu()
    menu.addItem(withTitle: L("展开 / 收起灵动岛"), action: #selector(toggleIsland), keyEquivalent: "2")
      .target = self
    let windowsItem = menu.addItem(withTitle: L("打开窗口侧栏"), action: #selector(openWindowSidebar), keyEquivalent: "")
    windowsItem.keyEquivalentModifierMask = [.control, .option]
    windowsItem.target = self
    menu.addItem(.separator())
    menu.addItem(withTitle: L("退出 CreatWall"), action: #selector(quit), keyEquivalent: "q").target =
      self
    item?.menu = menu
    observers.append(NotificationCenter.default.addObserver(forName: .appLanguageDidChange, object: nil, queue: .main) {
      [weak self] _ in Task { @MainActor in self?.refreshLocalizedMenus() }
    })
    NSApp.servicesProvider = self
    var eventType = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(
      GetApplicationEventTarget(),
      { _, event, context in
        guard let context, let event else { return OSStatus(eventNotHandledErr) }
        var key = EventHotKeyID()
        guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                nil, MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr else {
          return OSStatus(eventNotHandledErr)
        }
        let delegate = Unmanaged<AppDelegate>.fromOpaque(context).takeUnretainedValue()
        let identifier = key.id
        Task { @MainActor in
          if identifier == 1 { delegate.toggleIsland() }
          else if identifier == 2 { delegate.openWindowSidebar() }
        }
        return noErr
      }, 1, &eventType, Unmanaged.passUnretained(self).toOpaque(), &hotKeyHandler)
    let hotKeyStatus = RegisterEventHotKey(
      UInt32(kVK_ANSI_2), UInt32(controlKey | optionKey),
      EventHotKeyID(signature: 0x4357_414C, id: 1), GetApplicationEventTarget(), 0, &hotKey)
    Logger(subsystem: "com.creatwall.desktop", category: "startup").info(
      "Global hot key registration: \(hotKeyStatus)")
    model.windowManagement.updateShortcut = { [weak self] shortcut in
      self?.registerWindowSidebarShortcut(shortcut) ?? false
    }
    WinMuxHostSettings.recordingChanged = { [weak self] recording in
      guard let self else { return }
      if recording {
        if let key = self.hotKey { UnregisterEventHotKey(key); self.hotKey = nil }
        if let key = self.windowsHotKey { UnregisterEventHotKey(key); self.windowsHotKey = nil }
      } else {
        if self.hotKey == nil {
          _ = RegisterEventHotKey(UInt32(kVK_ANSI_2), UInt32(controlKey | optionKey),
            EventHotKeyID(signature: 0x4357_414C, id: 1), GetApplicationEventTarget(), 0, &self.hotKey)
        }
        _ = self.registerWindowSidebarShortcut(self.model.store.data.settings.windowSidebarShortcut ?? .standard)
      }
    }
    _ = registerWindowSidebarShortcut(model.store.data.settings.windowSidebarShortcut ?? .standard)
    rebuild()
    observers.append(
      NotificationCenter.default.addObserver(
        forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
      ) { [weak self] _ in Task { @MainActor in self?.rebuild() } })
    var lastAll = model.store.data.settings.allScreens
    model.store.$data.dropFirst().sink { [weak self] d in
      if d.settings.allScreens != lastAll {
        lastAll = d.settings.allScreens
        DispatchQueue.main.async { self?.rebuild() }
      }
    }.store(in: &subscriptions)
    if model.store.isFirstLaunch {
      model.store.save()
      openWorkbench()
    }
    Task { @MainActor in await model.windowManagement.restoreIfEnabled() }
  }
  private func refreshLocalizedMenus() {
    for entry in item?.menu?.items ?? [] {
      switch entry.action {
      case #selector(toggleIsland): entry.title = L("展开 / 收起灵动岛")
      case #selector(openWindowSidebar): entry.title = L("打开窗口侧栏")
      case #selector(quit): entry.title = L("退出 CreatWall")
      default: break
      }
    }
    launcher?.title = L("全屏启动台")
  }
  @discardableResult
  func registerWindowSidebarShortcut(_ shortcut: WindowSidebarShortcut) -> Bool {
    guard !shortcut.conflictsWithIsland else { return false }
    if let value = shortcut.value, WinMuxHostSettings.hasNativeBinding(value) { return false }
    if let key = windowsHotKey { UnregisterEventHotKey(key); windowsHotKey = nil }
    if shortcut.keyCode < 0 { model.windowManagement.shortcutAvailable = true; return true }
    let status = RegisterEventHotKey(UInt32(shortcut.keyCode), shortcut.carbonModifiers,
      EventHotKeyID(signature: 0x4357_414C, id: 2), GetApplicationEventTarget(), 0, &windowsHotKey)
    model.windowManagement.shortcutAvailable = status == noErr
    if status != noErr {
      let old = model.store.data.settings.windowSidebarShortcut ?? .standard
      if old != shortcut, old.keyCode >= 0 {
        let restored = RegisterEventHotKey(UInt32(old.keyCode), old.carbonModifiers,
          EventHotKeyID(signature: 0x4357_414C, id: 2), GetApplicationEventTarget(), 0, &windowsHotKey)
        model.windowManagement.shortcutAvailable = restored == noErr
      }
    }
    return status == noErr
  }
  func rebuild() {
    islands.forEach { $0.close() }
    let screens =
      model.store.data.settings.allScreens ? NSScreen.screens : Array(NSScreen.screens.prefix(1))
    islands = screens.map { IslandController(model: model, screen: $0) }
  }
  private func openWorkbench() {
    if window == nil {
      let v = Workspace(store: model.store, model: model)
      let w = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 1000, height: 745),
        styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
        backing: .buffered, defer: false)
      w.delegate = self
      w.title = "CreatWall"
      w.identifier = .init("CreatWall.Workbench")
      w.titlebarAppearsTransparent = true
      w.titleVisibility = .hidden
      w.isReleasedWhenClosed = false
      w.isRestorable = false
      w.contentView = NSHostingView(rootView: v.appLanguage())
      w.center()
      window = w
    }
    window?.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }
  @objc func openWindowSidebar() {
    model.windowManagement.reveal()
    if let error = model.windowManagement.error {
      model.activities.announce(id: "window-sidebar", symbol: "sidebar.left", title: error)
    }
  }
  @objc func toggleIsland() {
    guard
      let island = islands.first(where: { $0.screen.frame.contains(NSEvent.mouseLocation) })
        ?? islands.first
    else { return }
    if island.mode == .expanded {
      island.collapse(manual: true)
    } else {
      island.expand()
    }
  }
  func openLauncher() {
    launcher?.close()
    let w = LauncherWindow(
      contentRect: NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1200, height: 800),
      styleMask: [.borderless], backing: .buffered, defer: false)
    w.title = L("全屏启动台")
    w.identifier = NSUserInterfaceItemIdentifier("CreatWall.Launcher")
    w.level = .floating
    w.isReleasedWhenClosed = false
    w.backgroundColor = .windowBackgroundColor
    w.contentView = NSHostingView(
      rootView: FullscreenLauncher(store: model.store, catalog: model.apps, close: { [weak w] in w?.close() }).appLanguage())

    launcher = w
    w.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }
  @objc func captureSelection(
    _ pasteboard: NSPasteboard, userData: String?,
    error: AutoreleasingUnsafeMutablePointer<NSString?>
  ) {
    guard let text = pasteboard.string(forType: .string), !text.isEmpty else { return }
    model.store.addNote(clip: true, text: text)
  }
  @objc func quit() { NSApp.terminate(nil) }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    false
  }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard model?.windowManagement.needsCleanup == true else { return .terminateNow }
    Task { @MainActor in
      do {
        try await model.windowManagement.stop()
        sender.reply(toApplicationShouldTerminate: true)
      } catch {
        // Keep the host available for recovery rather than abandoning parked windows.
        sender.reply(toApplicationShouldTerminate: false)
      }
    }
    return .terminateLater
  }
  func applicationWillTerminate(_ notification: Notification) {
    model.desktopTypography.shutdown()
    model.wallpapers.shutdown()
    if let hotKey { UnregisterEventHotKey(hotKey) }
    if let windowsHotKey { UnregisterEventHotKey(windowsHotKey) }
    if let hotKeyHandler { RemoveEventHandler(hotKeyHandler) }
    model.store.save()
    islands.forEach { $0.close() }
  }
}
