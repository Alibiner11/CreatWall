import AppBundle
import AppKit
import Combine
import SwiftUI

@MainActor final class WindowManagementFeature: ObservableObject {
  let manager: EmbeddedWindowManager
  @Published var error: String?
  @Published var tilingStatus: String?
  @Published var busy = false
  @Published var shortcutAvailable = true
  @Published var showAccessibilityPrompt = false
  var pendingPermissionEnable = false
  var updateShortcut: ((WindowSidebarShortcut) -> Bool)?
  private var subscription: AnyCancellable?
  private var messageSubscription: AnyCancellable?
  private let store: Store

  init(store: Store) {
    self.store = store
    #if DEBUG
      // Only the integration harness supplies this process scope. Normal usage manages all apps.
      let testPIDs = ProcessInfo.processInfo.environment["CREATWALL_WINDOW_TEST_PIDS"].map {
        Set($0.split(separator: ",").compactMap { Int32($0) })
      }
      manager = EmbeddedWindowManager(managedProcessIDs: testPIDs)
    #else
      manager = EmbeddedWindowManager()
    #endif
    subscription = manager.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
    messageSubscription = MessageModel.shared.$message.sink { [weak self] message in
      guard let self, let message else { return }
      self.error = [message.description, message.body].filter { !$0.isEmpty }.joined(separator: "\n")
    }
  }
  var running: Bool { manager.state == .running }
  var enabled: Bool { running && manager.isEnabled }
  var needsCleanup: Bool { manager.state != .stopped }
  var status: String {
    switch manager.state {
    case .stopped: L("未开启")
    case .starting: L("正在启动窗口管理…")
    case .running: manager.isEnabled ? (manager.isReadOnly ? L("只读诊断模式") : L("窗口管理已开启")) : L("未开启")
    case .stopping: L("正在恢复窗口…")
    case .recoveryRequired: L("仍有窗口需要恢复")
    }
  }
  // Current distribution is a free full version, with no subscription or trial expiry.
  static let unlimitedGrant = WindowManagementGrant(expiresAt: .distantFuture)
  func restoreIfEnabled() async {
    guard store.data.settings.windowManagementEnabled == true else { return }
    await startPreview(presentsInterface: false)
  }
  func reveal() {
    error = nil
    guard running else {
      present(EmbeddedWindowManagementError.notRunning, presentsInterface: false)
      return
    }
    do { try manager.showSidebar() } catch { present(error, presentsInterface: false) }
  }
  func tileCurrentWorkspace() async {
    guard !busy else { return }
    busy = true; error = nil; tilingStatus = nil
    defer { busy = false }
    do {
      let count = try await manager.tileCurrentWorkspace()
      tilingStatus = count == 0
        ? L("当前工作区没有可平铺的普通窗口。")
        : L("已平铺 {0} 个窗口。", count)
    } catch { present(error) }
  }
  func startPreview(presentsInterface: Bool = true) async {
      guard !busy else { return }
      guard AXIsProcessTrusted() else {
        present(EmbeddedWindowManagementError.accessibilityRequired, presentsInterface: presentsInterface)
        return
      }
      busy = true; error = nil; tilingStatus = nil
      defer { busy = false }
      do {
        if running {
          try await manager.setEnabled(true)
          store.data.settings.windowManagementEnabled = true
          return
        }
        // Free distribution still observes macOS Accessibility permission checks.
        try await manager.start(grant: Self.unlimitedGrant,
                                requestAccessibility: false)
        store.data.settings.windowManagementEnabled = true
      if presentsInterface { try manager.showSidebar() }
    } catch { present(error, presentsInterface: presentsInterface) }
  }
  func stop() async throws {
    busy = true; error = nil; tilingStatus = nil
    defer { busy = false }
    do { try await manager.stop() } catch { present(error); throw error }
  }
  func disable() async {
    do {
      try await stop()
      store.data.settings.windowManagementEnabled = false
    } catch { /* stop() presents the recovery error and preserves the preference. */ }
  }
  func recover() async {
    guard !busy else { return }
    busy = true; error = nil
    defer { busy = false }
    do { try await manager.recoverWindows() } catch { present(error) }
  }
  func restoreFromSettings() async {
    guard !busy else { return }
    switch manager.state {
    case .running: await disable()
    case .recoveryRequired: await recover()
    default: break
    }
  }
  func openAccessibility() {
    // Request only after the user chooses Settings, so a new installation is
    // listed in macOS Accessibility and Cancel remains side-effect free.
    _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
      NSWorkspace.shared.open(url)
    }
  }
  private func present(_ failure: Error, presentsInterface: Bool = true) {
    switch failure as? EmbeddedWindowManagementError {
    case .accessibilityRequired:
      if presentsInterface { showAccessibilityPrompt = true }
      error = L("请在系统设置的辅助功能中允许 CreatWall，然后重试。")
    case .accessRequired:
      error = L("窗口管理使用权限已到期，请重新获取有效授权。")
    case .recoveryRequired:
      error = L("部分窗口尚未恢复。请保留应用运行，点击恢复窗口重试。")
    case .transitionInProgress:
      error = L("正在处理窗口，请稍后重试。")
    case .anotherInstanceIsRunning:
      error = L("窗口管理已经在运行。")
    case .notRunning:
      error = L("请先开启窗口管理。")
    case nil:
      error = failure.localizedDescription
    }
  }
}

struct WindowManagementPane: View {
  @ObservedObject var feature: WindowManagementFeature
  @ObservedObject var store: Store
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      GroupCard(L("桌面窗口管理")) {
        SettingsRow(L("启用窗口管理"), feature.status, icon: "sidebar.left", color: .blue) {
          if feature.busy { ProgressView().controlSize(.small) }
          Toggle(L("启用窗口管理"), isOn: Binding(
            get: { feature.enabled || feature.manager.state == .starting },
            set: { enabled in
              Task { if enabled { await feature.startPreview() } else { await feature.disable() } }
            }))
            .labelsHidden().toggleStyle(.switch).controlSize(.small)
            .disabled(feature.busy || feature.manager.state == .recoveryRequired)
            .accessibilityIdentifier("windows.enabled")
        }
        DottedDivider(inset: 0)
        SettingsRow(L("平铺当前工作区"), feature.tilingStatus ?? L("将当前工作区的普通窗口排列为平铺布局。"), icon: "rectangle.split.2x1", color: .blue) {
          Button(L("立即平铺")) { Task { await feature.tileCurrentWorkspace() } }
            .disabled(!feature.enabled || feature.busy)
            .accessibilityIdentifier("windows.tileWorkspace")
        }
        if feature.running || feature.manager.state == .recoveryRequired {
          DottedDivider(inset: 0)
          SettingsRow(L("恢复窗口"), icon: "arrow.counterclockwise") {
            Button(feature.running ? L("停用并恢复窗口") : L("恢复窗口")) {
              Task { await feature.restoreFromSettings() }
            }
              .disabled(feature.busy)
              .accessibilityIdentifier("windows.restore")
          }
        }
        DottedDivider(inset: 0)
        SettingsRow(L("侧栏快捷键"), L("点击录入快捷键。"), icon: "keyboard", color: .gray) {
          ShortcutRecorderView(
            shortcut: Binding(get: { (store.data.settings.windowSidebarShortcut ?? .standard).value }, set: { _ in }),
            onChange: { value in
              let shortcut = WindowSidebarShortcut(value)
              guard !shortcut.conflictsWithIsland else {
                feature.error = L("此快捷键用于展开灵动岛，请选择其他组合。")
                return
              }
              guard feature.updateShortcut?(shortcut) == true else {
                feature.error = L("此快捷键已被占用，请重新设置。")
                return
              }
              feature.error = nil
              store.data.settings.windowSidebarShortcut = shortcut
            },
            style: .flat
          ).frame(width: 140, height: 28)
            .background(.gray.opacity(0.08), in: Capsule()).accessibilityIdentifier("windows.shortcut")
        }
      }
      VStack(alignment: .leading, spacing: 8) {
        Text(L("将鼠标移到屏幕左侧唤醒侧栏，也可使用上方设置的快捷键。"))
        Text(L("点击切换窗口，拖动窗口调整分组；右键可重命名或删除分组。默认保留窗口布局。"))
        Text(L("开启后保留现有窗口布局；关闭时停用侧栏并恢复窗口。"))
        Text(L("免费完整版：所有功能已解锁，无需订阅，无使用时限。"))
      }.font(.system(size: 12)).foregroundStyle(.secondary).padding(.horizontal, 4)
      if !feature.shortcutAvailable {
        Text(L("快捷键注册失败，请通过菜单或此页面打开侧栏。")).foregroundStyle(.orange)
      }
      if let error = feature.error {
        Text(error).foregroundStyle(.red).textSelection(.enabled).accessibilityIdentifier("windows.error")
      }
      WindowManagementSettings()
    }
    .alert(L("需要辅助功能权限"), isPresented: $feature.showAccessibilityPrompt) {
      Button(L("前往设置")) {
        feature.pendingPermissionEnable = true
        feature.openAccessibility()
      }
      Button(L("取消"), role: .cancel) { feature.pendingPermissionEnable = false }
    } message: {
      Text(L("允许 CreatWall 读取和操作窗口后，才能启用桌面窗口管理。"))
    }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
      guard feature.pendingPermissionEnable, AXIsProcessTrusted() else { return }
      feature.pendingPermissionEnable = false
      Task { await feature.startPreview() }
    }
  }
}
