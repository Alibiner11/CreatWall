import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct LauncherPane: View {
  @ObservedObject var store: Store
  @ObservedObject var catalog: AppCatalog
  var fullscreen = false
  var showPreview = true
  var scrollPagingEnabled = true
  var onLaunch: (() -> Void)? = nil
  var quickLaunchPresentation: ((Bool) -> Void)? = nil
  @State private var choosingApps = false
  @State private var query = ""
  @State private var page = 0
  @State private var folder: UUID?
  @State private var folderName = ""
  @State private var showingNewFolder = false
  @StateObject private var folderWindow = IslandDialogWindow()
  var filtered: [ApplicationItem] {
    catalog.apps.filter { a in
      (query.isEmpty || a.name.localizedCaseInsensitiveContains(query))
        && (folder.map { id in
          store.data.folders.first(where: { $0.id == id })?.apps.contains(a.id) == true
        } ?? (!query.isEmpty || !store.data.folders.contains { $0.apps.contains(a.id) }))
    }.sorted { a, b in
      let order = store.data.appOrder
      return (order.firstIndex(of: a.id) ?? Int.max) < (order.firstIndex(of: b.id) ?? Int.max)
    }
  }
  var pageSize: Int { fullscreen ? 35 : 21 }
  private var isIsland: Bool { !fullscreen && !showPreview }
  var body: some View {
    VStack(spacing: fullscreen ? 30 : showPreview ? 18 : 12) {
      if !fullscreen && showPreview {
        WidgetPreview {
          HStack(spacing: 7) {
            ForEach(catalog.apps.filter { store.data.favoriteApps.contains($0.id) }.prefix(6)) { app in
              Image(nsImage: app.icon).resizable().scaledToFit().frame(width: 34, height: 34)
            }
            if store.data.favoriteApps.isEmpty {
              Label(L("添加"), systemImage: "plus.circle").font(.system(size: 12)).foregroundStyle(.gray)
            }
          }
        }
      }
      if let error = catalog.error { Text(error).foregroundStyle(.red).islandPageLayer(.content) }
      HStack(spacing: isIsland ? IslandToolbarMetrics.controlSpacing : 10) {
        if fullscreen { Spacer() }
        if folder != nil {
          let back = Button {
            folder = nil
            page = 0
          } label: {
            Image(systemName: "chevron.backward")
          }
          if isIsland { back.buttonStyle(CircleButtonStyle(islandToolbar: true)) }
          else { back }
        }
        CapsuleSearch(title: L("搜索应用"), text: $query).frame(maxWidth: fullscreen ? 240 : 320)
        if catalog.loading { ProgressView().controlSize(.small) }
        Spacer()
        if !fullscreen {
          Button { choosingApps = true } label: {
            Label(L("管理快捷启动"), systemImage: "square.grid.2x2")
          }.buttonStyle(PillButtonStyle(islandToolbar: isIsland)).popover(isPresented: $choosingApps) {
            QuickLaunchPicker(store: store, catalog: catalog, isPresented: $choosingApps)
          }
        }
        Button { catalog.scan() } label: { Image(systemName: "arrow.clockwise") }
          .buttonStyle(CircleButtonStyle(islandToolbar: isIsland)).help(L("刷新")).accessibilityLabel(L("刷新"))
        Button {
          if isIsland {
            folderWindow.close()
            quickLaunchPresentation?(true)
            folderWindow.show(title: L("新建文件夹"), id: "folder", size: CGSize(width: 360, height: 170),
              onClose: { quickLaunchPresentation?(choosingApps) }) { close in
              IslandFolderEditor(store: store, close: close)
            }
          } else { showingNewFolder = true }
        } label: { Image(systemName: "folder.badge.plus") }
          .buttonStyle(CircleButtonStyle(islandToolbar: isIsland)).help(L("新建文件夹"))
      }.islandPageLayer(.toolbar)
      if query.isEmpty && folder == nil && !store.data.folders.isEmpty {
        AppScrollView(.horizontal) {
          HStack {
            ForEach(store.data.folders) { f in
              Button {
                folder = f.id
                page = 0
              } label: {
                if isIsland {
                  HStack(spacing: 7) {
                    Image(systemName: "folder.fill").font(.system(size: 15)).foregroundStyle(.white.opacity(0.65))
                    Text(f.name).font(.system(size: 11)).lineLimit(1).frame(maxWidth: 140)
                  }.padding(.horizontal, 11).padding(.vertical, 8)
                    .background(.white.opacity(0.07), in: Capsule())
                } else {
                  VStack {
                    folderThumbnail(f)
                    Text(f.name).font(.system(size: 11)).lineLimit(1)
                  }.padding(14).background(.gray.opacity(0.1), in: RoundedRectangle(cornerRadius: 15))
                }
              }.buttonStyle(.plain).contextMenu {
                Button(L("解散文件夹"), role: .destructive) {
                  store.data.folders.removeAll { $0.id == f.id }
                }
              }.dropDestination(for: String.self) { values, _ in
                guard let path = values.first,
                  let i = store.data.folders.firstIndex(where: { $0.id == f.id }),
                  catalog.apps.contains(where: { $0.id == path })
                else { return false }
                for j in store.data.folders.indices {
                  store.data.folders[j].apps.removeAll { $0 == path }
                }
                store.data.folders[i].apps.append(path)
                return true
              }
            }
          }
        }.frame(height: isIsland ? IslandGeometry.launcherFolderRowHeight : nil)
          .islandPageLayer(.toolbar)
      }
      Group {
        if filtered.isEmpty && !catalog.loading {
          if isIsland {
            VStack(spacing: 10) {
              Text(L("没有找到应用")).font(.system(size: 13, weight: .medium))
              Text(L("尝试其他名称或刷新应用列表。")).font(.system(size: 11)).foregroundStyle(.secondary)
            }.multilineTextAlignment(.center).frame(maxWidth: .infinity, maxHeight: .infinity)
          } else {
            EmptyContent(icon: "magnifyingglass", title: L("没有找到应用"), detail: L("尝试其他名称或刷新应用列表。"))
          }
        } else {
          AppScrollView(showsIndicators: false) {
            applicationGrid.background {
              MouseWheelPager(enabled: scrollPagingEnabled && filtered.count > pageSize && !choosingApps && !showingNewFolder,
                              mode: .launcher) { direction in
                withAnimation(.smooth(duration: 0.25)) {
                  page = min(max(0, (filtered.count - 1) / pageSize), max(0, page + direction))
                }
              }.frame(width: 0, height: 0)
            }
          }.frame(maxHeight: .infinity)
        }
      }.frame(maxHeight: .infinity, alignment: .top).islandPageLayer(.content)
      if filtered.count > pageSize {
        HStack {
          ForEach(0...((filtered.count - 1) / pageSize), id: \.self) { i in
            Button {
              page = i
            } label: {
              Circle().fill(page == i ? Color.primary : Color.secondary.opacity(0.25)).frame(
                width: page == i ? 8 : 6, height: page == i ? 8 : 6)
            }.buttonStyle(.plain)
          }
        }.frame(height: 8).accessibilityIdentifier("launcher.pageIndicator").islandPageLayer(.content)
      }
      Text(L("{0} 个应用 · 拖动图标调整顺序，右键加入快捷启动或文件夹", filtered.count))
        .font(isIsland ? .system(size: 10) : .caption).foregroundStyle(.secondary)
        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity).accessibilityIdentifier("launcher.help").islandPageLayer(.content)
    }.frame(maxWidth: fullscreen ? 1400 : .infinity, maxHeight: .infinity, alignment: .top)
      .onChange(of: choosingApps) { _, value in quickLaunchPresentation?(value || folderWindow.window != nil) }
      .onDisappear { folderWindow.close() }
      .onChange(of: query) { _, _ in page = 0 }.onChange(of: filtered.count) { _, count in page = min(page, max(0, (count - 1) / pageSize)) }.alert(L("新建文件夹"), isPresented: $showingNewFolder) {
      TextField(L("名称"), text: $folderName)
      Button(L("取消"), role: .cancel) {}
      Button(L("创建")) {
        let n = folderName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !n.isEmpty {
          store.data.folders.append(AppFolder(name: n, apps: []))
          folderName = ""
        }
      }
    }
  }
  private var applicationGrid: some View {
        LazyVGrid(
          columns: Array(repeating: GridItem(.flexible(), spacing: fullscreen ? 30 : 12), count: 7), spacing: fullscreen ? 26 : showPreview ? 15 : 12
        ) {
          ForEach(Array(filtered.dropFirst(page * pageSize).prefix(pageSize))) { app in
            Button {
              catalog.open(app, onSuccess: onLaunch)
            } label: {
              VStack(spacing: 7) {
                Image(nsImage: app.icon).resizable().scaledToFit().frame(
                  width: fullscreen ? 92 : showPreview ? 48 : 36, height: fullscreen ? 92 : showPreview ? 48 : 36)
                Text(app.name).font(.system(size: fullscreen ? 12 : 11)).lineLimit(1).padding(.horizontal, 3)
              }.frame(maxWidth: .infinity, minHeight: fullscreen ? 122 : showPreview ? 84 : 64).modifier(HoverSurface(radius: 13))
            }.buttonStyle(.plain).draggable(app.id).dropDestination(for: String.self) { values, _ in
              guard let source = values.first, source != app.id,
                catalog.apps.contains(where: { $0.id == source })
              else { return false }
              store.moveApp(source, before: app.id, catalog: catalog.apps.map(\.id))
              return true
            }.contextMenu {
              Button(store.data.favoriteApps.contains(app.id) ? L("移出快捷启动") : L("加入快捷启动")) {
                if store.data.favoriteApps.contains(app.id) {
                  store.data.favoriteApps.removeAll { $0 == app.id }
                } else {
                  store.data.favoriteApps.append(app.id)
                }
              }
              Menu(L("移入文件夹")) {
                ForEach(store.data.folders) { f in
                  Button(f.name) {
                    for i in store.data.folders.indices {
                      store.data.folders[i].apps.removeAll { $0 == app.id }
                    }
                    if let i = store.data.folders.firstIndex(where: { $0.id == f.id }) {
                      store.data.folders[i].apps.append(app.id)
                    }
                  }
                }
              }
              if folder != nil {
                Button(L("移出文件夹")) {
                  for i in store.data.folders.indices {
                    store.data.folders[i].apps.removeAll { $0 == app.id }
                  }
                }
              }
            }
          }
        }
  }
  func folderThumbnail(_ folder: AppFolder) -> some View {
    LazyVGrid(columns: Array(repeating: GridItem(.fixed(15), spacing: 2), count: 3), spacing: 2) {
      ForEach(Array(folder.apps.prefix(9)), id: \.self) { id in
        if let app = catalog.apps.first(where: { $0.id == id }) {
          Image(nsImage: app.icon).resizable().scaledToFit().frame(width: 15, height: 15)
        }
      }
    }.frame(width: 51, height: 51).padding(6).background(.gray.opacity(0.18), in: RoundedRectangle(cornerRadius: 14))
  }

}
struct QuickLaunchPicker: View {
  @ObservedObject var store: Store
  @ObservedObject var catalog: AppCatalog
  @Binding var isPresented: Bool
  @State private var query = ""
  private var filtered: [ApplicationItem] {
    catalog.apps.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text(L("快捷启动")).font(.system(size: 14, weight: .semibold))
        Spacer()
        Text("\(L("已添加")) · \(store.data.favoriteApps.count)").font(.system(size: 11)).foregroundStyle(.secondary)
        Button(L("完成")) { isPresented = false }.keyboardShortcut(.defaultAction)
      }
      Text(L("点击应用即可加入或移出快捷启动。")).font(.system(size: 11)).foregroundStyle(.secondary)
      CapsuleSearch(title: L("搜索应用"), text: $query, textColor: .white)
      AppScrollView {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
          ForEach(filtered) { app in
            let selected = store.data.favoriteApps.contains(app.id)
            Button {
              if selected { store.data.favoriteApps.removeAll { $0 == app.id } }
              else { store.data.favoriteApps.append(app.id) }
            } label: {
              VStack(spacing: 7) {
                Image(nsImage: app.icon).resizable().scaledToFit().frame(width: 32, height: 32)
                  .overlay(alignment: .bottomTrailing) {
                    if selected {
                      Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Style.blue).font(.system(size: 14)).offset(x: 5, y: 4)
                    }
                  }
                Text(app.name).font(.system(size: 11)).lineLimit(1)
              }.frame(maxWidth: .infinity).frame(height: 76)
                .background(selected ? Style.blue.opacity(0.12) : Color.secondary.opacity(0.055), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? Style.blue.opacity(0.45) : .clear, lineWidth: 1))
            }.buttonStyle(.plain).help(app.name)
              .accessibilityLabel(app.name).accessibilityValue(L(selected ? "已添加" : "加入快捷启动"))
          }
        }.padding(1)
        if filtered.isEmpty {
          Text(L("没有找到应用")).font(.system(size: 12)).foregroundStyle(.secondary).padding(.vertical, 30)
        }
      }.frame(height: 270)
    }.padding(16).frame(width: 380).preferredColorScheme(.dark)
  }
}

struct FocusPane: View {
  @ObservedObject var store: Store
  @ObservedObject var clock: FocusClock
  @State private var minutes = 25.0
  var body: some View {
    VStack(alignment: .leading, spacing: 24) {
      WidgetPreview { FocusWidget(clock: clock, style: store.data.settings.focusDialStyle ?? .sunburst).scaleEffect(0.72).frame(width: 100, height: 100) }
      GroupCard(L("组件样式")) {
        HStack(spacing: 12) {
          ForEach(FocusDialStyle.allCases) { style in
            let selected = (store.data.settings.focusDialStyle ?? .sunburst) == style
            Button { store.data.settings.focusDialStyle = style } label: {
              VStack(spacing: 10) {
                FocusWidget(clock: clock, style: style).allowsHitTesting(false).accessibilityHidden(true)
                  .environment(\.colorScheme, .dark).padding(8)
                  .background(Color(white: 0.035), in: RoundedRectangle(cornerRadius: 12))
                Label(style.title, systemImage: selected ? "checkmark.circle.fill" : "circle")
                  .font(.system(size: 12, weight: .medium)).foregroundStyle(selected ? Style.blue : .primary)
              }.padding(12).frame(maxWidth: .infinity)
                .background(.white.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected ? Style.blue : Style.line, lineWidth: selected ? 1.5 : 0.7))
                .contentShape(RoundedRectangle(cornerRadius: 12))
            }.buttonStyle(.plain).accessibilityLabel(style.title)
              .accessibilityIdentifier("focusDial.style.\(style.rawValue)")
              .accessibilityAddTraits(selected ? .isSelected : [])
          }
        }
      }
      GroupCard("") {
        HStack(spacing: 8) {
          Circle().fill(clock.countdown.running ? Color.green : Color.gray).frame(width: 5, height: 5)
          Text(clock.message).font(.system(size: 11)).foregroundStyle(.secondary)
          Text(
            L(
              "第 {0} / {1} 轮", clock.round % max(1, store.data.settings.rounds) + 1,
              store.data.settings.rounds)
          ).font(.caption)
          Spacer()
          Text(L("今日 {0} 分钟", clock.todayMinutes)).font(.system(size: 11)).foregroundStyle(.secondary)
        }
        TextField(L("专注任务"), text: $clock.task).textFieldStyle(.plain).font(.headline)
        HStack {
          Text(clock.text).font(.system(size: 82, weight: .regular, design: .rounded))
            .monospacedDigit()
          Spacer()
          Button {
            clock.finish(record: false)
          } label: {
            Image(systemName: "forward.end.fill")
          }.buttonStyle(CircleButtonStyle()).help(L("下一阶段")).disabled(!clock.countdown.running)
          Button(
            clock.countdown.running ? L("暂停") : L("开始专注"),
            systemImage: clock.countdown.running ? "pause.fill" : "play.fill"
          ) { clock.toggle() }.buttonStyle(PillButtonStyle(primary: true))
          Button {
            clock.reset()
          } label: {
            Image(systemName: "arrow.counterclockwise")
          }.buttonStyle(CircleButtonStyle()).help(L("重置"))
        }
        DurationRuler(value: $minutes).disabled(
          clock.countdown.running
        ).onChange(of: minutes) { _, v in
          guard Int(v) != store.data.settings.focusMinutes else { return }
          store.data.settings.focusMinutes = Int(v)
          clock.stage = 0
          clock.reset()
        }
        Text(L("本轮 {0} 分钟 · 之后休息 {1} 分钟", Int(minutes), store.data.settings.shortBreak)).font(
          .caption
        )
        .foregroundStyle(.secondary)
      }
      GroupCard(L("专注统计")) {
        HStack {
          stat(L("今日专注"), L("{0} 分钟", clock.todayMinutes))
          stat(L("完成轮数"), L("{0} 轮", store.data.focusSessions.count))
          stat(L("每日目标"), L("{0} 分钟", store.data.settings.dailyGoal))
        }
        DottedDivider(inset: 0)
        let days = (0..<7).map {
          Localization.calendar.date(byAdding: .day, value: $0 - 6, to: Date())!
        }
        let maximum = max(
          1,
          days.map { day in
            store.data.focusSessions.filter {
              Localization.calendar.isDate($0.date, inSameDayAs: day)
            }.reduce(0) { $0 + $1.minutes }
          }.max() ?? 1)
        HStack(alignment: .bottom) {
          ForEach(days, id: \.self) { day in
            let n = store.data.focusSessions.filter {
              Localization.calendar.isDate($0.date, inSameDayAs: day)
            }.reduce(0) { $0 + $1.minutes }
            VStack {
              Text("\(n)").font(.caption2)
              RoundedRectangle(cornerRadius: 4).fill(n == 0 ? Color.clear : Style.blue).frame(
                height: max(3, 90 * CGFloat(n) / CGFloat(maximum)))
              Text(day.formatted(.dateTime.locale(Localization.locale).weekday(.narrow))).font(
                .caption)
            }.frame(maxWidth: .infinity)
          }
        }.frame(height: 140, alignment: .bottom).background(alignment: .top) {
          VStack { DottedDivider(inset: 0); Spacer(); DottedDivider(inset: 0); Spacer(); DottedDivider(inset: 0) }.padding(.bottom, 21)
        }
      }
      GroupCard(L("节奏与提醒")) {
        SettingsRow(L("短休息 {0} 分钟", store.data.settings.shortBreak), icon: "cup.and.saucer.fill", color: .mint) {
          Stepper("", value: $store.data.settings.shortBreak, in: 1...30).labelsHidden()
        }
        DottedDivider()
        SettingsRow(L("长休息 {0} 分钟", store.data.settings.longBreak), icon: "leaf.fill", color: .green) {
          Stepper("", value: $store.data.settings.longBreak, in: 5...60).labelsHidden()
        }
        DottedDivider()
        SettingsRow(L("每 {0} 轮长休息", store.data.settings.rounds), icon: "repeat", color: .orange) {
          Stepper("", value: $store.data.settings.rounds, in: 2...8).labelsHidden()
        }
        DottedDivider()
        SettingToggle(title: L("自动进入下一阶段"), icon: "arrow.right.circle.fill", color: .blue, isOn: $store.data.settings.autoStart)
        DottedDivider()
        SettingsRow(L("每日目标 {0} 分钟", store.data.settings.dailyGoal), icon: "flag.fill", color: .red) {
          Stepper("", value: $store.data.settings.dailyGoal, in: 15...720, step: 15).labelsHidden()
        }
      }
      if !store.data.focusSessions.isEmpty {
        GroupCard(L("最近记录")) {
          ForEach(store.data.focusSessions.suffix(10).reversed()) { s in
            HStack {
              Text(s.task).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
              Spacer(minLength: 6)
              Text(L("{0} 分钟", s.minutes))
              Text(s.date.appFormatted(date: .abbreviated, time: .shortened)).foregroundStyle(
                .secondary)
            }
          }
        }
      }
    }.onAppear { minutes = Double(store.data.settings.focusMinutes) }
  }
  func stat(_ label: String, _ value: String) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(label).font(.caption).foregroundStyle(.secondary)
      Text(value).font(.title2.bold())
    }.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(.white.opacity(0.55), in: RoundedRectangle(cornerRadius: 11))
  }
}
struct WeatherPane: View {
  @ObservedObject var weather: Weather
  @ObservedObject var store: Store
  @State private var date = Date()
  @State private var locationConsent = false
  @State private var calendarOpen = false
  var body: some View {
    VStack(spacing: 20) {
      GroupCard(L("组件样式")) {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
          ForEach(DateCardStyle.allCases) { style in
            Button { store.data.settings.dateCardStyle = style } label: {
              VStack(spacing: 10) {
                DateCard(style: style, weather: weather)
                  .environment(\.colorScheme, .dark).allowsHitTesting(false).accessibilityHidden(true)
                HStack(spacing: 6) {
                  Image(systemName: (store.data.settings.dateCardStyle ?? .flip) == style ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle((store.data.settings.dateCardStyle ?? .flip) == style ? Style.blue : .secondary)
                  Text(style.title).font(.system(size: 12, weight: .medium)).foregroundStyle(.primary)
                }
              }.padding(12).frame(maxWidth: .infinity)
                .background(.white.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(
                  (store.data.settings.dateCardStyle ?? .flip) == style ? Style.blue : Style.line,
                  lineWidth: (store.data.settings.dateCardStyle ?? .flip) == style ? 1.5 : 0.7))
                .contentShape(RoundedRectangle(cornerRadius: 12))
            }.buttonStyle(.plain).accessibilityLabel(style.title)
              .accessibilityIdentifier("dateCard.style.\(style.rawValue)")
              .accessibilityAddTraits((store.data.settings.dateCardStyle ?? .flip) == style ? .isSelected : [])
          }
        }
      }
      VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 10) {
          CapsuleSearch(title: L("城市、区县或地名"), text: $weather.city)
            .onSubmit { weather.search() }
          Button(L("查询")) { weather.search() }.buttonStyle(PillButtonStyle(primary: true)).disabled(
            weather.loading)
          Button(L("使用当前位置")) { locationConsent = true }.disabled(weather.loading)
          if weather.forecast != nil {
            Button { weather.refresh() } label: {
              Image(systemName: "arrow.clockwise")
            }.buttonStyle(CircleButtonStyle()).help(L("刷新")).accessibilityLabel(L("刷新")).disabled(weather.loading)
          }
          Spacer(minLength: 0)
          Button { calendarOpen.toggle() } label: {
            Label(date.appCalendarDate(), systemImage: "calendar").monospacedDigit().lineLimit(1)
          }.buttonStyle(ToolbarButtonStyle(selected: calendarOpen)).popover(isPresented: $calendarOpen, arrowEdge: .bottom) {
            VStack(spacing: 14) {
              CalendarGrid(selected: $date, tasks: store.data.tasks)
              HStack { Spacer(); Button(L("完成")) { calendarOpen = false }.buttonStyle(PillButtonStyle(primary: true)) }
            }.padding(18).frame(width: 326).background(Color.white).preferredColorScheme(.light).appLanguage()
          }
        }
        if weather.loading { ProgressView() }
        if let issue = weather.searchIssue {
          Text(issue).foregroundStyle(.red)
        }
        if !weather.placeChoices.isEmpty {
          Text(L("选择地点")).font(.subheadline.weight(.semibold))
          ForEach(weather.placeChoices, id: \.self) { place in
            Button { weather.choose(place) } label: {
              HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                  Text(place.name).font(.subheadline)
                  if !place.region.isEmpty {
                    Text(place.region).font(.caption).foregroundStyle(.secondary)
                      .lineLimit(2)
                  }
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
              }.frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(.white.opacity(0.75), in: RoundedRectangle(cornerRadius: 9))
                .contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(weather.loading)
          }
        }
        if let issue = weather.locationIssue {
          Text(issue.message).foregroundStyle(.red)
          if issue.offersSettings {
            Button(L("打开定位服务设置")) { openLocationSettings() }.disabled(weather.loading)
            Text(L("在「隐私与安全性 → 定位服务」中检查系统及 CreatWall 的开关。"))
              .font(.caption).foregroundStyle(.secondary)
          }
          if issue == .authorizationNeeded {
            Button(L("重试定位")) { locationConsent = true }.disabled(weather.loading)
          }
        }
        if let forecast = weather.forecast,
           weather.searchIssue != nil || !weather.placeChoices.isEmpty || weather.locationIssue != nil {
          TimelineView(.periodic(from: .now, by: 60)) { context in
            Text(L("仍在显示 {0} 的天气", forecast.locationTitle(at: context.date)))
              .font(.caption).foregroundStyle(.secondary)
          }
        }
        if let e = weather.error { Text(e).foregroundStyle(.red) }
      }
      if let f = weather.forecast {
        TimelineView(.periodic(from: .now, by: 60)) { context in
          GroupCard(f.locationTitle(at: context.date)) {
            HStack {
              Image(systemName: Weather.symbol(f.code, isDay: f.isDay)).font(
                .system(size: 45)
              ).foregroundStyle(.blue).accessibilityHidden(true)
              Text("\(Int(f.temperature.rounded()))°").font(.system(size: 60, weight: .light))
              VStack(alignment: .leading) {
                Text(Weather.description(f.code))
                Text(L("最低 {0}° · 最高 {1}°", Int(f.low), Int(f.high))).foregroundStyle(.secondary)
                Text(f.status(at: context.date, refreshFailed: weather.error != nil))
                  .font(.caption).foregroundStyle(.secondary)
              }
              Spacer()
            }
            DottedDivider(inset: 0)
            ForEach(Array(f.days.enumerated()), id: \.offset) { i, d in
              if i < f.highs.count && i < f.lows.count && i < f.codes.count {
                HStack {
                  Text(d).font(.system(size: 12))
                  Spacer()
                  Label(Weather.description(f.codes[i]), systemImage: Weather.symbol(f.codes[i]))
                  Text("\(Int(f.lows[i]))° / \(Int(f.highs[i]))°").monospacedDigit()
                }
                if i < f.days.count - 1 { DottedDivider(inset: 0) }
              }
            }
          }
        }
      } else {
        EmptyContent(icon: "cloud.sun", title: L("先选择一个城市"), detail: L("未设置城市时不会显示模拟天气。"))
      }
      VStack(alignment: .leading, spacing: 4) {
        Link(L("天气数据与服务说明 · Open-Meteo"), destination: URL(string: "https://open-meteo.com/")!)
        Text(L("含汉字的地点查询使用 Apple 地图，其他地点查询使用 Open-Meteo。"))
          .foregroundStyle(.secondary)
      }.font(.caption).frame(maxWidth: .infinity, alignment: .leading)
    }.alert(L("使用定位查询天气"), isPresented: $locationConsent) {
      Button(L("取消"), role: .cancel) {}
      Button(L("定位并查询")) { weather.locate() }
    } message: {
      Text(L("系统将请求位置权限；获取的坐标将发送至 api.open-meteo.com，仅用于查询当前位置天气。"))
    }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
      weather.returnedFromLocationSettings()
    }
  }

  private func openLocationSettings() {
    guard !weather.loading else { return }
    let location = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")!
    let privacy = URL(string: "x-apple.systempreferences:com.apple.preference.security")!
    if NSWorkspace.shared.open(location) || NSWorkspace.shared.open(privacy) {
      weather.locationSettingsOpened()
    }
  }
}
struct PhotoCard: View {
  let photo: PhotoItem
  var tilted = true
  @State private var image: NSImage?
  @State private var error = ""
  var body: some View {
    Group {
      if let image {
        if tilted {
          PhotoStackFace(image: image)
        } else {
          Image(nsImage: image).resizable().scaledToFit().padding(12).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.black.opacity(0.025), in: RoundedRectangle(cornerRadius: 12))
        }
      } else {
        VStack(spacing: 8) {
          Image(systemName: "photo").font(.system(size: 30)).foregroundStyle(.tertiary)
          if !error.isEmpty { Text(error).font(.system(size: 11)).foregroundStyle(.secondary).multilineTextAlignment(.center) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }.task(id: photo.id) {
      do {
        image = try await PhotoCache.image(for: photo)
        if image == nil { error = L("图片无法读取") }
      } catch { self.error = L("请重新添加图片") }
    }
  }
}
struct ShortcutsPane: View {
  @ObservedObject var store: Store
  @ObservedObject var shortcuts: Shortcuts
  @State private var query = ""
  @State private var pending: String?
  var body: some View {
    VStack(alignment: .leading, spacing: 20) {
      HStack(spacing: 9) {
        CapsuleSearch(title: L("搜索快捷指令"), text: $query).frame(maxWidth: 340)
        Spacer(minLength: 0)
        Button { shortcuts.list() } label: { Image(systemName: "arrow.clockwise") }
          .buttonStyle(CircleButtonStyle()).help(L("刷新")).accessibilityLabel(L("刷新")).disabled(shortcuts.busy)
      }
      GroupCard(L("已添加到灵动岛")) {
        ForEach(0..<2) { i in
          HStack {
            SymbolBadge(symbol: "bolt.fill", color: Color(white: 0.65))
            Text(i < store.data.pinnedShortcuts.count ? store.data.pinnedShortcuts[i] : L("空位"))
            Spacer()
            if i < store.data.pinnedShortcuts.count {
              let n = store.data.pinnedShortcuts[i]
              Button { pending = n } label: { Image(systemName: "play.fill") }.buttonStyle(CircleButtonStyle()).help(L("运行"))
              Button { store.setPinnedShortcuts(store.data.pinnedShortcuts.filter { $0 != n }) } label: { Image(systemName: "xmark") }.buttonStyle(CircleButtonStyle()).help(L("移除"))
            }
          }
          if i == 0 { DottedDivider() }
        }
      }
      GroupCard(L("快捷指令库")) {
        ForEach(
          shortcuts.names.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) },
          id: \.self
        ) { n in
          HStack {
            SymbolBadge(symbol: "bolt.fill", color: Color(white: 0.65))
            Text(n).font(.system(size: 12)).lineLimit(2)
            Spacer(minLength: 8)
            Button { pending = n } label: { Image(systemName: "play.fill") }.buttonStyle(CircleButtonStyle()).help(L("运行")).disabled(shortcuts.running != nil)
            Button(store.data.pinnedShortcuts.contains(n) ? L("已添加") : L("添加")) {
              store.setPinnedShortcuts(store.data.pinnedShortcuts + [n])
            }.disabled(
              store.data.pinnedShortcuts.count >= 2 || store.data.pinnedShortcuts.contains(n))
          }
          DottedDivider()
        }
        if shortcuts.names.isEmpty {
          EmptyContent(icon: "command", title: L("没有读取到快捷指令"), detail: L("在系统快捷指令 App 中创建后点击刷新。"))
        }
        Text(shortcuts.message).font(.caption).foregroundStyle(.secondary)
      }
    }.onAppear { if shortcuts.names.isEmpty { shortcuts.list() } }.alert(
      L("运行快捷指令？"), isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } })
    ) {
      Button(L("取消"), role: .cancel) { pending = nil }
      Button(L("运行")) {
        if let n = pending { shortcuts.run(n) }
        pending = nil
      }
    } message: {
      Text(L("将运行“{0}”。它可能修改文件或调用其他应用，请确认其内容。", pending ?? ""))
    }
  }
}

struct FullscreenLauncher: View {
  @ObservedObject var store: Store
  @ObservedObject var catalog: AppCatalog
  var close: () -> Void
  private var wallpaper: NSImage? {
    guard let screen = NSScreen.main, let url = NSWorkspace.shared.desktopImageURL(for: screen) else { return nil }
    return NSImage(contentsOf: url)
  }
  var body: some View {
    GeometryReader { geometry in
      VStack(spacing: 0) {
        HStack {
          Spacer()
          Button(action: close) { Image(systemName: "arrow.down.right.and.arrow.up.left") }
            .buttonStyle(CircleButtonStyle()).help(L("返回工作台")).keyboardShortcut(.cancelAction)
        }.padding(.horizontal, 32).padding(.top, 20)
        LauncherPane(store: store, catalog: catalog, fullscreen: true, onLaunch: close)
          .padding(.horizontal, max(40, geometry.size.width * 0.065)).padding(.top, 0).padding(.bottom, 35)
      }.frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
      .background {
        ZStack {
          if let wallpaper {
            Image(nsImage: wallpaper).resizable().scaledToFill().frame(width: geometry.size.width, height: geometry.size.height).clipped().blur(radius: 35)
          } else {
            LinearGradient(colors: [Color(red: 0.26, green: 0.29, blue: 0.50), Color(red: 0.12, green: 0.18, blue: 0.30)], startPoint: .topLeading, endPoint: .bottomTrailing)
          }
          Color.black.opacity(0.25)
        }.ignoresSafeArea()
      }.environment(\.colorScheme, .dark).foregroundStyle(.white).buttonStyle(PillButtonStyle())
    }
  }
}
