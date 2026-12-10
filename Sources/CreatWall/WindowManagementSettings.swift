import AppBundle
import SwiftUI
import UniformTypeIdentifiers

struct WindowManagementSettings: View {
  @StateObject private var settings = WinMuxHostPreferences()
  @State private var sheet: Editor?
  enum Editor: String, Identifiable { case shortcuts, configuration; var id: Self { self } }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      GroupCard(L("窗口行为")) {
        boolean(.forceTiling, "强制平铺", "开启后排列已有普通窗口并持续保持平铺。关闭后可自由拖动、缩放；立即平铺仅排列一次。", "rectangle.split.2x1.fill")
        DottedDivider(inset: 0)
        boolean(.autoTile, "自动平铺新窗口", "决定新窗口是否加入平铺布局；仅在开启强制平铺时持续约束尺寸。", "rectangle.split.2x2")
          .disabled(settings.bool(.forceTiling))
        DottedDivider(inset: 0)
        SettingsRow(L("拖拽布局触发方式"), L("拖动窗口时，按住所选键显示分割与交换区域。"), icon: "cursorarrow.motionlines") {
          ChoiceMenu(title: L("拖拽布局触发方式"), selection: Binding(
            get: { settings.windowDragLayoutTrigger },
            set: { value in Task { await settings.setWindowDragLayoutTrigger(value) } }),
            options: [("option", "⌥ Option"), ("control", "⌃ Control"), ("shift", "⇧ Shift"), ("command", "⌘ Command"), ("direct", L("直接拖动"))])
            .frame(width: 150).accessibilityIdentifier("windows.dragLayoutTrigger")
        }
        DottedDivider(inset: 0)
        boolean(.shake, "摇动切换平铺", "拖住标题栏摇动，在浮动与平铺之间切换。", "hand.draw")
        SettingsRow(L("默认方向"), icon: "arrow.left.and.right") {
          ChoiceMenu(title: L("默认方向"), selection: Binding(
            get: { settings.orientation }, set: { value in Task { await settings.setOrientation(value) } }),
            options: [("auto", L("自动")), ("horizontal", L("水平")), ("vertical", L("垂直"))])
            .frame(width: 150).accessibilityIdentifier("windows.defaultOrientation")
        }
      }
      GroupCard(L("侧栏与布局")) {
        boolean(.autoHide, "侧栏自动隐藏", "鼠标移到屏幕边缘时展开。", "sidebar.left")
        boolean(.expanded, "侧栏保持展开", "为展开的侧栏保留窗口布局空间。", "sidebar.leading")
        DottedDivider(inset: 0)
        number(.width, "侧栏展开宽度")
        number(.collapsedWidth, "侧栏收起宽度")
        DottedDivider(inset: 0)
        number(.innerHorizontal, "窗口水平间距")
        number(.innerVertical, "窗口垂直间距")
        number(.outerLeft, "屏幕左侧间距")
        number(.outerRight, "屏幕右侧间距")
        number(.outerTop, "屏幕顶部间距")
        number(.outerBottom, "屏幕底部间距")
      }
      GroupCard(L("快捷键与配置")) {
        SettingsRow(L("窗口操作快捷键"), L("设置聚焦、移动和平铺快捷键。"), icon: "keyboard") {
          Button(L("设置")) { settings.load(); sheet = .shortcuts }
            .accessibilityIdentifier("windows.shortcuts.open")
        }
        DottedDivider(inset: 0)
        SettingsRow(L("高级配置"), L("编辑自动化、按键模式、显示器与外观等原生配置。"), icon: "doc.text") {
          Button(L("编辑")) { settings.load(); sheet = .configuration }
            .accessibilityIdentifier("windows.configuration.open")
        }
      }
      if let error = settings.error {
        Text(L(error)).font(.system(size: 12)).foregroundStyle(.red).textSelection(.enabled)
          .accessibilityIdentifier("windows.preferences.error")
      }
    }
    .disabled(settings.busy)
    .sheet(item: $sheet) { editor in
      WindowManagementEditor(settings: settings, editor: editor)
    }
  }

  private func boolean(_ option: WinMuxBooleanPreference, _ title: String, _ detail: String, _ icon: String) -> some View {
    SettingsRow(L(title), L(detail), icon: icon, color: .blue) {
      Toggle(L(title), isOn: Binding(get: { settings.bool(option) }, set: { value in Task { await settings.set(option, to: value) } }))
        .labelsHidden().toggleStyle(.switch).controlSize(.small)
        .accessibilityIdentifier("windows.preference.\(option.rawValue)")
    }
  }

  private func number(_ option: WinMuxNumberPreference, _ title: String) -> some View {
    SettingsRow(L(title), icon: "arrow.left.and.right") {
      HStack(spacing: 0) {
        numberButton(option, title: title, delta: -1)
        Rectangle().fill(.primary.opacity(0.08)).frame(width: 1, height: 12)
        Text("\(Localization.argument(settings.number(option))) pt").monospacedDigit()
          .frame(maxWidth: .infinity)
        Rectangle().fill(.primary.opacity(0.08)).frame(width: 1, height: 12)
        numberButton(option, title: title, delta: 1)
      }.frame(width: 150, height: 28)
        .background(.gray.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .contain).accessibilityLabel(L(title))
        .accessibilityValue("\(Localization.argument(settings.number(option))) pt")
        .accessibilityIdentifier("windows.preference.\(option.rawValue)")
    }
  }

  private func numberButton(_ option: WinMuxNumberPreference, title: String, delta: Int) -> some View {
    Button {
      Task { await settings.set(option, to: settings.number(option) + delta) }
    } label: {
      Image(systemName: delta < 0 ? "minus" : "plus")
        .font(.system(size: 10, weight: .semibold))
        .frame(width: 30, height: 28).contentShape(Rectangle())
    }.buttonStyle(.plain)
      .disabled(!option.range.contains(settings.number(option) + delta))
      .accessibilityLabel(L(title) + (delta < 0 ? " −" : " +"))
      .accessibilityIdentifier("windows.preference.\(option.rawValue).\(delta < 0 ? "decrease" : "increase")")
  }
}

private struct WindowManagementEditor: View {
  @ObservedObject var settings: WinMuxHostPreferences
  let editor: WindowManagementSettings.Editor
  @Environment(\.dismiss) private var dismiss
  @State private var draft = ""
  @State private var validated = false

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 12) {
        BadgeIcon(page: .windows, size: 40)
        VStack(alignment: .leading, spacing: 3) {
          Text(L(editor == .shortcuts ? "窗口操作快捷键" : "高级配置")).font(.system(size: 18, weight: .bold))
          Text(L(editor == .shortcuts ? "点击录入快捷键。" : "保存前校验完整配置；无效配置不会覆盖现有设置。"))
            .font(.system(size: 12)).foregroundStyle(.secondary)
        }
      }.padding(20)
      AppScrollView {
        VStack(alignment: .leading, spacing: 16) {
          if editor == .shortcuts {
            GroupCard("") {
              ForEach(settings.shortcuts) { action in
                SettingsRow(shortcutTitle(action), shortcutDetail(action), icon: "keyboard") {
                  ShortcutRecorderView(shortcut: Binding(get: { settings.shortcut(action) }, set: { _ in }), onChange: { shortcut in
                    Task { await settings.setShortcut(shortcut, for: action) }
                  }, style: .flat).frame(width: 140, height: 28)
                    .background(.gray.opacity(0.08), in: Capsule())
                    .accessibilityIdentifier("windows.actionShortcut.\(action.id)")
                }
                if action.id != settings.shortcuts.last?.id { DottedDivider(inset: 0) }
              }
            }
          } else {
            AppTextEditor(text: $draft).font(.system(size: 12, design: .monospaced))
              .frame(minHeight: 340).padding(10)
              .background(.white, in: RoundedRectangle(cornerRadius: 10))
              .accessibilityIdentifier("windows.configuration.text")
            HStack {
              Menu(L("导入配置…")) {
                Button(L("WinMux 配置…")) { importConfiguration(aerospace: false) }
                Button(L("AeroSpace 配置…")) { importConfiguration(aerospace: true) }
              }.accessibilityIdentifier("windows.configuration.import")
              Button(L("重新载入")) { settings.load(); draft = settings.text; validated = false }
              Button(L("校验配置")) { validated = settings.validate(draft) }
              if validated { Text(L("配置有效")).foregroundStyle(.secondary) }
            }
          }
          if let error = settings.error {
            Text(L(error)).font(.system(size: 12)).foregroundStyle(.red).textSelection(.enabled)
              .accessibilityIdentifier("windows.editor.error")
          }
        }.padding(.horizontal, 20).padding(.bottom, 12)
      }
      HStack {
        Button(L(editor == .shortcuts ? "完成" : "取消")) { dismiss() }.keyboardShortcut(.cancelAction)
        Spacer()
        if editor == .configuration {
          Button(L("保存")) {
            Task { if await settings.save(draft) { dismiss() } }
          }.buttonStyle(PillButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
            .accessibilityIdentifier("windows.configuration.save")
        }
      }.padding(20)
    }
    .background(Color(white: 0.985), in: RoundedRectangle(cornerRadius: 20)).padding(10)
    .frame(width: 640, height: min(680, (NSScreen.main?.visibleFrame.height ?? 800) - 100))
    .background(Style.card).font(.system(size: 13)).buttonStyle(PillButtonStyle()).appLanguage()
    .disabled(settings.busy)
    .onAppear { draft = settings.text }
    .onChange(of: draft) { _, _ in validated = false }
  }

  private func shortcutTitle(_ action: WinMuxHostShortcut) -> String {
    let titles = [
      "focus-next": "切换聚焦窗口", "move-next": "移动窗口", "join-auto": "自动合并布局",
      "toggle-floating": "切换浮动与平铺", "fullscreen": "切换窗口全屏", "tiles": "平铺窗口",
      "horizontal": "水平布局", "vertical": "垂直布局", "balance": "均分窗口大小",
      "grow": "增大窗口", "shrink": "缩小窗口", "minimize": "最小化窗口", "native-fullscreen": "macOS 全屏",
      "palette": "搜索窗口",
    ]
    if let title = titles[action.id] { return L(title) }
    return action.title
  }

  private func shortcutDetail(_ action: WinMuxHostShortcut) -> String {
    switch action.id {
    case "focus-next": L("按屏幕位置依次聚焦，最后一个回到第一个。")
    case "move-next": L("与顺序中的下一个窗口交换位置，保持当前窗口的焦点。")
    case "join-auto": L("选择邻近窗口，与当前窗口组成共享分割布局。")
    default: ""
    }
  }

  private func importConfiguration(aerospace: Bool) {
    let editorWindow = NSApp.keyWindow
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    panel.showsHiddenFiles = true
    panel.allowedContentTypes = [UTType(filenameExtension: "toml") ?? .plainText]
    panel.begin { result in
      defer {
        DispatchQueue.main.async {
          if NSApp.isActive, editorWindow?.isVisible == true {
            editorWindow?.makeKeyAndOrderFront(nil)
          }
        }
      }
      guard result == .OK, let url = panel.url else { return }
      if let candidate = settings.importCandidate(from: url, aerospace: aerospace) {
        draft = candidate
        validated = settings.error == nil
      }
    }
  }
}
