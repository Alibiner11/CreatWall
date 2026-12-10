import AppKit
import ServiceManagement
import SwiftUI

struct Workspace: View {
  @ObservedObject var store: Store
  let model: AppModel
  @State private var search = ""
  @State private var history: [Page] = []
  @State private var forward: [Page] = []
  func navigate(_ page: Page) {
    guard page != store.page else { return }
    history.append(store.page); forward.removeAll(); store.page = page
  }
  var body: some View {
    HStack(spacing: 0) {
        VStack(alignment: .leading, spacing: 10) {
          CapsuleSearch(title: L("搜索"), text: $search).padding(.top, 43)
          AppScrollView(showsIndicators: false) {
            VStack(spacing: 3) {
              ForEach(Page.allCases.filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) }) { p in
                Button { navigate(p) } label: {
                  HStack(spacing: 8) {
                    BadgeIcon(page: p, size: 20)
                    Text(p.title).font(.system(size: 12, weight: store.page == p ? .semibold : .regular))
                      .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                  }.padding(.horizontal, 7).padding(.vertical, 4)
                    .background(store.page == p ? Color.gray.opacity(0.17) : .clear, in: RoundedRectangle(cornerRadius: 8)).modifier(HoverSurface(radius: 8))
                }.buttonStyle(.plain).accessibilityIdentifier("workspace.nav.\(p.rawValue)")
                  .padding(.top, p == .todos || p == .notifications || p == .settings ? 10 : 0)
              }
            }
          }
          HStack(spacing: 7) {
            AppBrandIcon(size: 32)
            VStack(alignment: .leading, spacing: 2) {
              Text("CreatWall").font(.system(size: 11, weight: .semibold))
              Text("v\(AppBrand.version)").font(.system(size: 10)).foregroundStyle(.secondary)
            }
          }.padding(.horizontal, 5).padding(.bottom, 15)
        }.padding(.horizontal, 10).frame(width: Style.sidebarWidth)
          .background(Color(nsColor: .windowBackgroundColor).opacity(0.65))
      VStack(spacing: 0) {
        HStack(spacing: 12) {
          HStack(spacing: 0) {
            Button {
              if let p = history.popLast() { forward.append(store.page); store.page = p }
            } label: { Image(systemName: "chevron.backward").frame(width: 30, height: 30) }.disabled(history.isEmpty).help(L("返回工作台"))
            verticalRule
            Button {
              if let p = forward.popLast() { history.append(store.page); store.page = p }
            } label: { Image(systemName: "chevron.forward").frame(width: 30, height: 30) }.disabled(forward.isEmpty)
          }.buttonStyle(.plain).font(.system(size: 11, weight: .medium))
            .frame(height: 30).background(.gray.opacity(0.065), in: Capsule())
          HStack(spacing: 7) {
            BadgeIcon(page: store.page, size: 22)
            Text(store.page.title).font(.system(size: 18, weight: .bold)).lineLimit(1)
          }.layoutPriority(1)
          Spacer(minLength: 8)
          if store.page == .launcher {
            Button { model.showFullscreen?() } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
              .buttonStyle(CircleButtonStyle()).help(L("全屏启动台"))
          }
        }.padding(.horizontal, 17).frame(height: 76)
        Group {
          if store.page == .todos || store.page == .notes {
            content.padding(.horizontal, 17).padding(.bottom, 18)
          } else if store.page == .launcher {
            content.frame(maxWidth: 1040).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
              .padding(.horizontal, 17).padding(.top, 3).padding(.bottom, 28)
          } else {
            AppScrollView {
              content.frame(maxWidth: 1040).frame(maxWidth: .infinity, alignment: .topLeading)
                .padding(.horizontal, 17).padding(.top, 3).padding(.bottom, 28)
            }
          }
        }.id(store.page).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      }.background(Color.white).clipped()
    }.ignoresSafeArea(.container, edges: .top).frame(minWidth: 840, minHeight: 640)
      .preferredColorScheme(.light).tint(Style.blue).font(.system(size: 13))
      .buttonStyle(PillButtonStyle()).toggleStyle(.switch).controlSize(.regular)
      .alert(L("本地数据错误"), isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
        Button(L("知道了")) { store.error = nil }
      } message: { Text(store.error ?? "") }
  }
  var verticalRule: some View {
    Rectangle().fill(.gray.opacity(0.18)).frame(width: 0.5, height: 10).padding(.horizontal, 1)
  }
  @ViewBuilder var content: some View {
    switch store.page {
    case .home: HomePane(store: store, model: model)
    case .launcher: LauncherPane(store: store, catalog: model.apps)
    case .files: FilesPane(store: store)
    case .notes: NotesPane(store: store)
    case .translate: TranslationPane()
    case .todos: TodoPane(store: store, sync: model.sync)
    case .focus: FocusPane(store: store, clock: model.focus)
    case .weather: WeatherPane(weather: model.weather, store: store)
    case .system: SystemPane(metrics: model.metrics, store: store)
    case .shortcuts: ShortcutsPane(store: store, shortcuts: model.shortcuts)
    case .notifications: NotificationPane(store: store, alerts: model.alerts)
    case .windows: WindowManagementPane(feature: model.windowManagement, store: store)
    case .settings: GeneralPane(store: store)
    }
  }
}

struct IslandPreview: View {
  @ObservedObject var store: Store
  let model: AppModel
  var expanded = true
  var width: CGFloat? = nil
  var compactSide: Binding<CompactSide>? = nil
  var body: some View {
    GeometryReader { g in
      let islandWidth = width ?? CGFloat(store.data.settings.width)
      let geometry = IslandGeometry(form: store.data.settings.islandForm ?? .attached)
      let strip = IslandStripLayout(widgets: store.data.settings.widgets, viewportWidth: islandWidth,
                                   dateStyle: store.data.settings.dateCardStyle ?? .flip,
                                   edgeInset: store.data.settings.islandForm == .floating ? 16 : IslandStripLayout.inset)
      let previewHeight = geometry.expandedHeight(forTab: 0, stripHeight: strip.contentHeight)
      let scale = expanded
        ? min(1, max(0.1, min((g.size.width - 28) / islandWidth, (g.size.height - 56) / previewHeight)))
        : min(1.6, max(0.1, (g.size.width - 70) / geometry.compactWidth))
      ZStack(alignment: .top) {
        LinearGradient(colors: [Color(red: 0.69, green: 0.77, blue: 0.85), Color(red: 0.25, green: 0.33, blue: 0.44)], startPoint: .topLeading, endPoint: .bottomTrailing)
        HStack(spacing: 5) {
          ForEach(0..<35) { i in
            Capsule().fill(LinearGradient(colors: [.white.opacity(i % 3 == 0 ? 0.5 : 0.1), .clear], startPoint: .top, endPoint: .bottom))
              .frame(width: CGFloat(5 + i % 4 * 3)).offset(y: CGFloat(i % 7 * 5))
          }
        }.blur(radius: 2).padding(.top, 20)
        IslandBody(store: store, metrics: model.metrics, model: model, expanded: expanded, expandedLayoutWidth: islandWidth, preview: true, expand: {}, collapse: {})
          .frame(width: expanded ? islandWidth : geometry.compactWidth, height: expanded ? previewHeight : geometry.compactHeight, alignment: .top)
          .allowsHitTesting(false).accessibilityHidden(true)
          .overlay {
            if !expanded, let compactSide {
              HStack(spacing: 0) {
                ForEach(CompactSide.allCases) { side in
                  Button { compactSide.wrappedValue = side } label: { Color.clear.contentShape(Rectangle()) }
                    .buttonStyle(.plain).accessibilityLabel(side.title)
                    .accessibilityIdentifier("compact.preview.\(side.rawValue)")
                }
              }
            }
          }
          .scaleEffect(scale, anchor: .top).frame(width: g.size.width, height: max(0, g.size.height - 56), alignment: .top)
          .padding(.top, 9)
          .animation(.easeOut(duration: 0.32), value: store.data.settings.islandForm)
        if !expanded, let compactSide {
          let selection = store.data.settings.compactItems ?? CompactSelection()
          Text(compactSide.wrappedValue.title + " · " + (selection[compactSide.wrappedValue]?.title ?? L("无")))
            .font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.9))
            .padding(.top, geometry.compactHeight * scale + 20)
        }
      }.clipShape(RoundedRectangle(cornerRadius: 16))
    }
  }
}
struct HomePane: View {
  @ObservedObject var store: Store
  let model: AppModel
  @State private var previewExpanded = true
  @State private var widthDraft: Double?
  @State private var compactSide: CompactSide = .left
  var body: some View {
    VStack(alignment: .leading, spacing: 24) {
      IslandPreview(store: store, model: model, expanded: previewExpanded, width: widthDraft.map { CGFloat($0) }, compactSide: $compactSide).aspectRatio(3.4, contentMode: .fit)
        .overlay(alignment: .bottom) {
          HStack(spacing: 2) {
            ForEach([false, true], id: \.self) { expanded in
              Button { previewExpanded = expanded } label: {
                Text(expanded ? L("展开态") : L("紧凑态")).font(.system(size: 11, weight: .medium))
                  .padding(.horizontal, 16).frame(height: 25)
                  .foregroundStyle(previewExpanded == expanded ? Color.primary : Color.white.opacity(0.8))
                  .background(previewExpanded == expanded ? Color.white : .clear, in: Capsule())
              }.buttonStyle(.plain).accessibilityIdentifier(expanded ? "home.preview.expanded" : "home.preview.compact")
            }
          }.padding(3).background(.black.opacity(0.16), in: Capsule()).padding(.bottom, 8)
        }
      if !previewExpanded {
        CompactItemsEditor(store: store, model: model, side: $compactSide)
      } else {
      VStack(alignment: .leading, spacing: 10) {
        Text(L("展开态组件 · 拖动排序")).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).padding(.leading, 5)
        HStack(alignment: .top, spacing: 0) {
          widgetGroup(store.data.settings.widgets, included: true).padding(20)
          widgetGroup(Widget.allCases.filter { !store.data.settings.widgets.contains($0) }, included: false).padding(20)
        }.background(Style.card, in: RoundedRectangle(cornerRadius: 16))
          .overlay {
            Rectangle().fill(Style.line.opacity(0.25)).frame(width: 0.7).padding(.vertical, 20).allowsHitTesting(false)
          }
      }
      }
      GroupCard(L("外形与显示")) {
        SettingsRow(L("灵动岛形态"), icon: "capsule") {
          PillSegment(title: L("灵动岛形态"), selection: Binding(
            get: { store.data.settings.islandForm ?? .attached }, set: { store.data.settings.islandForm = $0 }),
            options: IslandForm.allCases.map { ($0, $0.title) }).frame(width: 230)
        }
        DottedDivider()
        SettingsRow(L("灵动岛外观"), icon: "circle.lefthalf.filled") {
          ChoiceMenu(title: L("灵动岛外观"), selection: Binding(
            get: { store.data.settings.effectiveIslandBackground }, set: { store.data.settings.setIslandBackground($0) }),
            options: IslandBackground.allCases.map { ($0, $0.title) }).frame(width: 150)
        }
        DottedDivider()
        SettingsRow(L("展开宽度"), icon: "arrow.left.and.right") {
          SettingsSlider(value: $store.data.settings.width, range: 600...1100, step: 1, label: L("展开宽度"), readout: { "\(Int($0)) pt" }, onPreview: { width in
            widthDraft = width
            model.previewIslandWidth?(width)
          }).frame(width: 170)
        }
        DottedDivider()
        SettingToggle(title: L("在所有显示器上显示"), icon: "display.2", isOn: $store.data.settings.allScreens)
        DottedDivider()
        SettingsRow(L("水平位置"), icon: "align.horizontal.center") {
          Text(L("自动居中")).foregroundStyle(.secondary)
        }
      }
      SystemActivitySettings(store: store, files: model.activities.files)
      GroupCard(L("展开与动画")) {
        SettingToggle(title: L("鼠标悬停展开"), icon: "cursorarrow", isOn: $store.data.settings.hoverExpand)
        DottedDivider()
        SettingsRow(L("悬停触发延迟"), icon: "clock") {
          SettingsSlider(value: $store.data.settings.hoverDelay, range: 0.1...1, step: 0.05,
                         label: L("悬停触发延迟"), readout: { String(format: L("%.2f 秒"), $0) }).frame(width: 170)
        }.disabled(!store.data.settings.hoverExpand)
        DottedDivider()
        SettingToggle(title: L("移出后自动收起"), icon: "rectangle.compress.vertical", isOn: $store.data.settings.autoCollapse)
      }
      Text(L("Control + Option + 2 展开或收起；编辑内容自动保存，文件选择、拖放及预览期间保持展开。"))
        .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 5)
    }
  }
  func widgetGroup(_ widgets: [Widget], included: Bool) -> some View {
    VStack(alignment: .leading, spacing: 11) {
      HStack(spacing: 5) {
        Text(included ? L("已添加") : L("添加"))
        Text("\(widgets.count)").monospacedDigit()
      }.font(.system(size: 11)).foregroundStyle(.secondary)
      ChipLayout(spacing: 7) {
        ForEach(widgets) { w in
          Button {
            if included { store.data.settings.widgets.removeAll { $0 == w } }
            else { store.data.settings.widgets.append(w) }
          } label: {
            HStack(spacing: 5) {
              SymbolBadge(symbol: w.icon, color: w.color, size: 18)
              Text(w.title).font(.system(size: 12)).lineLimit(1)
              Image(systemName: included ? "minus.circle" : "plus.circle")
                .font(.system(size: 12)).foregroundStyle(.tertiary).frame(width: 14, height: 14)
            }.padding(.horizontal, 8).padding(.vertical, 5).background(.white, in: Capsule())
              .shadow(color: .black.opacity(0.06), radius: 2, y: 1)
          }.buttonStyle(.plain).draggable(w.id).dropDestination(for: String.self) { values, _ in
            guard included, let v = values.first, let from = Widget(rawValue: v), from != w else { return false }
            store.data.settings.widgets.removeAll { $0 == from }
            let index = store.data.settings.widgets.firstIndex(of: w) ?? store.data.settings.widgets.count
            store.data.settings.widgets.insert(from, at: index)
            return true
          }
        }
      }
    }.frame(maxWidth: .infinity, minHeight: 125, alignment: .topLeading)
  }
}
struct SystemPane: View {
  @ObservedObject var metrics: Metrics
  @ObservedObject var store: Store
  var body: some View {
    VStack(spacing: 24) {
      GroupCard(L("组件样式")) {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: Widget.system.islandWidth + 24), spacing: 12)], spacing: 12) {
          ForEach(SystemCardStyle.allCases) { style in
            let selected = (store.data.settings.systemCardStyle ?? .bars) == style
            Button { store.data.settings.systemCardStyle = style } label: {
              VStack(spacing: 10) {
                SystemWidget(metrics: metrics, style: style).foregroundStyle(.white)
                  .background(Color(white: 0.035), in: RoundedRectangle(cornerRadius: 12))
                  .environment(\.colorScheme, .dark).accessibilityHidden(true)
                Label(style.title, systemImage: selected ? "checkmark.circle.fill" : "circle")
                  .font(.system(size: 12, weight: .medium)).foregroundStyle(selected ? Style.blue : .primary)
              }.padding(12).frame(maxWidth: .infinity)
                .background(.white.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected ? Style.blue : Style.line, lineWidth: selected ? 1.5 : 0.7))
                .contentShape(RoundedRectangle(cornerRadius: 12))
            }.buttonStyle(.plain).accessibilityLabel(style.title)
              .accessibilityIdentifier("systemCard.style.\(style.rawValue)")
              .accessibilityAddTraits(selected ? .isSelected : [])
          }
        }
      }
      GroupCard(L("系统信息")) {
        SettingsRow(L("可用存储"), icon: "internaldrive", color: .orange) { Text(String(format: "%.1f GB", metrics.freeGB)).monospacedDigit() }
        DottedDivider()
        SettingsRow(L("电池"), icon: "battery.100", color: .green) {
          Text(metrics.battery.map { "\($0)% · \(metrics.charging ? L("充电中") : L("使用电池"))" } ?? L("连接电源 / 无电池"))
        }
        DottedDivider()
        SettingsRow(L("上传速率"), icon: "arrow.up", color: .green) { Text(Metrics.rate(metrics.upload)).monospacedDigit() }
        DottedDivider()
        SettingsRow(L("下载速率"), icon: "arrow.down", color: .blue) { Text(Metrics.rate(metrics.download)).monospacedDigit() }
      }
      Text(L("每秒采样，首次采样后显示 CPU 与网络变化。内存为活动、压缩与驻留页占物理内存的比例。"))
        .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
  }
}
struct NotificationPane: View {
  @ObservedObject var store: Store
  @ObservedObject var alerts: Alerts
  var body: some View {
    VStack(spacing: 24) {
      GroupCard(L("系统通知权限")) {
        SettingsRow(L("系统通知权限"), alerts.status, icon: "bell.badge", color: Style.color(.notifications)) {
          Button(L("允许通知")) { alerts.authorize() }
        }
      }
      GroupCard(L("日常关怀")) {
        SettingToggle(title: L("喝水与久坐提醒"), icon: "drop.fill", color: .cyan, isOn: $store.data.settings.healthEnabled)
        DottedDivider()
        SettingsRow(L("每 {0} 分钟提醒", store.data.settings.healthInterval), icon: "clock", color: .cyan) {
          Stepper("", value: $store.data.settings.healthInterval, in: 15...180, step: 5).labelsHidden()
        }.disabled(!store.data.settings.healthEnabled)
      }
      GroupCard(L("设备状态")) {
        SettingToggle(title: L("低电量提醒"), icon: "battery.25", color: .green, isOn: $store.data.settings.batteryAlert)
        DottedDivider()
        SettingsRow(L("电量低于 {0}%", store.data.settings.lowBattery), icon: "battery.25", color: .green) {
          Stepper("", value: $store.data.settings.lowBattery, in: 5...50, step: 5).labelsHidden()
        }.disabled(!store.data.settings.batteryAlert)
        DottedDivider()
        SettingToggle(title: L("存储不足提醒"), icon: "internaldrive", color: .orange, isOn: $store.data.settings.diskAlert)
        DottedDivider()
        SettingsRow(L("可用空间少于 {0} GB", store.data.settings.diskThreshold), icon: "internaldrive", color: .orange) {
          Stepper("", value: $store.data.settings.diskThreshold, in: 5...100, step: 5).labelsHidden()
        }.disabled(!store.data.settings.diskAlert)
      }
      GroupCard(L("天气提醒")) {
        SettingToggle(title: L("降水与雷雨提醒"), detail: L("使用天气页最近一次获取的数据；请定期刷新天气。"), icon: "cloud.rain.fill", color: .blue, isOn: $store.data.settings.weatherAlert)
      }
      GroupCard(L("免打扰")) {
        SettingToggle(title: L("定时静音"), icon: "moon.fill", color: .purple, isOn: $store.data.settings.quietEnabled)
        DottedDivider()
        SettingsRow(L("开始时间 {0}:00", store.data.settings.quietStart), icon: "moon", color: .purple) {
          Stepper("", value: $store.data.settings.quietStart, in: 0...23).labelsHidden()
        }.disabled(!store.data.settings.quietEnabled)
        DottedDivider()
        SettingsRow(L("结束时间 {0}:00", store.data.settings.quietEnd), icon: "sunrise", color: .orange) {
          Stepper("", value: $store.data.settings.quietEnd, in: 0...23).labelsHidden()
        }.disabled(!store.data.settings.quietEnabled)
      }
      Text(L("只监测本机状态，不接入 AI、蓝牙或 Helper。授权后按以上设置触发系统通知。"))
        .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }.onAppear { alerts.refreshAuthorization() }
  }
}
struct GeneralPane: View {
  @ObservedObject var store: Store
  @State private var message = ""
  var body: some View {
    VStack(spacing: 24) {
      GroupCard(L("启动与显示")) {
        SettingsRow(L("应用语言"), icon: "globe", color: .blue) {
          ChoiceMenu(title: L("应用语言"), selection: Binding(
            get: { Localization.preferences.selection },
            set: { Localization.preferences.select($0) }
          ), options: [("", L("跟随系统"))] + Localization.languages.map {
            ($0, Localization.languageNames[$0] ?? $0)
          })
          .accessibilityIdentifier("settings.appLanguage")
          .frame(width: 160)
        }
        DottedDivider()
        SettingToggle(title: L("登录时启动"), icon: "power", color: .green, isOn: Binding(
          get: { SMAppService.mainApp.status == .enabled },
          set: { enabled in
            do {
              if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
              store.data.settings.launchAtLogin = enabled
            } catch { message = error.localizedDescription }
          }))
      }
      GroupCard(L("文件暂存")) {
        SettingsRow(L("自动清理未钉住的引用"), L("自动清理仅移除引用，不删除原文件。"), icon: "tray", color: Style.color(.files)) {
          ChoiceMenu(title: L("自动清理未钉住的引用"), selection: $store.data.settings.cleanupDays,
            options: [(0, L("从不")), (1, L("1天")), (7, L("7天")), (30, L("30天"))]).frame(width: 110)
        }
      }
      GroupCard(L("数据与权限")) {
        SettingsRow(L("在访达中显示数据目录"), L("所有笔记、待办与布局保存在本机。"), icon: "folder.fill", color: .blue) {
          Button { NSWorkspace.shared.activateFileViewerSelecting([store.url]) } label: { Image(systemName: "chevron.forward") }.buttonStyle(CircleButtonStyle()).help(L("在访达中显示数据目录"))
        }
        DottedDivider()
        SettingsRow(L("打开系统隐私设置"), L("日历同步、相机、通知、定位均由对应页面主动授权。拒绝权限不会阻止其他功能。"), icon: "hand.raised.fill", color: .green) {
          Button { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security")!) } label: { Image(systemName: "chevron.forward") }.buttonStyle(CircleButtonStyle()).help(L("打开系统隐私设置"))
        }
      }
      GroupCard(L("关于")) {
        HStack(spacing: 11) {
          AppBrandIcon(size: 42)
          VStack(alignment: .leading, spacing: 3) {
            Text("CreatWall").font(.system(size: 13))
            Text(L("原生桌面工具箱 · 0.1")).font(.system(size: 11)).foregroundStyle(.secondary)
          }
          Spacer()
          Text("v\(AppBrand.version)").font(.system(size: 12)).foregroundStyle(.secondary)
        }.frame(minHeight: 42)
      }
      if !message.isEmpty { Text(message).foregroundStyle(.red) }
    }
  }
}
