import AppKit
import SwiftUI

struct IslandQuickSettings: View {
  @ObservedObject var controller: IslandController
  @ObservedObject var store: Store
  var body: some View {
    Button(controller.pinned ? L("取消固定") : L("保持展开")) {
      controller.pinned.toggle()
      if controller.pinned { controller.expand() }
    }
    Divider()
    Menu(L("新建计时")) {
      ForEach([1, 3, 5, 10, 15, 25], id: \.self) { minutes in
        Button(L("{0} 分钟", minutes)) { controller.model.tools.addCountdown(seconds: Double(minutes) * 60) }
      }
      Button(L("自定时长…")) { controller.expand(); controller.toolSetup = .countdown }
      Button(L("秒表")) { controller.model.tools.toggleStopwatch() }
      Button(L("闹钟…")) { controller.expand(); controller.toolSetup = .alarm }
      Menu(L("保持唤醒")) {
        ForEach([30, 60, 120], id: \.self) { minutes in
          Button(L("{0} 分钟", minutes)) { controller.model.tools.keepAwake(minutes: minutes) }
        }
        Button(L("一直保持")) { controller.model.tools.keepAwake(minutes: nil) }
        Button(L("停止")) { controller.model.tools.endKeepAwake() }
      }
    }
    Menu(L("灵动岛展开模式")) {
      Picker(L("灵动岛展开模式"), selection: $store.data.settings.hoverExpand) {
        Text(L("点击展开")).tag(false)
        Text(L("鼠标悬浮展开")).tag(true)
      }.pickerStyle(.inline)
      Toggle(L("移出后自动收起"), isOn: $store.data.settings.autoCollapse)
    }
    Menu(L("灵动岛形态")) {
      Picker(L("灵动岛形态"), selection: Binding(get: { store.data.settings.islandForm ?? .attached },
        set: { store.data.settings.islandForm = $0 })) {
        ForEach(IslandForm.allCases) { Text($0.title).tag($0) }
      }.pickerStyle(.inline)
    }
    Menu(L("灵动岛外观")) {
      Picker(L("灵动岛外观"), selection: Binding(get: { store.data.settings.effectiveIslandBackground },
        set: { store.data.settings.setIslandBackground($0) })) {
        ForEach(IslandBackground.allCases) { Text($0.title).tag($0) }
      }.pickerStyle(.inline)
    }
    Toggle(L("在所有显示器上显示"), isOn: $store.data.settings.allScreens)
    Toggle(L("系统状态"), isOn: Binding(get: { store.data.settings.systemActivitiesEnabled ?? true },
      set: { store.data.settings.systemActivitiesEnabled = $0 }))
    Menu(L("前台应用联动")) {
      Toggle(L("开启"), isOn: Binding(get: { store.data.settings.frontmostAppIntegration ?? false },
        set: { store.data.settings.frontmostAppIntegration = $0 }))
      Picker(L("常驻时间"), selection: Binding(get: { store.data.settings.frontmostAppDuration ?? 1 },
        set: { store.data.settings.frontmostAppDuration = $0 })) {
        ForEach([0.5, 1, 1.5, 2, 2.5, 3], id: \.self) { duration in
          Text(String(format: L("%.2f 秒"), duration)).tag(duration)
        }
      }
    }
    Menu(L("选择语言")) {
      Button(L("跟随系统")) { Localization.preferences.select("") }
      ForEach(Localization.languages, id: \.self) { language in
        Button(Localization.languageNames[language] ?? language) { Localization.preferences.select(language) }
      }
    }
    Divider()
    Menu(L("打开系统应用")) {
      Button(L("日历")) { NativeApplications.open("com.apple.iCal", store: store) }
      Button(L("提醒事项")) { NativeApplications.open("com.apple.reminders", store: store) }
      Button(L("快捷指令")) { NativeApplications.open("com.apple.shortcuts", store: store) }
      Button(L("活动监视器")) { NativeApplications.open("com.apple.ActivityMonitor", store: store) }
    }
    Divider()
    Button(L("退出 CreatWall")) { NSApp.terminate(nil) }
  }
}

@MainActor enum NativeApplications {
  static func open(_ identifier: String, store: Store) {
    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) else {
      store.error = L("无法打开应用：{0}", identifier)
      return
    }
    NSWorkspace.shared.openApplication(at: url, configuration: .init()) { _, error in
      if let error { Task { @MainActor in store.error = error.localizedDescription } }
    }
  }
}

// A drag previews a local order. Only release commits it to the saved workspace.
enum IslandWidgetEditorLayout { static let controlsHeight: CGFloat = 32 }
struct WidgetOrderDraft {
  let original: [Widget]
  let source: Widget
  var translation: CGFloat = 0
  var order: [Widget]
  init(source: Widget, items: [Widget]) { self.source = source; original = items; order = items }
  mutating func update(_ translation: CGFloat, dateStyle: DateCardStyle) {
    self.translation = translation
    let layout = IslandStripLayout(widgets: original, viewportWidth: 0, dateStyle: dateStyle, edgeInset: 0)
    guard let index = original.firstIndex(of: source) else { return }
    let center = layout.frames[index].midX + translation
    let destination = zip(original, layout.frames).filter { $0.0 != source && $0.1.midX < center }.count
    order = original.filter { $0 != source }
    order.insert(source, at: destination)
  }
  func offset(dateStyle: DateCardStyle) -> CGFloat {
    let originalLayout = IslandStripLayout(widgets: original, viewportWidth: 0, dateStyle: dateStyle, edgeInset: 0)
    let draftLayout = IslandStripLayout(widgets: order, viewportWidth: 0, dateStyle: dateStyle, edgeInset: 0)
    guard let from = original.firstIndex(of: source), let to = order.firstIndex(of: source) else { return 0 }
    return translation + originalLayout.frames[from].midX - draftLayout.frames[to].midX
  }
}

struct IslandWidgetArrangement<Content: View>: View {
  let widget: Widget
  let index: Int
  let count: Int
  let move: (Int) -> Void
  let remove: () -> Void
  let dragChanged: (CGFloat) -> Void
  let dragEnded: () -> Void
  let dragCancelled: () -> Void
  @ViewBuilder var content: () -> Content
  @GestureState private var dragging = false
  var body: some View {
    VStack(spacing: 6) {
      content().frame(height: 112).disabled(true).allowsHitTesting(false).accessibilityHidden(true)
        .overlay(alignment: .topTrailing) {
          Button(action: remove) { Image(systemName: "minus").font(.system(size: 11, weight: .bold))
            .frame(width: 22, height: 22).background(Color(white: 0.3), in: Circle()) }
            .buttonStyle(.plain).offset(x: 4, y: -3)
            .accessibilityLabel(L("移除组件") + " · " + widget.title)
            .accessibilityIdentifier("island.remove.\(widget.rawValue)")
        }
      HStack(spacing: 10) {
        Button { move(-1) } label: { Image(systemName: "chevron.left") }
          .disabled(index == 0).accessibilityLabel(L("向左移动") + " · " + widget.title)
          .accessibilityIdentifier("island.moveLeft.\(widget.rawValue)")
        Button { move(1) } label: { Image(systemName: "chevron.right") }
          .disabled(index >= count - 1).accessibilityLabel(L("向右移动") + " · " + widget.title)
          .accessibilityIdentifier("island.moveRight.\(widget.rawValue)")
      }.buttonStyle(IslandControlStyle()).frame(height: 26)
    }.contentShape(Rectangle())
      .gesture(DragGesture(minimumDistance: 6, coordinateSpace: .named("islandWidgetStrip")).updating($dragging) { _, active, _ in active = true }
        .onChanged { dragChanged($0.translation.width) }.onEnded { _ in dragEnded() })
      .onChange(of: dragging) { _, active in
        if !active { DispatchQueue.main.async { dragCancelled() } }
      }
  }
}

struct IslandPhotoManager: View {
  @Environment(\.dismiss) private var dismiss
  @ObservedObject var store: Store
  var add: () -> Void
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        SymbolBadge(symbol: "photo.fill", color: Widget.photo.color)
        Text(L("照片")).font(.system(size: 14, weight: .semibold))
        Text(L("{0} 张", store.data.photos.count)).foregroundStyle(.secondary)
        Spacer()
        Button(L("完成")) { dismiss() }.keyboardShortcut(.cancelAction)
      }
      if store.data.photos.isEmpty {
        EmptyContent(icon: "photo", title: L("尚未添加照片"))
      } else {
        IslandPopoverScroll {
          VStack(spacing: 8) {
            ForEach(Array(store.data.photos.enumerated()), id: \.element.id) { index, photo in
              HStack(spacing: 8) {
                PhotoCard(photo: photo, tilted: false).frame(width: 46, height: 46).accessibilityHidden(true)
                Text(photo.name).font(.system(size: 11)).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 6) {
                  photoButton("arrow.up.to.line", L("设为首张"), photo: photo, disabled: index == 0) { store.movePhoto(photo.id, to: 0) }
                  photoButton("chevron.up", L("向上移动"), photo: photo, disabled: index == 0) { store.movePhoto(photo.id, to: index - 1) }
                  photoButton("chevron.down", L("向下移动"), photo: photo, disabled: index == store.data.photos.count - 1) { store.movePhoto(photo.id, to: index + 1) }
                  photoButton("xmark", L("移除照片引用"), photo: photo) { store.removePhoto(photo.id) }
                }
              }.padding(8).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
            }
          }
        }.frame(height: min(280, CGFloat(store.data.photos.count) * 70))
      }
      HStack { Spacer(); Button(L("添加照片"), systemImage: "plus", action: add).buttonStyle(PillButtonStyle(primary: true)) }
    }.padding(16).frame(width: 412).background(PhotoManagerWindowMarker())
  }
  private func photoButton(_ symbol: String, _ title: String, photo: PhotoItem, disabled: Bool = false,
                           action: @escaping () -> Void) -> some View {
    Button(action: action) { Image(systemName: symbol).frame(width: 22, height: 24) }
      .buttonStyle(.plain).disabled(disabled).help(title)
      .accessibilityLabel(title + " · " + photo.name)
  }
}
private struct PhotoManagerWindowMarker: NSViewRepresentable {
  final class Marker: NSView {
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); window?.identifier = .init("CreatWall.PhotoManager") }
  }
  func makeNSView(context: Context) -> NSView { Marker() }
  func updateNSView(_ view: NSView, context: Context) {}
}

struct IslandShortcutPicker: View {
  @Environment(\.dismiss) private var dismiss
  @ObservedObject var store: Store
  @ObservedObject var shortcuts: Shortcuts
  @State private var query = ""
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 10) {
        SymbolBadge(symbol: "bolt.fill", color: Style.color(.shortcuts))
        Text(L("快捷指令")).font(.system(size: 14, weight: .semibold))
        Spacer()
        Button { shortcuts.list() } label: { Image(systemName: "arrow.clockwise") }
          .buttonStyle(CircleButtonStyle()).disabled(shortcuts.busy).accessibilityLabel(L("刷新"))
        Button(L("完成")) { dismiss() }.keyboardShortcut(.cancelAction)
      }
      CapsuleSearch(title: L("搜索快捷指令"), text: $query, textColor: .white)
      AppScrollView {
        LazyVStack(spacing: 6) {
          ForEach(shortcuts.names.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }, id: \.self) { name in
            let selected = store.data.pinnedShortcuts.contains(name)
            Button {
              store.setPinnedShortcuts(selected ? store.data.pinnedShortcuts.filter { $0 != name }
                : store.data.pinnedShortcuts + [name])
            } label: {
              HStack(spacing: 10) {
                Image(systemName: "bolt.fill").foregroundStyle(Style.color(.shortcuts)).frame(width: 20)
                Text(name).font(.system(size: 12)).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: selected ? "checkmark.circle.fill" : "plus.circle")
                  .font(.system(size: 16)).foregroundStyle(selected ? Style.blue : .secondary)
              }.padding(10).frame(maxWidth: .infinity, minHeight: 42)
                .background(selected ? Style.blue.opacity(0.12) : Color.secondary.opacity(0.055), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(selected ? Style.blue.opacity(0.45) : .clear, lineWidth: 1))
            }.buttonStyle(.plain).disabled(!selected && store.data.pinnedShortcuts.count >= 2)
              .opacity(selected || store.data.pinnedShortcuts.count < 2 ? 1 : 0.38)
              .accessibilityAddTraits(selected ? .isSelected : [])
          }
        }.padding(1)
      }.frame(height: 220)
      if shortcuts.names.isEmpty { Text(L("没有读取到快捷指令")).font(.system(size: 11)).foregroundStyle(.secondary) }
      HStack(spacing: 8) {
        Text(L("已添加") + " · \(store.data.pinnedShortcuts.count)/2").font(.system(size: 11)).foregroundStyle(.secondary)
        Spacer()
        Button(L("打开系统快捷指令")) { NativeApplications.open("com.apple.shortcuts", store: store) }
      }
      if !shortcuts.message.isEmpty { Text(shortcuts.message).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
    }.padding(16).frame(width: 380).buttonStyle(PillButtonStyle()).preferredColorScheme(.dark)
      .onAppear { if shortcuts.names.isEmpty { shortcuts.list() } }
  }
}

struct SystemActivitySettings: View {
  @ObservedObject var store: Store
  @ObservedObject var files: FileActivities
  private var enabled: Bool { store.data.settings.systemActivitiesEnabled ?? true }
  var body: some View {
    GroupCard(L("系统活动")) {
      SettingToggle(title: L("显示系统状态"), icon: "waveform.path", color: Style.blue, isOn: Binding(
        get: { enabled }, set: { store.data.settings.systemActivitiesEnabled = $0 }))
      DottedDivider()
      SettingToggle(title: L("磁盘、打印与备份状态"), icon: "printer", isOn: Binding(
        get: { store.data.settings.extendedSystemActivities ?? false }, set: { store.data.settings.extendedSystemActivities = $0 }))
        .disabled(!enabled)
      DottedDivider()
      SettingToggle(title: L("蓝牙连接与电量"), icon: "wave.3.right", isOn: Binding(
        get: { store.data.settings.bluetoothActivitiesEnabled ?? false }, set: { store.data.settings.bluetoothActivitiesEnabled = $0 }))
        .disabled(!enabled)
      DottedDivider()
      SettingsRow(L("文件活动目录"), files.folders.isEmpty ? L("选择目录后显示其中的下载和系统文件操作进度。") : files.folders.map(\.lastPathComponent).joined(separator: "、"), icon: "folder", color: Style.color(.files)) {
        HStack(spacing: 6) {
          Button(L("选择目录")) { files.chooseFolders() }
          if !files.folders.isEmpty { Button(L("清除")) { files.clearFolders() } }
        }.buttonStyle(PillButtonStyle())
      }.disabled(!enabled)
    }
  }
}
