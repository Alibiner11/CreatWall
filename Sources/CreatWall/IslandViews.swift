import AppKit
import SwiftUI
import UniformTypeIdentifiers
import os

struct FlipClock: View {
  @Environment(\.islandWidgetBackground) private var appearance
  @ObservedObject var weather: Weather
  var body: some View {
    TimelineView(.periodic(from: .now, by: 1)) { ctx in
      let date = ctx.date
      VStack(spacing: 5) {
        HStack(spacing: 5) {
          VStack(spacing: 5) {
            Text(date.formatted(.dateTime.locale(Localization.locale).weekday(.abbreviated))).font(
              .system(size: 9, weight: .bold))
            Text(
              date.formatted(
                .dateTime.locale(Localization.locale).month(.twoDigits).day(.twoDigits))
            ).font(
              .system(size: 15, weight: .heavy, design: .rounded))
              .lineLimit(1).minimumScaleFactor(0.75)
          }.frame(width: 44)
          flip(
            Localization.calendar.component(.hour, from: date).formatted(
              .number.precision(.integerLength(2)).grouping(.never)))
          flip(
            Localization.calendar.component(.minute, from: date).formatted(
              .number.precision(.integerLength(2)).grouping(.never)))
        }.foregroundStyle(Color(white: 0.9))
        HStack {
          Image(systemName: weather.forecast.map { Weather.symbol($0.code, isDay: $0.isDay) } ?? "cloud.fill")
          Text(weather.forecast.map { Weather.description($0.code) } ?? L("选择城市"))
          Spacer()
          Text(weather.forecast.map { "▼\(Int($0.low))° ▲\(Int($0.high))°" } ?? "— / —")
            .monospacedDigit()
        }.font(.system(size: 8, weight: .semibold)).foregroundStyle(appearance == .black ? Color.black.opacity(0.7) : Color.white.opacity(0.75))
          .help(weather.forecast.map {
            $0.locationTitle + " · " + $0.status(at: Date(), refreshFailed: weather.error != nil)
          } ?? L("先选择一个城市"))
      }.padding(IslandWidgetMetrics.inset).frame(width: DateCardStyle.flip.preferredWidth, height: 112).background(
        LinearGradient(
          colors: appearance == .black ? [Color(white: 0.88), Color(red: 0.73, green: 0.72, blue: 0.66)] : [.white.opacity(0.055), .white.opacity(0.025)],
          startPoint: .topLeading, endPoint: .bottomTrailing),
        in: RoundedRectangle(cornerRadius: 12)
      ).overlay(RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(appearance == .black ? 0.5 : 0.08))).shadow(
        color: .black.opacity(0.20), radius: 3, y: 2)
    }
  }
  func flip(_ n: String) -> some View {
    Text(n).font(.system(size: 40, weight: .heavy, design: .rounded)).monospacedDigit()
      .minimumScaleFactor(0.5).frame(width: 52, height: 66).background(
        LinearGradient(
          colors: [Color(white: 0.20), Color(white: 0.10)], startPoint: .top, endPoint: .bottom),
        in: RoundedRectangle(cornerRadius: 5)
      ).overlay { Rectangle().fill(.black.opacity(0.7)).frame(height: 1) }.overlay(
        RoundedRectangle(cornerRadius: 5).stroke(.white.opacity(0.1)))
  }
}
struct SystemWidget: View {
  @ObservedObject var metrics: Metrics
  var style: SystemCardStyle = .bars
  var body: some View {
    if style != .bars {
      SystemGaugeCard(metrics: metrics, style: style)
    } else {
    VStack(spacing: 0) {
      bar("CPU", metrics.cpu, cpuLoadColor(metrics.cpu))
      Spacer(minLength: 0)
      bar("RAM", metrics.memory, Color(red: 0.72, green: 0.84, blue: 0.58))
      Spacer(minLength: 0)
      bar("DISK", metrics.disk, .orange)
    }.padding(IslandWidgetMetrics.inset).frame(width: Widget.system.islandWidth, height: 112)
    }
  }
  func bar(_ label: String, _ value: Double, _ color: Color) -> some View {
    VStack(spacing: 3) {
      HStack {
        Text(label).font(.system(size: 8, weight: .semibold)).tracking(0.6).foregroundStyle(.gray)
        Spacer()
        Text("\(Int(value))%").font(.system(size: 10, weight: .semibold)).monospacedDigit()
      }
      GeometryReader { g in
        let ratio = max(0, min(value, 100)) / 100
        ZStack(alignment: .leading) {
          HStack(spacing: 2) {
            ForEach(0..<4) { _ in RoundedRectangle(cornerRadius: 2).fill(.white.opacity(0.075)) }
          }.frame(height: 8)
          Capsule().fill(color.gradient).frame(width: max(0, (g.size.width - 2) * ratio), height: 3)
            .shadow(color: color.opacity(0.18), radius: 3)
          Capsule().fill(.white.opacity(0.85)).frame(width: 1.5, height: 8)
            .offset(x: max(0, min(g.size.width - 2, g.size.width * ratio)))
        }.frame(height: 8)
      }.frame(height: 8)
    }
  }
}
struct TodoWidget: View {
  @ObservedObject var store: Store
  var sync: CalendarSync? = nil
  var isVisible = true
  var onPresentationChange: (Bool) -> Void = { _ in }
  @StateObject private var detailWindow = IslandDialogWindow()
  @State private var date = Date()
  @State private var draft = ""
  @State private var draftDate = Date()
  @State private var editingID: UUID?
  @State private var originalTask: TaskItem?
  @State private var draftPriority = 0
  @State private var taskSort = 0
  @State private var adding = false
  @FocusState private var titleFocused: Bool
  private var tasks: [TaskItem] {
    store.data.tasks.filter { $0.due.map { Localization.calendar.isDate($0, inSameDayAs: date) } ?? false }.sorted {
      if taskSort == 1 {
        let left = $0.priority == 0 ? 10 : $0.priority
        let right = $1.priority == 0 ? 10 : $1.priority
        if left != right { return left < right }
      }
      return ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture)
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 7) {
      HStack(spacing: 3) {
        Text(date.formatted(.dateTime.locale(Localization.locale).month()))
          .font(.system(size: 10, weight: .bold)).frame(width: 28, alignment: .leading)
        ForEach(-2..<3) { offset in
          let day = Localization.calendar.date(byAdding: .day, value: offset, to: Date())!
          let selected = Localization.calendar.isDate(day, inSameDayAs: date)
          Button { save(); date = day } label: {
            VStack(spacing: 3) {
              Text(day.formatted(.dateTime.locale(Localization.locale).weekday(.narrow))).font(.system(size: 6.5))
              Text(Localization.calendar.component(.day, from: day).formatted()).font(.system(size: 11))
            }.foregroundStyle(selected ? Style.blue : .white.opacity(0.5))
              .frame(width: 22, height: 30).contentShape(Rectangle())
          }.buttonStyle(.plain).accessibilityLabel(day.appFormatted(date: .complete, time: .omitted))
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
      }
      AppScrollView {
        VStack(alignment: .leading, spacing: 5) {
          ForEach(tasks) { task in
            HStack(spacing: 4) {
              Button {
                if let i = store.data.tasks.firstIndex(where: { $0.id == task.id }) {
                  store.data.tasks[i].status = task.status == 2 ? 0 : 2
                  store.data.tasks[i].modified = Date()
                  sync?.synchronize()
                }
              } label: { Image(systemName: task.status == 2 ? "checkmark.circle.fill" : "circle") }
                .accessibilityLabel(task.status == 2 ? L("待处理") : L("已完成"))
              if editingID == task.id { titleEditor }
              else {
                Button { save(); editingID = task.id; originalTask = task; draft = task.title; draftPriority = task.priority; titleFocused = true } label: {
                  Text(task.title).lineLimit(1).foregroundStyle(task.status == 2 ? .gray : .white.opacity(0.85))
                }.accessibilityLabel(L("编辑任务") + " · " + task.title)
              }
            }.contextMenu {
              Button(L("编辑任务")) {
                detailWindow.close()
                save()
                onPresentationChange(true)
                detailWindow.show(title: L("编辑任务"), id: "todo", size: CGSize(width: 500, height: 600),
                  onClose: { onPresentationChange(titleFocused) }) { close in
                  TaskEditor(store: store, task: task, isNew: false, closeAction: close)
                }
              }
            }
          }
          if adding { titleEditor }
          if tasks.isEmpty && !adding {
            Text(L("暂无待办事项")).foregroundStyle(.gray)
          }
        }.font(.system(size: 10)).buttonStyle(.plain)
      }
      HStack {
        Button { beginAdding() } label: { Image(systemName: "plus") }
          .accessibilityLabel(L("新增待办"))
        Spacer()
        Menu {
          Button(L("新增待办")) { beginAdding() }
          if let sync {
            Button(L("打开主待办页")) {
              detailWindow.close()
              save()
              onPresentationChange(true)
              detailWindow.show(title: Page.todos.title, id: "todoList", size: CGSize(width: 760, height: 620),
                onClose: { onPresentationChange(titleFocused) }) { close in
                VStack(alignment: .trailing, spacing: 12) {
                  TodoPane(store: store, sync: sync)
                  Button(L("关闭"), action: close).keyboardShortcut(.cancelAction)
                }.padding(20)
              }
            }
          }
          Button(L("打开系统日历")) { NativeApplications.open("com.apple.iCal", store: store) }
          Button(L("打开系统提醒事项")) { NativeApplications.open("com.apple.reminders", store: store) }
          Button(L("立即同步")) { sync?.synchronize() }
            .disabled(sync == nil || !(store.data.eventsEnabled || store.data.remindersEnabled))
          Divider()
          Picker(L("排序"), selection: $taskSort) {
            Text(L("按排期")).tag(0)
            Text(L("按重要程度")).tag(1)
          }.pickerStyle(.inline)
        } label: { Image(systemName: "ellipsis") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
          .accessibilityLabel(L("更多操作"))
      }.buttonStyle(.plain).font(.system(size: 10))
    }.padding(IslandWidgetMetrics.inset).frame(width: 176, height: 112)
      .onChange(of: titleFocused) { _, focused in
        if !focused { save() }
        onPresentationChange(focused || detailWindow.window != nil)
      }
      .onDisappear { save(); detailWindow.close(); onPresentationChange(false) }
      .onChange(of: isVisible) { _, visible in if !visible { save() } }
      .accessibilityElement(children: .contain).accessibilityLabel(L("待办事项"))
  }
  private var titleEditor: some View {
    HStack(spacing: 3) {
      TextField(L("输入待办…"), text: $draft).textFieldStyle(.plain).focused($titleFocused)
        .onSubmit { save() }.onExitCommand { adding = false; editingID = nil; originalTask = nil; draft = ""; titleFocused = false }
        .accessibilityIdentifier("island.todo.title")
      Button { draftPriority = draftPriority == 0 ? 5 : 0 } label: {
        Image(systemName: draftPriority == 0 ? "flag" : "flag.fill").foregroundStyle(draftPriority == 0 ? .gray : Style.blue)
      }.buttonStyle(.plain).accessibilityLabel(L("重要程度"))
        .accessibilityValue(draftPriority == 0 ? L("普通") : L("重要"))
    }
  }
  private func beginAdding() {
    save(); draft = ""; draftPriority = 0; draftDate = date; adding = true; titleFocused = true
  }
  private func save() {
    guard adding || editingID != nil else { return }
    let title = draft.trimmingCharacters(in: .whitespacesAndNewlines)
    if !title.isEmpty {
      if let originalTask, title != originalTask.title || draftPriority != originalTask.priority {
        var edited = originalTask; edited.title = title; edited.priority = draftPriority
        store.saveTask(edited, original: originalTask, isNew: false)
      } else if adding {
        var task = TaskItem(title: title); task.due = draftDate; task.priority = draftPriority; store.data.tasks.append(task)
      }
      sync?.synchronize()
    }
    adding = false; editingID = nil; originalTask = nil; draft = ""; titleFocused = false
  }
}
struct FocusWidget: View {
  @Environment(\.islandWidgetBackground) private var appearance
  @ObservedObject var clock: FocusClock
  var style: FocusDialStyle = .sunburst
  private let gap: CGFloat = 0.085
  private let radius: CGFloat = 39
  private var elapsed: CGFloat { CGFloat(min(1, max(0, clock.fraction))) }
  private let yellow = Color(red: 1, green: 0.80, blue: 0)
  private let orange = Color(red: 1, green: 0.56, blue: 0)
  private var ringColors: [Color] { style == .sunburst ? [yellow, orange] : [Color(white: 0.55), Color(white: 0.78)] }

  var body: some View {
    ZStack {
      if style == .graphite {
        Circle().fill(.black.opacity(appearance == .black ? 0.85 : 0.18)).frame(width: 90, height: 90)
        Circle().fill(appearance == .black ? Color(white: 0.075) : .white.opacity(0.04)).frame(width: 71, height: 71)
      }
      Circle()
        .stroke(.white.opacity(0.055), style: StrokeStyle(lineWidth: 12, lineCap: .round))
        .rotationEffect(.degrees(-90)).frame(width: radius * 2, height: radius * 2)
      if elapsed > 0 {
        Circle().trim(from: 0, to: elapsed)
          .stroke(LinearGradient(colors: ringColors, startPoint: .top, endPoint: .bottom),
            style: StrokeStyle(lineWidth: 12, lineCap: .round))
          .rotationEffect(.degrees(-90 + Double(gap) * 360)).frame(width: radius * 2, height: radius * 2)
          .animation(.linear(duration: 0.25), value: elapsed)
        if style == .graphite {
          Circle().trim(from: 0, to: elapsed)
            .stroke(.black.opacity(0.55), style: StrokeStyle(lineWidth: 8, dash: [0.8, 2.2]))
            .rotationEffect(.degrees(-90 + Double(gap) * 360)).frame(width: radius * 2, height: radius * 2)
            .animation(.linear(duration: 0.25), value: elapsed)
        }
      }
      Canvas { context, size in
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        for tick in 0..<60 {
          let angle = Double(tick) * .pi / 30
          let major = tick % 5 == 0
          var path = Path()
          path.move(to: CGPoint(x: center.x + sin(angle) * (major ? 32 : 33.5),
                               y: center.y - cos(angle) * (major ? 32 : 33.5)))
          path.addLine(to: CGPoint(x: center.x + sin(angle) * 35,
                                  y: center.y - cos(angle) * 35))
          context.stroke(path, with: .color(.white.opacity(major ? 0.42 : 0.18)),
                         style: StrokeStyle(lineWidth: major ? 0.9 : 0.5))
        }
        for hour in 1...12 {
          let angle = Double(hour) * .pi / 6
          context.draw(Text("\(hour)").font(.system(size: 6, weight: .regular)).foregroundColor(.white.opacity(0.45)),
                       at: CGPoint(x: center.x + sin(angle) * 27, y: center.y - cos(angle) * 27))
        }
      }.accessibilityHidden(true)
      Text(clock.text).font(.system(size: 15, weight: .regular, design: .rounded))
        .monospacedDigit().foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
        .frame(width: 48)
        .accessibilityLabel(clock.message + " · " + clock.text)
      if elapsed < 1 {
        endpoint("play.fill", title: L("开始"), angle: Double(gap) * 2 * .pi, color: orange)
      }
      if elapsed > 0 {
        endpoint("flag.fill", title: L("完成"), angle: Double(gap + elapsed) * 2 * .pi, color: yellow)
      }
      VStack {
        Spacer()
        HStack {
          Button { clock.toggle() } label: {
            Image(systemName: clock.countdown.running ? "pause.fill" : "play.fill")
          }.help(clock.countdown.running ? L("暂停") : L("开始"))
            .accessibilityLabel(clock.countdown.running ? L("暂停") : L("开始"))
            .accessibilityIdentifier("focus.toggle")
          Spacer()
          Button { clock.finish(record: false) } label: { Image(systemName: "forward.end.fill") }
            .help(L("下一阶段")).accessibilityLabel(L("下一阶段")).disabled(!clock.countdown.running)
            .accessibilityIdentifier("focus.next")
        }
      }.buttonStyle(FocusDialButtonStyle())
    }.frame(width: 90, height: IslandWidgetMetrics.contentHeight).padding(IslandWidgetMetrics.inset)
      .frame(width: 106, height: IslandWidgetMetrics.height)
      .background {
        if style == .graphite { RoundedRectangle(cornerRadius: 12).fill(appearance == .black ? Color(white: 0.035) : .white.opacity(0.035)) }
      }
      .environment(\.layoutDirection, .leftToRight)
      .contextMenu { Button(L("重置"), systemImage: "arrow.counterclockwise") { clock.reset() } }
      .accessibilityAction(named: L("重置")) { clock.reset() }
  }

  private func endpoint(_ symbol: String, title: String, angle: Double, color: Color) -> some View {
    Image(systemName: symbol).font(.system(size: 5.5, weight: .semibold))
      .foregroundStyle(color).frame(width: 12, height: 12)
      .background(Color(white: 0.065), in: Circle())
      .overlay(Circle().strokeBorder(color.opacity(0.85), lineWidth: 0.6))
      .offset(x: sin(angle) * radius, y: -cos(angle) * radius)
      .help(title).accessibilityLabel(title).accessibilityAddTraits(.isImage)
  }
}
private struct FocusDialButtonStyle: ButtonStyle {
  @Environment(\.isEnabled) private var enabled
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.font(.system(size: 8, weight: .semibold)).foregroundStyle(.white.opacity(enabled ? 0.95 : 0.3))
      .frame(width: 18, height: 18)
      .background(.white.opacity(configuration.isPressed ? 0.18 : 0.07), in: Circle())
      .overlay(Circle().strokeBorder(.white.opacity(enabled ? 0.15 : 0.07), lineWidth: 0.6))
      .scaleEffect(configuration.isPressed ? 0.94 : 1)
      .modifier(HoverFeedback())
  }
}

struct NotesWidget: View {
  @ObservedObject var store: Store
  @Binding var editing: Bool
  var onPresentationChange: ((Bool) -> Void)? = nil
  @StateObject private var noteWindow = IslandDialogWindow()
  @State private var selectedID: UUID?
  private var selected: NoteItem? {
    store.data.notes.first(where: { $0.id == selectedID }) ?? store.data.notes.first
  }
  var body: some View {
    HStack(spacing: 8) {
      Group {
        if let note = selected {
          RichEditor(note: store.noteBinding(for: note), compact: true,
                     onEditing: { editing = true }, onExpand: { openNote(note) }, onEditingEnded: { editing = false },
                     onPresentationChange: { onPresentationChange?($0 || noteWindow.window != nil) })
            .id(note.id)
            .overlay(alignment: .topLeading) {
              if note.text.isEmpty {
                Text(L("点击这里，记下一点此刻想到的内容。"))
                  .font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.45))
                  .padding(.horizontal, 9).padding(.top, 8).allowsHitTesting(false)
              }
            }
        } else {
          Button { addNote() } label: {
            Text(L("点击这里，记下一点此刻想到的内容。"))
              .font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.45))
              .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(9)
          }.buttonStyle(.plain)
        }
      }.frame(width: 162, height: IslandWidgetMetrics.contentHeight)
        .background(.white.opacity(0.015), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.08), lineWidth: 0.7))
        .clipShape(RoundedRectangle(cornerRadius: 12))
      VStack(spacing: 2) {
        AppScrollView(showsIndicators: false) {
          VStack(spacing: 2) {
            ForEach(store.data.notes) { note in
              Button {
                NSApp.keyWindow?.makeFirstResponder(nil)
                editing = false
                selectedID = note.id
              } label: {
                let active = selected?.id == note.id
                Circle().fill(active ? Style.blue : Color.white.opacity(0.30))
                  .frame(width: active ? 7 : 5, height: active ? 7 : 5)
                  .overlay { if active { Circle().strokeBorder(.white.opacity(0.8), lineWidth: 0.8) } }
                  .frame(width: 20, height: 20)
                  .background(active ? .white.opacity(0.10) : .clear, in: Circle())
                  .contentShape(Rectangle())
              }.buttonStyle(.plain).help(note.title).accessibilityLabel(note.title)
                .accessibilityAddTraits(selected?.id == note.id ? .isSelected : [])
            }
          }.padding(.top, 4)
        }
        Button { addNote() } label: {
          Image(systemName: "plus").font(.system(size: 8, weight: .medium))
            .foregroundStyle(.white.opacity(0.45)).frame(width: 18, height: 18)
            .background(.white.opacity(0.10), in: Circle())
            .frame(width: 20)
            .contentShape(Rectangle())
        }.buttonStyle(.plain).help(L("新增")).accessibilityLabel(L("新增"))
      }.frame(width: 20, height: IslandWidgetMetrics.contentHeight)
    }.padding(IslandWidgetMetrics.inset).frame(width: 206, height: IslandWidgetMetrics.height)
      .onDisappear { noteWindow.close() }
  }
  private func addNote() {
    NSApp.keyWindow?.makeFirstResponder(nil)
    store.addNote()
    selectedID = store.data.notes.last?.id
    editing = true
  }
  private func openNote(_ note: NoteItem) {
    NSApp.keyWindow?.makeFirstResponder(nil)
    editing = false
    noteWindow.close()
    store.selectedNote = note.id
    onPresentationChange?(true)
    noteWindow.show(title: Page.notes.title, id: "notes", size: CGSize(width: 760, height: 560),
      onClose: { onPresentationChange?(false) }) { close in
      VStack(alignment: .trailing, spacing: 12) {
        NotesPane(store: store, initiallyShowsClips: note.isClip, showTasksInWorkbench: false)
        Button(L("关闭"), action: close).keyboardShortcut(.cancelAction)
      }.padding(20)
    }
  }
}

struct IslandStripEdgeMask: View {
  var leadingOverflow: CGFloat
  var trailingOverflow: CGFloat
  private let fadeWidth: CGFloat = 18
  var body: some View {
    HStack(spacing: 0) {
      LinearGradient(colors: [.white.opacity(1 - Double(min(1, max(0, leadingOverflow / fadeWidth)))), .white],
                     startPoint: .leading, endPoint: .trailing).frame(width: fadeWidth)
      Rectangle().fill(.white)
      LinearGradient(colors: [.white, .white.opacity(1 - Double(min(1, max(0, trailingOverflow / fadeWidth))))],
                     startPoint: .leading, endPoint: .trailing).frame(width: fadeWidth)
    }.allowsHitTesting(false)
  }
}

struct IslandBody: View {
  @ObservedObject var store: Store
  @ObservedObject var metrics: Metrics
  let model: AppModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  var expanded: Bool
  var interactiveExpanded: Bool? = nil
  var reveal: CGFloat = 1
  var expansion: CGFloat? = nil
  var expandedLayoutWidth: CGFloat = 760
  var expandedLayoutHeight: CGFloat? = nil
  var preview = false
  // Native compositor owns the shell and opacity; SwiftUI only lays out content.
  var nativeContent: Bool? = nil
  var geometry = IslandGeometry()
  var expand: () -> Void
  var collapse: () -> Void
  var tabSelection: Binding<Int>? = nil
  @State private var localTab = 0
  private var tab: Int {
    get { tabSelection?.wrappedValue ?? localTab }
    nonmutating set {
      if let tabSelection { tabSelection.wrappedValue = newValue } else { localTab = newValue }
    }
  }
  @State private var activitySnapshot: IslandActivity?
  @State private var showingActivities = false
  @State private var statusAnchorActivity: IslandActivity?
  @State private var localWidgetEditing = false
  @State private var widgetDrag: WidgetOrderDraft?
  @State private var showingPhotos = false
  private var arrangingWidgets: Bool {
    get { widgetEditing?.wrappedValue ?? localWidgetEditing }
    nonmutating set { if let widgetEditing { widgetEditing.wrappedValue = newValue } else { localWidgetEditing = newValue } }
  }
  @State private var choosingShortcuts = false
  @State private var selectedWidget: Widget?
  @State private var scrollOffset: CGFloat = 0
  @State private var todoDetailsInUse = false
  @State private var photoPickerInUse = false
  @State private var editing = false
  @State private var fileTarget = false
  @State private var pendingDrops = 0
  @StateObject private var shortcutWindow = IslandDialogWindow()
  @State private var shortcutRequest: String?
  @State private var choosingApps = false
  @State private var launcherPresentationInUse = false
  @State private var noteFormattingInUse = false
  @State private var filePreviewInUse = false
  @State private var hasExpandedContent = false
  var protected: ((Bool) -> Void)?
  var activitiesPresented: Binding<Bool>?
  var photosPresented: Binding<Bool>?
  var widgetEditing: Binding<Bool>?
  var body: some View {
    contentSurface
      .onReceive(model.activities.$compactActivity) { activitySnapshot = $0 }
      .onChange(of: activitiesPresentation.wrappedValue) { _, presented in
        if !presented { statusAnchorActivity = nil }
      }
      .onChange(of: arrangingWidgets) { _, _ in widgetDrag = nil }
      .environment(\.colorScheme, .dark)
      .onChange(of: expanded, initial: true) { _, value in if value { hasExpandedContent = true } }
      .onChange(of: tab) { _, _ in
      editing = false
      choosingApps = false
      choosingShortcuts = false
      arrangingWidgets = false
    }.onChange(of: interactionExpanded) { _, value in
      if !value { editing = false; choosingApps = false; choosingShortcuts = false; arrangingWidgets = false }
    }.onChange(of: autoCollapseProtected, initial: true) { _, active in
      Logger(subsystem: "com.creatwall.desktop", category: "island").info("protection active=\(active) apps=\(choosingApps) preview=\(filePreviewInUse) photo=\(photoPickerInUse) formatting=\(noteFormattingInUse) drop=\(pendingDrops) shortcut=\(shortcutRequest != nil)")
      protected?(active)
    }.onDisappear {
      protected?(false)
    }.onChange(of: fileTarget) { _, targeted in
      if targeted { expand() }
    }.onDrop(of: [UTType.fileURL], isTargeted: $fileTarget) { providers in
      guard !providers.isEmpty else { return false }
      pendingDrops += providers.count
      protected?(autoCollapseProtected)
      for p in providers {
        _ = p.loadObject(ofClass: URL.self) { u, _ in
          Task { @MainActor in
            if let u { store.addFiles([u]) }
            pendingDrops -= 1
            protected?(autoCollapseProtected)
          }
        }
      }
      expand()
      tab = 2
      return true
    }.onChange(of: shortcutRequest) { _, request in
      guard let request else { shortcutWindow.close(); return }
      shortcutWindow.show(title: L("运行快捷指令"), id: "shortcut", size: CGSize(width: 380, height: 190),
        onClose: { shortcutRequest = nil }) { close in
        VStack(alignment: .leading, spacing: 18) {
          Text(L("运行快捷指令")).font(.headline)
          Text(L("请确认运行“{0}”，该指令可能产生文件或应用操作。", request)).fixedSize(horizontal: false, vertical: true)
          HStack {
            Button(L("取消"), action: close).keyboardShortcut(.cancelAction)
            Spacer()
            Button(L("运行")) { model.shortcuts.run(request); close() }
              .buttonStyle(PillButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
          }
        }.padding(20)
      }
    }.onDisappear { shortcutWindow.close() }
  }
  @ViewBuilder private var contentSurface: some View {
    if let nativeContent {
      Group {
        if nativeContent { expandedContent } else { compactContent }
      }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(.white)
        .contentShape(Rectangle()).onTapGesture(perform: toggleFromBackground)
        .allowsHitTesting(nativeContent == interactionExpanded)
        .accessibilityHidden(nativeContent != interactionExpanded)
    } else {
      decoratedSurface
    }
  }
  private var decoratedSurface: some View {
    ZStack(alignment: .top) {
      compactContent.opacity(Double(compactOpacity))
        .allowsHitTesting(!interactionExpanded && compactOpacity > 0.02)
        .accessibilityHidden(interactionExpanded || compactOpacity < 0.95)
      if expanded || hasExpandedContent {
        expandedContent
          .frame(width: expandedLayoutWidth, height: expandedLayoutHeight ?? desiredExpandedHeight, alignment: .top)
          .opacity(expanded ? Double(reveal) : 0)
          .allowsHitTesting(interactionExpanded && reveal > 0.8)
          .accessibilityHidden(!interactionExpanded || reveal < 0.95)
      }
    }.frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top).foregroundStyle(.white).background {
      shape.fill(.black).contentShape(shape).onTapGesture(perform: toggleFromBackground)
    }.clipShape(shape)
  }
  private var interactionExpanded: Bool { interactiveExpanded ?? expanded }
  private var shapeExpansion: CGFloat { max(0, min(1, expansion ?? (expanded ? 1 : 0))) }
  private var compactOpacity: CGFloat { 1 - min(1, shapeExpansion * 3) }
  private var expandedContent: some View {
    VStack(spacing: 0) {
      HStack(spacing: 5) {
        Button { tab = 0 } label: {
          HStack(spacing: 4) {
            AppBrandIcon(size: 18)
            Text("CreatWall").font(.system(size: 10, weight: .semibold))
          }.padding(.horizontal, 7).frame(height: 22)
            .background(tab == 0 ? .white.opacity(0.12) : .clear, in: Capsule())
        }.buttonStyle(.plain)
          .accessibilityAddTraits(tab == 0 ? .isSelected : [])
          .animation(IslandMotion.pageAnimation(reduceMotion: reduceMotion), value: tab == 0)
        Button { tab = 1 } label: { Image(systemName: "square.grid.3x3.fill") }
          .buttonStyle(IslandControlStyle(selected: tab == 1)).help(L("应用启动台"))
          .accessibilityAddTraits(tab == 1 ? .isSelected : [])
          .animation(IslandMotion.pageAnimation(reduceMotion: reduceMotion), value: tab == 1)
        Button { tab = 2 } label: { Image(systemName: "tray.fill") }
          .buttonStyle(IslandControlStyle(selected: tab == 2)).help(L("文件暂存"))
          .accessibilityAddTraits(tab == 2 ? .isSelected : [])
          .animation(IslandMotion.pageAnimation(reduceMotion: reduceMotion), value: tab == 2)
        Button { tab = 3 } label: { Image(systemName: "photo.on.rectangle.angled") }
          .buttonStyle(IslandControlStyle(selected: tab == 3)).help(L("壁纸"))
          .accessibilityLabel(L("壁纸")).accessibilityIdentifier("island.wallpaper")
          .accessibilityAddTraits(tab == 3 ? .isSelected : [])
          .animation(IslandMotion.pageAnimation(reduceMotion: reduceMotion), value: tab == 3)
        Button {
          guard !preview, !autoCollapseProtected else { return }
          collapse()
        } label: {
          Color.clear.frame(minWidth: 60, maxWidth: .infinity).frame(height: 22).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(L("收起"))
        if store.data.settings.systemActivitiesEnabled ?? true {
          Button { activitiesPresentation.wrappedValue.toggle() } label: { Image(systemName: "gauge.with.needle.fill") }
            .buttonStyle(IslandControlStyle()).accessibilityLabel(L("系统状态"))
            .accessibilityIdentifier("island.systemActivities.expanded")
            .popover(isPresented: activityPopover(expanded: true)) {
              IslandActivityList(activities: model.activities).appLanguage()
            }
        }
        if tab == 0 {
          Button { arrangingWidgets.toggle() } label: {
            Image(systemName: arrangingWidgets ? "checkmark" : "rectangle.3.group.fill")
          }.buttonStyle(IslandControlStyle(selected: arrangingWidgets))
            .help(arrangingWidgets ? L("完成") : L("编辑组件"))
            .accessibilityLabel(arrangingWidgets ? L("完成") : L("编辑组件"))
            .accessibilityIdentifier("island.editWidgets")
          if arrangingWidgets {
            Menu {
              ForEach(Widget.allCases.filter { !store.data.settings.widgets.contains($0) }) { item in
                Button(item.title) { store.data.settings.widgets.append(item); selectedWidget = item }
              }
            } label: { Image(systemName: "plus") }
              .menuStyle(.button).menuIndicator(.hidden).buttonStyle(IslandControlStyle()).fixedSize()
              .accessibilityLabel(L("添加组件")).accessibilityIdentifier("island.addWidget")
          }
        }
        Button { model.showSettings?() } label: { Image(systemName: "gearshape.fill").imageScale(.large) }
          .buttonStyle(IslandControlStyle()).help(L("打开工作台"))
          .accessibilityLabel(L("打开工作台")).accessibilityIdentifier("island.openWorkbench")
      }.padding(.horizontal, expandedInset).padding(.top, geometry.toolbarTopInset)
        .padding(.bottom, geometry.toolbarBottomInset)

      IslandPageDeck(count: 4, selection: tab) { page, active in
        islandPage(page, active: active)
      }
    }
  }
  @ViewBuilder private func islandPage(_ page: Int, active: Bool) -> some View {
    if page == 0 {
      GeometryReader { viewport in
        let items = widgetDrag?.order ?? store.data.settings.widgets
        let layout = IslandStripLayout(widgets: items, viewportWidth: viewport.size.width,
                                       dateStyle: store.data.settings.dateCardStyle ?? .flip, edgeInset: expandedInset)
        let visible = layout.visibleWidgets(offset: scrollOffset)
        VStack(spacing: 0) {
          AppScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: IslandStripLayout.spacing) {
              ForEach(items) { item in
                Group {
                  if arrangingWidgets {
                    IslandWidgetArrangement(widget: item, index: items.firstIndex(of: item) ?? 0, count: items.count,
                      move: { delta in moveWidget(item, by: delta) },
                      remove: { withAnimation(.smooth(duration: 0.3)) { store.data.settings.widgets.removeAll { $0 == item } } },
                      dragChanged: { translation in updateWidgetDrag(item, translation: translation) },
                      dragEnded: commitWidgetDrag,
                      dragCancelled: { if widgetDrag?.source == item { withAnimation(.smooth(duration: 0.3)) { widgetDrag = nil } } }) {
                        widget(item, isVisible: false)
                      }
                  } else {
                    widget(item, isVisible: active && visible.contains(item))
                  }
                }
                  .frame(width: item.islandWidth(for: store.data.settings.dateCardStyle ?? .flip), height: 112 + widgetEditorHeight)
                  .offset(x: widgetDrag?.source == item ? widgetDrag!.offset(dateStyle: store.data.settings.dateCardStyle ?? .flip) : 0)
                  .transaction { if widgetDrag?.source == item { $0.animation = nil } }
                  .zIndex(widgetDrag?.source == item ? 1 : 0)
                  .id(item).accessibilityHidden(!visible.contains(item))
              }
            }.coordinateSpace(name: "islandWidgetStrip").scrollTargetLayout()
              .animation(.smooth(duration: 0.32), value: items)
              .padding(.top, IslandStripLayout.topInset).padding(.bottom, IslandStripLayout.bottomInset)
              .frame(minWidth: max(1, viewport.size.width - 2 * layout.edgeInset), alignment: .leading)
              .background {
                if !preview {
                  MouseWheelPager(enabled: active && interactionExpanded && layout.overflows) { direction in
                    guard let target = layout.neighbor(offset: scrollOffset, direction: direction) else { return }
                    withAnimation(.smooth(duration: 0.35)) { selectedWidget = target }
                  }.frame(width: 0, height: 0)
                }
              }
          }
            .scrollPosition(id: $selectedWidget, anchor: .center).scrollDisabled(preview)
            .frame(height: IslandStripLayout.viewportHeight + widgetEditorHeight)
            .mask {
              IslandStripEdgeMask(leadingOverflow: scrollOffset,
                trailingOverflow: layout.contentWidth - viewport.size.width - scrollOffset)
            }
            .padding(.horizontal, layout.edgeInset)
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.x + $0.contentInsets.leading } action: { _, value in
              scrollOffset = value
            }
          if layout.overflows {
          HStack(spacing: 3) {
            ForEach(items) { item in
              Button {
                withAnimation(.smooth(duration: 0.35)) { selectedWidget = item }
              } label: {
                Image(systemName: item.icon).font(.system(size: 9, weight: .medium))
                  .foregroundStyle(.white.opacity(visible.contains(item) ? 1 : 0.45))
                  .frame(width: 18, height: 16)
                  .background {
                    if visible.contains(item) {
                      Circle().fill(item.color.opacity(0.85))
                    } else {
                      RoundedRectangle(cornerRadius: 4).fill(.white.opacity(0.07))
                    }
                  }
              }.buttonStyle(.plain).accessibilityLabel(item.title)
                .accessibilityIdentifier("island.navigate.\(item.rawValue)")
                .accessibilityAddTraits(visible.contains(item) ? .isSelected : []).help(item.title)
            }
          }.padding(.horizontal, 3)
            .padding(.top, IslandStripLayout.dockTopInset).padding(.bottom, IslandStripLayout.dockBottomInset)
            .background(.black.opacity(0.3), in: Capsule())
            .frame(height: IslandStripLayout.dockHeight).padding(.top, IslandStripLayout.dockGap)
          }
        }
          .onChange(of: store.data.settings.widgets) { _, items in
            if let selectedWidget, !items.contains(selectedWidget) { self.selectedWidget = items.first }
          }
          .onChange(of: selectedWidget) { _, _ in
            if editing { NSApp.keyWindow?.makeFirstResponder(nil); editing = false }
          }
      }.frame(height: stripLayout.contentHeight + widgetEditorHeight)
        .islandPageLayer(.content)
    } else if page == 1 {
      LauncherPane(store: store, catalog: model.apps, showPreview: false, scrollPagingEnabled: active && interactionExpanded && !preview,
                   quickLaunchPresentation: { launcherPresentationInUse = $0 })
        .padding(.horizontal, 38).padding(.top, 18).padding(.bottom, 20)
        .environment(\.colorScheme, .dark).foregroundStyle(Color.white).buttonStyle(PillButtonStyle())
    } else if page == 3 {
      WallpaperPane(service: model.wallpapers, typography: model.desktopTypography, presentation: { photoPickerInUse = $0 },
        pagingEnabled: active && interactionExpanded && !preview && !photoPickerInUse)
        .padding(.horizontal, 34).padding(.top, 10).padding(.bottom, 16)
    } else {
      FilesPane(store: store, compact: true, onPresentationChange: { filePreviewInUse = $0 })
        .padding(.horizontal, 34).padding(.top, 14).padding(.bottom, 16)
        .environment(\.colorScheme, .dark).foregroundStyle(Color.white).buttonStyle(PillButtonStyle())
    }
  }
  private var activitiesPresentation: Binding<Bool> { activitiesPresented ?? $showingActivities }
  private func activityPopover(expanded: Bool) -> Binding<Bool> {
    Binding(get: { interactionExpanded == expanded && activitiesPresentation.wrappedValue },
      set: { activitiesPresentation.wrappedValue = $0 })
  }
  private var compactGeometry: IslandGeometry {
    var result = geometry
    result.form = store.data.settings.islandForm ?? .attached
    return result
  }
  private var compactContent: some View {
    let geometry = compactGeometry
    return ZStack {
      Button(action: expand) { Color.clear.contentShape(Rectangle()) }
        .buttonStyle(.plain).accessibilityLabel(L("展开"))
      let selection = store.data.settings.compactItems ?? CompactSelection()
      if let item = selection.left {
        CompactItemView(item: item, store: store, metrics: metrics, weather: model.weather, side: .left).allowsHitTesting(false)
          .position(x: geometry.compactLeadingCenter, y: geometry.compactHeight / 2)
      }
      if (store.data.settings.systemActivitiesEnabled ?? true) && (activitySnapshot != nil || statusAnchorActivity != nil) {
        Button {
          statusAnchorActivity = activitySnapshot ?? statusAnchorActivity
          activitiesPresentation.wrappedValue.toggle()
        } label: {
          IslandActivityIndicator(activity: activitySnapshot ?? statusAnchorActivity)
            .frame(width: geometry.compactSideWidth, height: geometry.compactHeight, alignment: .trailing).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(L("系统状态"))
          .accessibilityIdentifier("island.systemActivities.compact")
          .popover(isPresented: activityPopover(expanded: false)) {
            IslandActivityList(activities: model.activities).appLanguage()
          }
          .position(x: geometry.compactTrailingCenter, y: geometry.compactHeight / 2)
      } else if let item = selection.right {
        CompactItemView(item: item, store: store, metrics: metrics, weather: model.weather, side: .right).allowsHitTesting(false)
          .position(x: geometry.compactTrailingCenter, y: geometry.compactHeight / 2)
      }
    }.frame(width: geometry.compactWidth, height: geometry.compactHeight)
  }
  private func toggleFromBackground() {
    guard !preview, !interactionProtected else { return }
    if interactionExpanded { collapse() } else { expand() }
  }
  private var interactionProtected: Bool { editing || fileTarget || pendingDrops > 0 || choosingApps || launcherPresentationInUse || filePreviewInUse || photoPickerInUse }
  private var autoCollapseProtected: Bool {
    // Pending file loads belong to their originating host even after expansion.
    let activeSurface = nativeContent == nil || nativeContent == interactionExpanded
    return pendingDrops > 0 || (activeSurface && (fileTarget || choosingApps || launcherPresentationInUse || choosingShortcuts || activitiesPresentation.wrappedValue || photosPresentation.wrappedValue || todoDetailsInUse || arrangingWidgets || filePreviewInUse
      || photoPickerInUse || noteFormattingInUse || shortcutRequest != nil))
  }
  private var expandedInset: CGFloat { store.data.settings.islandForm == .floating ? 16 : IslandStripLayout.inset }
  private var stripLayout: IslandStripLayout {
    IslandStripLayout(widgets: store.data.settings.widgets, viewportWidth: expandedLayoutWidth,
                      dateStyle: store.data.settings.dateCardStyle ?? .flip, edgeInset: expandedInset)
  }
  private var desiredExpandedHeight: CGFloat {
    geometry.expandedHeight(forTab: tab, stripHeight: stripLayout.contentHeight + widgetEditorHeight, launcherHasFolders: !store.data.folders.isEmpty)
  }
  var shape: IslandShape {
    let dock = tab == 0 && stripLayout.overflows
    let floating = store.data.settings.islandForm == .floating
    let compactRadius: CGFloat = floating ? geometry.compactHeight / 2 : 14
    return IslandShape(floating: floating ? 1 : 0, shoulder: geometry.compactShoulder + 4 * shapeExpansion,
      cornerRadius: compactRadius + (20 - compactRadius) * shapeExpansion,
      dockWidth: dock ? stripLayout.dockWidth * shapeExpansion : 0,
      dockHeight: dock ? IslandStripLayout.dockHeight * shapeExpansion : 0,
      dockGap: dock ? IslandStripLayout.dockGap * shapeExpansion : 0)
  }
  @ViewBuilder func widget(_ w: Widget, isVisible: Bool = true) -> some View {
    widgetContent(w, isVisible: isVisible)
      .environment(\.islandWidgetBackground, store.data.settings.effectiveIslandBackground)
  }
  @ViewBuilder private func widgetContent(_ w: Widget, isVisible: Bool) -> some View {
    switch w {
    case .weather: DateCard(style: store.data.settings.dateCardStyle ?? .flip, weather: model.weather)
    case .system: SystemWidget(metrics: metrics, style: store.data.settings.systemCardStyle ?? .bars)
    case .apps:
      QuickLaunchWidget(store: store, catalog: model.apps, choosingApps: $choosingApps)
    case .mirror:
      IslandMirror(isVisible: interactionExpanded && isVisible && !preview)
    case .todos: TodoWidget(store: store, sync: model.sync, isVisible: interactionExpanded && isVisible,
      onPresentationChange: { todoDetailsInUse = $0 })
    case .notes: NotesWidget(store: store, editing: $editing, onPresentationChange: { noteFormattingInUse = $0 })
    case .focus: FocusWidget(clock: model.focus, style: store.data.settings.focusDialStyle ?? .sunburst)
    case .photo:
      Button { photosPresentation.wrappedValue = true } label: {
        if let photo = store.data.photos.first { PhotoCard(photo: photo).id(photo.id).frame(width: 116, height: 112) }
        else { PhotoStackFace(image: nil) }
      }.buttonStyle(.plain).accessibilityLabel(L("照片")).accessibilityIdentifier("island.photos")
        .popover(isPresented: photosPresentation) {
          IslandPhotoManager(store: store, add: choosePhoto).preferredColorScheme(.dark).appLanguage()
        }
        .contextMenu { Button(L("添加照片"), systemImage: "plus", action: choosePhoto) }
    case .shortcuts:
      ShortcutsWidget(store: store, shortcuts: model.shortcuts, onRun: { shortcutWindow.close(); shortcutRequest = $0 }, onAdd: {
        choosingShortcuts = true
      }).popover(isPresented: $choosingShortcuts) {
        IslandShortcutPicker(store: store, shortcuts: model.shortcuts)
          .preferredColorScheme(.dark).appLanguage()
      }
    }
  }
  private var widgetEditorHeight: CGFloat { arrangingWidgets ? IslandWidgetEditorLayout.controlsHeight : 0 }
  private var photosPresentation: Binding<Bool> { photosPresented ?? $showingPhotos }
  private func moveWidget(_ item: Widget, by delta: Int) {
    guard widgetDrag == nil, let index = store.data.settings.widgets.firstIndex(of: item),
      store.data.settings.widgets.indices.contains(index + delta) else { return }
    withAnimation(.smooth(duration: 0.32)) { store.data.settings.widgets.swapAt(index, index + delta) }
  }
  private func updateWidgetDrag(_ item: Widget, translation: CGFloat) {
    if widgetDrag == nil { widgetDrag = WidgetOrderDraft(source: item, items: store.data.settings.widgets) }
    guard widgetDrag?.source == item else { return }
    widgetDrag?.update(translation, dateStyle: store.data.settings.dateCardStyle ?? .flip)
  }
  private func commitWidgetDrag() {
    guard let draft = widgetDrag else { return }
    withAnimation(.smooth(duration: 0.32)) {
      if store.data.settings.widgets == draft.original { store.data.settings.widgets = draft.order }
      widgetDrag = nil
    }
  }
  private func choosePhoto() {
    photoPickerInUse = true
    protected?(true)
    defer { photoPickerInUse = false; protected?(autoCollapseProtected) }
    store.choosePhotos(aboveIsland: true)
  }

}

struct ShortcutWidgetStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.contentShape(Capsule())
      .brightness(configuration.isPressed ? 0.08 : 0)
      .scaleEffect(configuration.isPressed ? 0.97 : 1)
      .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
      .modifier(HoverFeedback())
  }
}

struct IslandMirror: View {
  var isVisible: Bool
  @StateObject private var camera = Camera()
  private let cornerRadius: CGFloat = 16
  var body: some View {
    Button {
      guard isVisible else { return }
      if camera.active || camera.starting { camera.stop() }
      else { camera.start() }
    } label: {
      ZStack(alignment: .topTrailing) {
        if camera.active && isVisible {
          CameraPreview(
            previewLayer: camera.previewLayer,
            cornerRadius: cornerRadius - IslandWidgetMetrics.inset
          ).allowsHitTesting(false)
          Image(systemName: "xmark").font(.system(size: 7, weight: .bold))
            .foregroundStyle(.white).frame(width: 16, height: 16)
            .background(.black.opacity(0.5), in: Circle()).padding(6)
        } else {
          VStack(spacing: 9) {
            if camera.starting { ProgressView().controlSize(.small).frame(height: 36) }
            else {
              Image(systemName: camera.error == nil ? "camera.fill" : "exclamationmark.triangle")
                .font(.system(size: 22)).foregroundStyle(.white.opacity(0.7)).frame(height: 36)
            }
            Text(camera.error ?? L("镜子")).font(.system(size: camera.error == nil ? 9 : 8))
              .foregroundStyle(.gray).multilineTextAlignment(.center).lineLimit(3)
          }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
      }.frame(width: 104, height: IslandWidgetMetrics.contentHeight)
        .padding(IslandWidgetMetrics.inset).frame(width: 120, height: IslandWidgetMetrics.height)
        .background(.white.opacity(0.02))
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
    }.buttonStyle(.plain).modifier(HoverFeedback())
      .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
      .help(camera.error ?? L(camera.active || camera.starting ? "关闭镜子" : "开启摄像头"))
      .accessibilityLabel(L(camera.active || camera.starting ? "关闭镜子" : "镜子"))
      .accessibilityValue(camera.error ?? (camera.active ? L("开启") : ""))
      .onChange(of: isVisible) { _, visible in if !visible { camera.stop() } }
      .onDisappear { camera.stop() }
  }
}

struct QuickLaunchWidget: View {
  @ObservedObject var store: Store
  @ObservedObject var catalog: AppCatalog
  @Binding var choosingApps: Bool
  private var favorites: [ApplicationItem] {
    store.data.favoriteApps.compactMap { id in catalog.apps.first { $0.id == id } }
  }
  var body: some View {
    AppScrollView(showsIndicators: false) {
      LazyVGrid(columns: Array(repeating: GridItem(.fixed(48), spacing: 4), count: 3), spacing: 4) {
        ForEach(favorites) { app in
          Button { catalog.open(app) } label: {
            Image(nsImage: app.icon).resizable().scaledToFit().frame(width: 44, height: 44)
              .frame(width: 48, height: 46)
              .background(.white.opacity(0.015), in: RoundedRectangle(cornerRadius: 11))
          }.buttonStyle(QuickLaunchTileStyle()).help(app.name).accessibilityLabel(app.name)
            .contextMenu {
              Button(L("移出快捷启动")) { store.data.favoriteApps.removeAll { $0 == app.id } }
            }
        }
        Button { choosingApps = true } label: {
          Image(systemName: "plus").font(.system(size: 16, weight: .light)).foregroundStyle(.white.opacity(0.5))
            .frame(width: 48, height: 46)
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(.white.opacity(0.25),
              style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: [1, 3])))
        }.buttonStyle(QuickLaunchTileStyle()).help(L("加入快捷启动")).accessibilityLabel(L("加入快捷启动"))
      }
    }.frame(width: 152, height: IslandWidgetMetrics.contentHeight).padding(IslandWidgetMetrics.inset).frame(width: 168, height: IslandWidgetMetrics.height)
      .accessibilityElement(children: .contain).accessibilityLabel(L("快捷启动"))
      .popover(isPresented: $choosingApps) {
        QuickLaunchPicker(store: store, catalog: catalog, isPresented: $choosingApps)
          .environment(\.colorScheme, .dark)
      }
  }
}
private struct QuickLaunchTileStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.contentShape(RoundedRectangle(cornerRadius: 11))
      .scaleEffect(configuration.isPressed ? 0.94 : 1)
      .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
      .modifier(HoverSurface(radius: 11))
  }
}

struct IslandControlStyle: ButtonStyle {
  var selected = false
  var size: CGFloat = 22
  @Environment(\.isEnabled) private var enabled
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.font(.system(size: 9, weight: .medium)).frame(width: size, height: size)
      .foregroundStyle(selected ? Color.white : .white.opacity(0.65))
      .background(.white.opacity(selected ? 0.13 : configuration.isPressed ? 0.10 : 0.025), in: RoundedRectangle(cornerRadius: 8))
      .scaleEffect(configuration.isPressed ? 0.94 : 1)
      .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
      .opacity(enabled ? 1 : 0.3).modifier(HoverFeedback())
  }
}

struct CPURing: View {
  @ObservedObject var metrics: Metrics
  private var usage: Double { min(100, max(0, metrics.cpu)) }
  private var color: Color { cpuLoadColor(usage) }
  var body: some View {
    ZStack {
      Circle().strokeBorder(.white.opacity(0.14), lineWidth: 2)
      Circle().inset(by: 1).trim(from: 0, to: usage / 100).stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round))
        .rotationEffect(.degrees(-90)).animation(.easeOut(duration: 0.35), value: usage)
      VStack(spacing: 0) {
        Text("CPU").font(.system(size: 5, weight: .medium)).foregroundStyle(.white.opacity(0.65))
        Text("\(Int(usage))%").font(.system(size: 7, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.78).frame(width: 17)
      }
    }.frame(width: 22, height: 22).help("CPU · \(Int(usage))%")
      .accessibilityElement(children: .ignore).accessibilityLabel("CPU").accessibilityValue("\(Int(usage))%")
  }
}
