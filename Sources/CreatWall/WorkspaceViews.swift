import AppKit
import QuickLookUI
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

struct TaskEditor: View {
  @Environment(\.dismiss) private var dismiss
  @ObservedObject var store: Store
  @State var task: TaskItem
  @State var isNew: Bool
  var closeAction: (() -> Void)? = nil
  @State private var original: TaskItem?
  @State private var dated = false
  @State private var more = false
  @State private var datePickerOpen = false
  @FocusState private var titleFocused: Bool
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 12) {
        BadgeIcon(page: .todos, size: 40)
        VStack(alignment: .leading, spacing: 3) {
          Text(isNew ? L("添加任务") : L("编辑任务")).font(.system(size: 18, weight: .bold))
          Text(L("把想做的事，安排进每一天。")).font(.system(size: 12)).foregroundStyle(.secondary)
        }
      }.padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 16)
      AppScrollView {
        VStack(alignment: .leading, spacing: 17) {
          TextField(L("输入任务名称"), text: $task.title).textFieldStyle(SoftFieldStyle()).focused($titleFocused)
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(titleFocused ? Style.blue : .clear, lineWidth: 1.2))
          HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
              fieldLabel(L("状态"))
              ChoiceMenu(title: L("状态"), selection: $task.status, options: [(0, L("待处理")), (1, L("进行中")), (2, L("已完成"))])
            }
            VStack(alignment: .leading, spacing: 6) {
              fieldLabel(L("重要程度"))
              ChoiceMenu(title: L("重要程度"), selection: $task.priority, options: [(0, L("普通")), (5, L("重要")), (1, L("紧急"))])
            }
          }
          VStack(alignment: .leading, spacing: 9) {
            fieldLabel(L("排期"))
            PillSegment(title: L("安排日期与时间"), selection: $dated, options: [(false, L("不设日期")), (true, L("指定时间"))])
            if dated {
              HStack(spacing: 10) {
                Button { datePickerOpen = true } label: {
                  HStack(spacing: 7) {
                    Image(systemName: "calendar")
                    Text((task.due ?? Date()).appCalendarDate()).monospacedDigit()
                    Spacer(minLength: 5)
                    Image(systemName: "chevron.down").font(.system(size: 8))
                  }
                }.buttonStyle(ToolbarButtonStyle(selected: datePickerOpen)).popover(isPresented: $datePickerOpen) {
                  VStack(spacing: 14) {
                    CalendarGrid(selected: Binding(get: { task.due ?? Date() }, set: { day in
                      let calendar = Localization.calendar
                      let time = calendar.dateComponents([.hour, .minute], from: task.due ?? Date())
                      task.due = calendar.date(bySettingHour: time.hour ?? 9, minute: time.minute ?? 0, second: 0, of: day)
                    }))
                    HStack { Spacer(); Button(L("完成")) { datePickerOpen = false }.buttonStyle(PillButtonStyle(primary: true)) }
                  }.padding(18).frame(width: 300).background(Color.white).preferredColorScheme(.light).appLanguage()
                }
                HStack(spacing: 7) {
                  Image(systemName: "clock").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                  TaskTimePicker(selection: Binding(get: { task.due ?? Date() }, set: { task.due = $0 }))
                    .frame(width: 105)
                }.padding(.horizontal, 12).frame(height: 32)
                  .background(.white.opacity(0.85), in: RoundedRectangle(cornerRadius: 9))
                  .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.black.opacity(0.035), lineWidth: 0.7))
              }
              HStack(spacing: 5) {
                ForEach(0..<3) { i in
                  Button([L("今天"), L("明天"), L("下周")][i]) {
                    task.due = Localization.calendar.date(byAdding: .day, value: [0, 1, 7][i], to: Date())
                  }
                }
              }
            }
          }
          VStack(alignment: .leading, spacing: 6) {
            fieldLabel(L("分类"))
            TextField(L("分类，如工作、生活"), text: $task.category).textFieldStyle(SoftFieldStyle())
          }
          VStack(alignment: .leading, spacing: 6) {
            fieldLabel(L("标签，以逗号分隔"))
            TextField(L("标签，以逗号分隔"), text: $task.tags).textFieldStyle(SoftFieldStyle())
          }
          DottedDivider(inset: 0)
          DisclosureGroup(L("更多选项与备注"), isExpanded: $more) {
            VStack(alignment: .leading, spacing: 12) {
              AppTextEditor(text: $task.notes).font(.system(size: 13)).scrollContentBackground(.hidden)
                .padding(.vertical, 8).frame(height: 110).background(.white, in: RoundedRectangle(cornerRadius: 10))
              Text(L("系统同步在同步设置中主动启用。删除本地任务不会删除系统日程。远端删除的项目不会自动重建。"))
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.padding(.top, 10)
          }.font(.system(size: 12)).foregroundStyle(.secondary)
        }.padding(.horizontal, 20).padding(.vertical, 3).padding(.bottom, 12)
      }
      HStack {
        Button(L("取消")) { closeEditor() }.keyboardShortcut(.cancelAction)
        Spacer()
        Button(isNew ? L("添加任务") : L("保存")) {
          if !dated { task.due = nil }
          if let original { store.saveTask(task, original: original, isNew: isNew) }
          closeEditor()
        }.buttonStyle(PillButtonStyle(primary: true))
          .disabled(task.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).keyboardShortcut(.defaultAction)
      }.padding(20)
    }.background(Color(white: 0.985), in: RoundedRectangle(cornerRadius: 20)).padding(10)
      .frame(width: 500, height: min(600, (NSScreen.main?.visibleFrame.height ?? 800) - 100))
      .background(Style.card).font(.system(size: 13)).buttonStyle(PillButtonStyle()).appLanguage()
      .onAppear { if original == nil { original = task; dated = task.due != nil }; titleFocused = true }
      .onChange(of: dated) { _, enabled in if enabled && task.due == nil { task.due = Date() } }
  }
  private func closeEditor() { if let closeAction { closeAction() } else { dismiss() } }
  func fieldLabel(_ title: String) -> some View { Text(title).font(.system(size: 11)).foregroundStyle(.secondary) }
}
private struct TaskTimePicker: NSViewRepresentable {
  @Binding var selection: Date
  func makeCoordinator() -> Coordinator { Coordinator(selection: $selection) }
  func makeNSView(context: Context) -> NSDatePicker {
    let picker = NSDatePicker()
    picker.datePickerStyle = .textFieldAndStepper
    picker.datePickerElements = .hourMinute
    picker.datePickerMode = .single
    picker.isBordered = false
    picker.isBezeled = false
    picker.drawsBackground = false
    picker.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    picker.textColor = .labelColor
    picker.setAccessibilityLabel(L("指定时间"))
    picker.target = context.coordinator
    picker.action = #selector(Coordinator.changed(_:))
    picker.isContinuous = true
    return picker
  }
  func updateNSView(_ picker: NSDatePicker, context: Context) {
    context.coordinator.selection = $selection
    picker.locale = Localization.locale
    picker.calendar = Localization.calendar
    if picker.dateValue != selection { picker.dateValue = selection }
  }
  final class Coordinator: NSObject {
    var selection: Binding<Date>
    init(selection: Binding<Date>) { self.selection = selection }
    @objc func changed(_ picker: NSDatePicker) { selection.wrappedValue = picker.dateValue }
  }
}
struct TodoPane: View {
  @ObservedObject var store: Store
  @ObservedObject var sync: CalendarSync
  @State private var query = ""
  @State private var editor: TaskItem?
  @State private var showSync = false
  @State private var selected = Date()
  @State private var showCalendar = false
  @State private var sort = 0
  @State private var pickedDate = false
  var tasks: [TaskItem] {
    store.data.tasks.filter {
      (query.isEmpty || ($0.title + $0.notes + $0.tags + $0.category).localizedCaseInsensitiveContains(query))
        && (!pickedDate || $0.due.map { Localization.calendar.isDate($0, inSameDayAs: selected) } == true)
    }.sorted {
      sort == 1 ? ($0.priority == 0 ? 10 : $0.priority) < ($1.priority == 0 ? 10 : $1.priority)
        : ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture)
    }
  }
  var body: some View {
    GeometryReader { geometry in
      AppScrollView {
      VStack(spacing: 14) {
        HStack(spacing: 9) {
          CapsuleSearch(title: L("搜索任务"), text: $query).frame(maxWidth: 340)
          Spacer(minLength: 0)
          Button { showSync = true } label: { Image(systemName: "arrow.triangle.2.circlepath") }
            .buttonStyle(CircleButtonStyle()).help(L("同步设置")).accessibilityLabel(L("同步设置"))
          Button(L("添加任务"), systemImage: "plus") { editor = TaskItem(title: "") }.buttonStyle(PillButtonStyle(primary: true))
        }
        HStack(spacing: 9) {
          ChoiceMenu(title: L("仅所选日期"), selection: $pickedDate,
            options: [(false, L("全部")), (true, L("仅所选日期"))], symbol: "line.3.horizontal.decrease", height: 32).frame(width: 142)
          ChoiceMenu(title: L("排序"), selection: $sort,
            options: [(0, L("按排期")), (1, L("按重要程度"))], symbol: "arrow.down.to.line", height: 32).frame(width: 142)
          Spacer(minLength: 0)
          Button { showCalendar.toggle() } label: {
            HStack(spacing: 6) {
              Image(systemName: "calendar")
              Text(pickedDate ? selected.appCalendarDate() : L("日历")).monospacedDigit().lineLimit(1)
              Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
            }
          }.buttonStyle(ToolbarButtonStyle(selected: pickedDate || showCalendar)).popover(isPresented: $showCalendar, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 14) {
              CalendarGrid(selected: $selected, tasks: store.data.tasks)
              DottedDivider(inset: 0)
              AppScrollView { calendarTasks.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 3) }.frame(height: 100)
              HStack {
                Button(L("全部")) { pickedDate = false; showCalendar = false }
                Spacer()
                Button(L("完成")) { showCalendar = false }.buttonStyle(PillButtonStyle(primary: true))
              }
            }.padding(18).frame(width: 326).background(Color.white).foregroundStyle(Color.primary)
              .preferredColorScheme(.light).buttonStyle(PillButtonStyle()).appLanguage()
          }
          Text("\(tasks.count)").font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(.secondary)
            .padding(.horizontal, 9).frame(height: 24).background(.white.opacity(0.7), in: Capsule())
            .help(L("{0} 项任务", tasks.count))
        }.padding(10).background(Style.card, in: RoundedRectangle(cornerRadius: 14))
        AppScrollView(.horizontal) {
          HStack(alignment: .top, spacing: 12) {
            ForEach(0..<3) { status in
              taskColumn(status).frame(width: max(180, (geometry.size.width - 24) / 3))
            }

          }.padding(.vertical, 4).frame(height: max(260, geometry.size.height - 118))
        }
      }.padding(.bottom, 4)
      }
    }.onChange(of: selected) { _, _ in pickedDate = true }.sheet(item: $editor) { task in
      TaskEditor(store: store, task: task, isNew: !store.data.tasks.contains(where: { $0.id == task.id }))
    }.sheet(isPresented: $showSync) { SyncPane(store: store, sync: sync) }
  }
  var calendarTasks: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(selected.appCalendarDate()).font(.system(size: 12, weight: .semibold)).monospacedDigit()
      let daily = store.data.tasks.filter { $0.due.map { Localization.calendar.isDate($0, inSameDayAs: selected) } ?? false }
      if daily.isEmpty { Text(L("暂无待办事项")).font(.system(size: 11)).foregroundStyle(.secondary) }
      ForEach(daily) { t in
        Button(t.title) { editor = t }.buttonStyle(.plain).font(.system(size: 12)).multilineTextAlignment(.leading)
      }
    }
  }
  func taskColumn(_ status: Int) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 7) {
        Circle().fill(status == 0 ? .gray : status == 1 ? .blue : .green).frame(width: 6, height: 6)
        Text([L("待处理"), L("进行中"), L("已完成")][status]).font(.system(size: 12, weight: .semibold))
        Text("\(tasks.filter { $0.status == status }.count)").font(.system(size: 11)).foregroundStyle(.secondary)
        Spacer()
        Button { editor = TaskItem(title: "", status: status) } label: { Image(systemName: "plus") }
          .buttonStyle(.plain).help(L("添加任务"))
      }.padding(14)
      DottedDivider(inset: 14).padding(.trailing, 14)
      AppScrollView {
        LazyVStack(spacing: 9) {
          ForEach(tasks.filter { $0.status == status }) { task in taskCard(task) }
          if tasks.filter({ $0.status == status }).isEmpty {
            Text(L("拖动任务到这里")).font(.system(size: 11)).foregroundStyle(.tertiary)
              .frame(maxWidth: .infinity, minHeight: 120)
          }
        }.padding(10)
      }
    }.frame(maxHeight: .infinity, alignment: .top).background(Style.card, in: RoundedRectangle(cornerRadius: 16))
      .dropDestination(for: String.self) { values, _ in
        guard let id = values.first, let i = store.data.tasks.firstIndex(where: { $0.id.uuidString == id }) else { return false }
        store.data.tasks[i].status = status; store.data.tasks[i].modified = Date(); return true
      }
  }
  func taskCard(_ t: TaskItem) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .top, spacing: 7) {
        Button {
          if let i = store.data.tasks.firstIndex(where: { $0.id == t.id }) {
            store.data.tasks[i].status = t.status == 2 ? 0 : 2; store.data.tasks[i].modified = Date()
          }
        } label: { Image(systemName: t.status == 2 ? "checkmark.circle.fill" : "circle").foregroundStyle(t.status == 2 ? .green : .gray) }.buttonStyle(.plain)
        Button { editor = t } label: {
          Text(t.title).font(.system(size: 12, weight: .medium)).strikethrough(t.status == 2)
            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            .multilineTextAlignment(.leading)
        }.buttonStyle(.plain)
      }
      if let d = t.due {
        Text(d.appFormatted(date: .abbreviated, time: .shortened)).font(.system(size: 10))
          .foregroundStyle(d < Date() && t.status != 2 ? .red : .secondary)
      }
      if !t.category.isEmpty { Text(t.category).font(.system(size: 10)).foregroundStyle(Style.blue).lineLimit(2) }
    }.padding(12).frame(maxWidth: .infinity, alignment: .leading).background(.white, in: RoundedRectangle(cornerRadius: 11))
      .shadow(color: .black.opacity(0.035), radius: 2, y: 1).contentShape(Rectangle()).onTapGesture { editor = t }
      .draggable(t.id.uuidString).contextMenu {
        Button(L("编辑")) { editor = t }
        Button(L("删除本地任务"), role: .destructive) { store.removeTask(t.id) }
        Text(L("不会删除系统日历或提醒事项"))
      }
  }
}
struct SyncPane: View {
  @Environment(\.dismiss) var dismiss
  @ObservedObject var store: Store
  @ObservedObject var sync: CalendarSync
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 12) {
        SymbolBadge(symbol: "arrow.triangle.2.circlepath", color: Style.blue, size: 40)
        VStack(alignment: .leading, spacing: 3) {
          Text(L("同步设置")).font(.system(size: 18, weight: .bold))
          Text(L("连接系统提醒事项与日历")).font(.system(size: 12)).foregroundStyle(.secondary)
        }
      }.padding(24)
      AppScrollView {
        VStack(alignment: .leading, spacing: 24) {
          GroupCard(L("提醒事项")) {
            SettingsRow(L("提醒事项"), icon: "checklist", color: .orange) {
              Button(sync.reminderPermission ? L("已授权 · 重新检查") : L("授权提醒事项")) { sync.authorize(true) }
            }
            DottedDivider()
            SettingsRow(L("目标列表"), icon: "list.bullet", color: .orange) {
              ChoiceMenu(title: L("目标列表"), selection: $store.data.reminderCalendar,
                options: [("", L("请选择"))] + sync.lists.map { ($0.calendarIdentifier, $0.title) }).frame(width: 180)
            }
            DottedDivider()
            SettingToggle(title: L("启用提醒事项同步"), icon: "arrow.triangle.2.circlepath", isOn: $store.data.remindersEnabled)
              .disabled(!sync.reminderPermission || store.data.reminderCalendar.isEmpty)
          }
          GroupCard(L("日历事件")) {
            SettingsRow(L("日历事件"), icon: "calendar", color: .red) {
              Button(sync.calendarPermission ? L("已授权 · 重新检查") : L("授权日历")) { sync.authorize(false) }
            }
            DottedDivider()
            SettingsRow(L("目标日历"), icon: "calendar", color: .red) {
              ChoiceMenu(title: L("目标日历"), selection: $store.data.eventCalendar,
                options: [("", L("请选择"))] + sync.calendars.map { ($0.calendarIdentifier, $0.title) }).frame(width: 180)
            }
            DottedDivider()
            SettingToggle(title: L("启用日历同步"), icon: "arrow.triangle.2.circlepath", isOn: $store.data.eventsEnabled)
              .disabled(!sync.calendarPermission || store.data.eventCalendar.isEmpty)
          }
          Text(L("仅在点击同步时读写所选列表及已绑定项目。新日历事件为30分钟。完成任务保留日历事件；删除本地任务不删除系统内容。建议选择专用空列表，所选目标中的项目会导入本地。"))
            .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
          if !sync.message.isEmpty { Text(sync.message).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true) }
        }.padding(.horizontal, 24).padding(.bottom, 12)
      }
      HStack {
        Button(L("完成")) { dismiss() }.keyboardShortcut(.cancelAction)
        Spacer()
        Button(sync.busy ? L("同步中…") : L("立即同步")) { sync.synchronize() }.buttonStyle(PillButtonStyle(primary: true)).disabled(sync.busy)
      }.padding(24)
    }.frame(width: 580, height: min(650, (NSScreen.main?.visibleFrame.height ?? 800) - 100))
      .background(Color(white: 0.99)).font(.system(size: 13)).buttonStyle(PillButtonStyle()).appLanguage()
      .onAppear { sync.refreshTargets() }
  }
}
struct NotesPane: View {
  @ObservedObject var store: Store
  private let showTasksInWorkbench: Bool
  @State private var clips: Bool

  init(store: Store, initiallyShowsClips: Bool = false, showTasksInWorkbench: Bool = true) {
    self.store = store
    self.showTasksInWorkbench = showTasksInWorkbench
    _clips = State(initialValue: initiallyShowsClips)
  }

  var body: some View {
    GeometryReader { geometry in
      VStack(spacing: 14) {
        HStack(spacing: 8) {
          PillSegment(title: L("内容"), selection: $clips, options: [(false, L("临时笔记")), (true, L("摘录"))]).frame(width: 176)
          Spacer(minLength: 0)
          Button(L("从剪贴板摘录")) {
            if let text = NSPasteboard.general.string(forType: .string) { store.addNote(clip: true, text: text); clips = true }
          }
          Button(L("新增"), systemImage: "plus") { store.addNote(clip: clips) }.buttonStyle(PillButtonStyle(primary: true))
        }
        HStack(alignment: .top, spacing: 12) {
          AppScrollView {
            LazyVStack(spacing: 6) {
              if store.data.notes.filter({ $0.isClip == clips }).isEmpty {
                Text(L("还没有写下内容")).font(.system(size: 11)).foregroundStyle(.tertiary).padding(.vertical, 24)
              }
              ForEach(store.data.notes.filter { $0.isClip == clips }) { n in
                Button { store.selectedNote = n.id } label: {
                  VStack(alignment: .leading, spacing: 6) {
                    Text(n.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Text(n.text.isEmpty ? L("还没有写下内容") : n.text).font(.system(size: 11)).lineLimit(2).foregroundStyle(.secondary)
                  }.padding(11).frame(maxWidth: .infinity, alignment: .leading)
                    .background(store.selectedNote == n.id ? Style.blue.opacity(0.09) : Color.white.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(store.selectedNote == n.id ? Style.blue.opacity(0.18) : .clear, lineWidth: 0.7))
                }.buttonStyle(.plain)
              }
            }.padding(8)
          }.frame(width: min(220, geometry.size.width * 0.29)).background(Style.card, in: RoundedRectangle(cornerRadius: 15))
          if let id = store.selectedNote, let i = store.data.notes.firstIndex(where: { $0.id == id }) {
            let note = store.noteBinding(for: store.data.notes[i])
            VStack(spacing: 12) {
              TextField(L("标题"), text: note.title).font(.system(size: 20, weight: .bold)).textFieldStyle(.plain)
              DottedDivider(inset: 0)
              RichEditor(note: note).id(id).frame(maxHeight: .infinity)
              DottedDivider(inset: 0)
              HStack {
                Button(L("转为待办")) { store.noteToTask(id, showTasksInWorkbench: showTasksInWorkbench) }
                Spacer()
                Button(L("删除笔记"), role: .destructive) { store.data.notes.removeAll { $0.id == id }; store.selectedNote = nil }
              }
            }.padding(18).frame(maxWidth: .infinity).background(.white, in: RoundedRectangle(cornerRadius: 15))
              .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(.gray.opacity(0.1), lineWidth: 0.7))
          } else {
            EmptyContent(icon: "note.text", title: L("还没有写下任何笔记"), detail: L("新建一页，记下一点此刻想到的内容。"))
              .frame(maxHeight: .infinity).background(Style.card, in: RoundedRectangle(cornerRadius: 15))
          }
        }.frame(maxHeight: .infinity)
      }
    }.onAppear { selectFirstNoteIfNeeded() }.onChange(of: clips) { _, _ in
      store.selectedNote = store.data.notes.first(where: { $0.isClip == clips })?.id
    }.onChange(of: store.data.notes.map(\.id)) { _, _ in selectFirstNoteIfNeeded() }
  }
  func selectFirstNoteIfNeeded() {
    if !store.data.notes.contains(where: { $0.id == store.selectedNote && $0.isClip == clips }) {
      store.selectedNote = store.data.notes.first(where: { $0.isClip == clips })?.id
    }
  }
}
struct RichEditor: NSViewRepresentable {
  @Binding var note: NoteItem
  var compact = false
  var onEditing: (() -> Void)?
  var onExpand: (() -> Void)?
  var onEditingEnded: (() -> Void)?
  var onPresentationChange: ((Bool) -> Void)?
  class Coordinator: NSObject, NSTextViewDelegate, NSWindowDelegate {
    var owner: RichEditor
    weak var editor: NSTextView?
    static weak var colorOwner: Coordinator?
    private var colorRange: NSRange?
    var applying = false
    var buttons: [Int: NSButton] = [:]
    private var storageObserver: NSObjectProtocol?
    private var appliedText: String?
    private var appliedRTF: Data?
    init(_ owner: RichEditor) { self.owner = owner }
    deinit { if let storageObserver { NotificationCenter.default.removeObserver(storageObserver) } }
    func observeStorage() {
      stopObservingStorage()
      guard let storage = editor?.textStorage else { return }
      storageObserver = NotificationCenter.default.addObserver(
        forName: NSTextStorage.didProcessEditingNotification, object: storage, queue: .main
      ) { [weak self] _ in
        guard let self, !self.applying else { return }
        // Undo can change attributes without NSTextViewDelegate.textDidChange.
        // Wait until TextKit has settled both storage and the selection.
        DispatchQueue.main.async { [weak self] in self?.persist(); self?.updateToolbar() }
      }
    }
    func stopObservingStorage() {
      if let storageObserver { NotificationCenter.default.removeObserver(storageObserver) }
      storageObserver = nil
    }
    func persist() {
      guard !applying, let editor, !editor.hasMarkedText() else { return }
      var note = owner.note
      note.text = editor.string
      note.rtf = editor.rtf(from: NSRange(location: 0, length: editor.textStorage?.length ?? 0))
      appliedText = note.text
      appliedRTF = note.rtf
      guard owner.note.text != note.text || owner.note.rtf != note.rtf else { return }
      owner.note = note
    }
    func applyNote() {
      guard let editor, appliedText != owner.note.text || appliedRTF != owner.note.rtf else { return }
      applying = true
      let selection = editor.selectedRange()
      if let rtf = owner.note.rtf, let value = NSAttributedString(rtf: rtf, documentAttributes: nil) {
        editor.textStorage?.setAttributedString(value)
      } else {
        editor.string = owner.note.text
      }
      let length = editor.textStorage?.length ?? 0
      let location = min(selection.location, length)
      editor.setSelectedRange(NSRange(location: location, length: min(selection.length, length - location)))
      appliedText = owner.note.text
      appliedRTF = owner.note.rtf
      applying = false
      updateToolbar()
    }
    @objc func expand(_ sender: NSButton) { releaseColors(); owner.onExpand?() }
    @objc func finishEditing(_ sender: Any?) {
      editor?.unmarkText()
      persist()
      releaseColors()
      editor?.window?.makeFirstResponder(nil)
      owner.onEditingEnded?()
    }
    @objc func showColors(_ sender: NSButton) {
      guard let editor else { return }
      Self.colorOwner?.releaseColors()
      focusEditor()
      colorRange = editor.selectedRange()
      let panel = NSColorPanel.shared
      panel.setTarget(nil)
      panel.setAction(nil)
      panel.color = (currentAttributes().first?[.foregroundColor] as? NSColor) ?? .labelColor
      Self.colorOwner = self
      owner.onPresentationChange?(true)
      panel.delegate = self
      panel.setTarget(self)
      panel.setAction(#selector(panelColorChanged(_:)))
      panel.isContinuous = true
      owner.onEditing?()
      panel.orderFront(nil)
      updateToolbar()
    }
    @objc func panelColorChanged(_ panel: NSColorPanel) {
      guard Self.colorOwner === self, let editor else { return }
      if let range = colorRange, NSMaxRange(range) <= (editor.textStorage?.length ?? 0) { editor.setSelectedRange(range) }
      applyColor(panel.color)
    }
    func windowWillClose(_ notification: Notification) {
      if Self.colorOwner === self { releaseColors() }
    }
    func releaseColors() {
      guard Self.colorOwner === self else { return }
      let panel = NSColorPanel.shared
      panel.setTarget(nil)
      panel.setAction(nil)
      panel.delegate = nil
      panel.orderOut(nil)
      Self.colorOwner = nil
      owner.onPresentationChange?(false)
      updateToolbar()
      owner.onEditingEnded?()
    }
    func focusEditor() {
      owner.onEditing?()
      editor?.window?.makeKey()
      if let editor { editor.window?.makeFirstResponder(editor) }
    }
    func currentAttributes() -> [[NSAttributedString.Key: Any]] {
      guard let editor, let storage = editor.textStorage else { return [] }
      let range = editor.selectedRange()
      if range.length == 0 { return [editor.typingAttributes] }
      var result: [[NSAttributedString.Key: Any]] = []
      storage.enumerateAttributes(in: range) { attributes, _, _ in result.append(attributes) }
      return result
    }
    func font(in attributes: [NSAttributedString.Key: Any]) -> NSFont {
      (attributes[.font] as? NSFont) ?? editor?.font ?? .systemFont(ofSize: owner.compact ? 11 : 14)
    }
    func isItalic(_ attributes: [NSAttributedString.Key: Any]) -> Bool {
      NSFontManager.shared.traits(of: font(in: attributes)).contains(.italicFontMask)
        || (attributes[.obliqueness] as? NSNumber)?.doubleValue ?? 0 != 0
    }
    func state(_ values: [Bool]) -> NSControl.StateValue {
      guard values.contains(true) else { return .off }
      return values.allSatisfy { $0 } ? .on : .mixed
    }
    func paragraphRanges() -> [NSRange] {
      guard let editor else { return [] }
      let source = editor.string as NSString
      let affected = source.paragraphRange(for: editor.selectedRange())
      var ranges: [NSRange] = []
      var location = affected.location
      repeat {
        let range = source.paragraphRange(for: NSRange(location: location, length: 0))
        ranges.append(range)
        location = NSMaxRange(range)
        if range.length == 0 { break }
      } while location < NSMaxRange(affected)
      return ranges
    }
    func updateToolbar() {
      guard let editor else { return }
      let attributes = currentAttributes()
      let manager = NSFontManager.shared
      let states: [Int: NSControl.StateValue] = [
        0: state(attributes.map { manager.traits(of: font(in: $0)).contains(.boldFontMask) }),
        1: state(attributes.map { isItalic($0) }),
        2: state(attributes.map { ($0[.underlineStyle] as? Int ?? 0) != 0 }),
        3: state(paragraphRanges().map { (editor.string as NSString).substring(with: $0).hasPrefix("• ") }),
        4: state(attributes.map { ($0[.backgroundColor] as? NSColor)?.alphaComponent ?? 0 > 0 }),
        5: Self.colorOwner === self ? .on : .off,
      ]
      for (tag, button) in buttons {
        let selected = states[tag] ?? .off
        button.state = selected
        button.contentTintColor = selected == .off ? .secondaryLabelColor : .controlAccentColor
        button.layer?.backgroundColor = selected == .off ? NSColor.clear.cgColor
          : NSColor.controlAccentColor.withAlphaComponent(selected == .mixed ? 0.10 : 0.22).cgColor
      }
      if let color = attributes.first?[.foregroundColor] as? NSColor,
         let rgb = color.usingColorSpace(.deviceRGB),
         max(rgb.redComponent, rgb.greenComponent, rgb.blueComponent) - min(rgb.redComponent, rgb.greenComponent, rgb.blueComponent) > 0.05 {
        buttons[5]?.contentTintColor = color
      }
    }
    func changeAttributes(_ transform: (inout [NSAttributedString.Key: Any]) -> Void) {
      guard let editor, let storage = editor.textStorage else { return }
      let range = editor.selectedRange()
      if range.length == 0 {
        var attributes = editor.typingAttributes
        transform(&attributes)
        editor.typingAttributes = attributes
      } else {
        // AppKit captures the attributed undo payload here, including removals.
        guard editor.shouldChangeText(in: range, replacementString: nil) else { return }
        var runs: [(NSRange, [NSAttributedString.Key: Any])] = []
        storage.enumerateAttributes(in: range) { attributes, run, _ in runs.append((run, attributes)) }
        storage.beginEditing()
        for (run, original) in runs {
          var attributes = original
          transform(&attributes)
          storage.setAttributes(attributes, range: run)
        }
        storage.endEditing()
        editor.didChangeText()
        persist()
      }
      updateToolbar()
    }
    func applyColor(_ color: NSColor) {
      changeAttributes { $0[.foregroundColor] = color }
    }
    func textDidEndEditing(_ notification: Notification) {
      persist()
      if Self.colorOwner !== self { owner.onEditingEnded?() }
    }
    func textDidBeginEditing(_ notification: Notification) { owner.onEditing?(); updateToolbar() }
    func textDidChange(_ notification: Notification) { persist(); updateToolbar() }
    func textViewDidChangeSelection(_ notification: Notification) { updateToolbar() }
    func textViewDidChangeTypingAttributes(_ notification: Notification) { updateToolbar() }
    @objc func format(_ sender: NSButton) {
      guard let editor else { return }
      focusEditor()
      if sender.tag == 3 { toggleBullets(); return }
      if sender.tag == 5 { showColors(sender); return }
      let attributes = currentAttributes()
      switch sender.tag {
      case 0, 1:
        let manager = NSFontManager.shared
        let trait: NSFontTraitMask = sender.tag == 0 ? .boldFontMask : .italicFontMask
        let remove = attributes.allSatisfy {
          sender.tag == 1 ? isItalic($0) : manager.traits(of: font(in: $0)).contains(trait)
        }
        changeAttributes { attributes in
          let original = font(in: attributes)
          let converted = remove ? manager.convert(original, toNotHaveTrait: trait)
            : manager.convert(original, toHaveTrait: trait)
          attributes[.font] = converted
          if sender.tag == 1 {
            if !remove && !manager.traits(of: converted).contains(.italicFontMask) {
              // CJK families such as PingFang have no italic face.
              attributes[.obliqueness] = 0.2
            } else { attributes.removeValue(forKey: .obliqueness) }
          }
        }
      case 2:
        let remove = attributes.allSatisfy { ($0[.underlineStyle] as? Int ?? 0) != 0 }
        changeAttributes { $0[.underlineStyle] = remove ? 0 : NSUnderlineStyle.single.rawValue }
      case 4:
        let remove = attributes.allSatisfy { ($0[.backgroundColor] as? NSColor)?.alphaComponent ?? 0 > 0 }
        changeAttributes {
          if remove { $0.removeValue(forKey: .backgroundColor) }
          else { $0[.backgroundColor] = NSColor.systemYellow.withAlphaComponent(0.35) }
        }
      default: break
      }
    }
    func toggleBullets() {
      guard let editor, let storage = editor.textStorage else { return }
      let selected = editor.selectedRange()
      let ranges = paragraphRanges()
      let source = editor.string as NSString
      let remove = ranges.allSatisfy { source.substring(with: $0).hasPrefix("• ") }
      let affected = source.paragraphRange(for: selected)
      let replacement = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: affected))
      var changes: [(Int, Int)] = []
      for range in ranges.reversed() {
        let listed = source.substring(with: range).hasPrefix("• ")
        let offset = range.location - affected.location
        if remove {
          replacement.deleteCharacters(in: NSRange(location: offset, length: 2))
          changes.append((range.location, -2))
        } else if !listed {
          let attributes = range.location < storage.length
            ? storage.attributes(at: range.location, effectiveRange: nil) : editor.typingAttributes
          replacement.insert(NSAttributedString(string: "• ", attributes: attributes), at: offset)
          changes.append((range.location, 2))
        }
      }
      func adjusted(_ position: Int) -> Int {
        position + changes.reduce(0) { total, change in
          guard position >= change.0 else { return total }
          return total + (change.1 > 0 ? change.1 : -min(-change.1, position - change.0))
        }
      }
      editor.insertText(replacement, replacementRange: affected)
      let start = adjusted(selected.location)
      editor.setSelectedRange(NSRange(location: start, length: adjusted(NSMaxRange(selected)) - start))
      persist()
      updateToolbar()
    }
    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
      guard !textView.hasMarkedText() else { return false }
      let source = textView.string as NSString
      let selected = textView.selectedRange()
      let paragraph = source.paragraphRange(for: selected)
      let line = source.substring(with: paragraph).trimmingCharacters(in: .newlines)
      guard line.hasPrefix("• ") else { return false }
      if commandSelector == #selector(NSResponder.insertNewline(_:)) {
        if line.dropFirst(2).trimmingCharacters(in: .whitespaces).isEmpty {
          textView.insertText("", replacementRange: NSRange(location: paragraph.location, length: (line as NSString).length))
        } else { textView.insertText("\n• ", replacementRange: selected) }
        return true
      }
      if commandSelector == #selector(NSResponder.deleteBackward(_:)), selected.length == 0,
         selected.location == paragraph.location + 2 {
        textView.insertText("", replacementRange: NSRange(location: paragraph.location, length: 2))
        return true
      }
      return false
    }
  }
  func makeCoordinator() -> Coordinator { Coordinator(self) }
  func makeNSView(context: Context) -> NSStackView {
    let editorScroll = NSTextView.scrollableTextView()
    ScrollChrome.apply(to: editorScroll)
    let editor = editorScroll.documentView as! NSTextView
    editor.setAccessibilityIdentifier(compact ? "notes.editor.compact" : "notes.editor.full")
    editor.delegate = context.coordinator
    context.coordinator.editor = editor
    editor.isRichText = true
    editor.importsGraphics = false
    editor.allowsUndo = true
    editor.font = .systemFont(ofSize: compact ? 11 : 14)
    editor.usesAdaptiveColorMappingForDarkAppearance = true
    editor.drawsBackground = !compact
    editor.textColor = .labelColor
    editor.textContainerInset =
      compact ? NSSize(width: 4, height: 3) : NSSize(width: 10, height: 12)
    editor.isAutomaticSpellingCorrectionEnabled = true
    context.coordinator.applyNote()
    let toolbar = NSStackView()
    toolbar.spacing = compact ? 2 : 5
    if compact {
      toolbar.edgeInsets = NSEdgeInsets(top: 0, left: 6, bottom: 4, right: 6)
      let expand = NSButton(image: NSImage(systemSymbolName: "arrow.up.left.and.arrow.down.right", accessibilityDescription: L("查看全部"))!,
                            target: context.coordinator, action: #selector(Coordinator.expand(_:)))
      expand.isBordered = false
      expand.setAccessibilityIdentifier("notes.expand")
      expand.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 9, weight: .regular)
      expand.contentTintColor = .secondaryLabelColor
      expand.widthAnchor.constraint(equalToConstant: 18).isActive = true
      expand.heightAnchor.constraint(equalToConstant: 18).isActive = true
      toolbar.addArrangedSubview(expand)
      let finish = NSButton(image: NSImage(systemSymbolName: "checkmark", accessibilityDescription: L("完成"))!,
                            target: context.coordinator, action: #selector(Coordinator.finishEditing(_:)))
      finish.isBordered = false
      finish.setAccessibilityIdentifier("notes.finish")
      finish.contentTintColor = .secondaryLabelColor
      finish.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 9, weight: .regular)
      finish.toolTip = L("完成")
      finish.widthAnchor.constraint(equalToConstant: 16).isActive = true
      finish.heightAnchor.constraint(equalToConstant: 18).isActive = true
      toolbar.addArrangedSubview(finish)
      let spacer = NSView()
      spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
      toolbar.addArrangedSubview(spacer)
    }
    for (index, title) in ["B", "I", "U", "•", "▰", "A"].enumerated() {
      if compact && index == 3 { continue }
      if index == 5 {
        let color = NSButton(image: NSImage(systemSymbolName: "paintpalette", accessibilityDescription: L("文字颜色"))!,
                             target: context.coordinator, action: #selector(Coordinator.showColors(_:)))
        color.tag = 5
        color.setAccessibilityIdentifier("notes.format.color")
        color.setButtonType(.toggle)
        color.isBordered = false
        color.refusesFirstResponder = true
        color.wantsLayer = true
        color.layer?.cornerRadius = compact ? 4 : 6
        context.coordinator.buttons[5] = color
        color.contentTintColor = .secondaryLabelColor
        color.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 10, weight: .regular)
        color.toolTip = L("文字颜色")
        color.widthAnchor.constraint(equalToConstant: compact ? 16 : 28).isActive = true
        color.heightAnchor.constraint(equalToConstant: compact ? 18 : 25).isActive = true
        toolbar.addArrangedSubview(color)
        continue
      }
      let button = NSButton(
        title: title, target: context.coordinator, action: #selector(Coordinator.format(_:)))
      button.tag = index
      button.setAccessibilityIdentifier("notes.format." + ["bold", "italic", "underline", "bullet", "highlight", "color"][index])
      if compact {
        button.controlSize = .mini
        button.font = .systemFont(ofSize: 10)
      }
      button.bezelStyle = .inline
      button.setButtonType(.toggle)
      button.allowsMixedState = true
      button.isBordered = false
      button.refusesFirstResponder = true
      button.wantsLayer = true
      button.layer?.cornerRadius = compact ? 4 : 6
      context.coordinator.buttons[index] = button
      button.image = NSImage(systemSymbolName: ["bold", "italic", "underline", "list.bullet", "highlighter", "a.circle"][index], accessibilityDescription: nil)
      button.imagePosition = .imageOnly
      button.widthAnchor.constraint(equalToConstant: compact ? 16 : 28).isActive = true
      button.heightAnchor.constraint(equalToConstant: compact ? 18 : 25).isActive = true
      button.toolTip = [L("粗体"), L("斜体"), L("下划线"), L("项目符号"), L("高亮"), L("文字颜色")][index]
      button.setAccessibilityLabel(
        [L("粗体"), L("斜体"), L("下划线"), L("项目符号"), L("高亮"), L("文字颜色")][index])
      toolbar.addArrangedSubview(button)
    }
    let stack = NSStackView(views: compact ? [editorScroll, toolbar] : [toolbar, editorScroll])
    if compact {
      toolbar.heightAnchor.constraint(equalToConstant: 24).isActive = true
      editorScroll.setContentHuggingPriority(.defaultLow, for: .vertical)
      editorScroll.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
      toolbar.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = compact ? 3 : 8
    stack.appearance = NSAppearance(
      named: context.environment.colorScheme == .dark ? .darkAqua : .aqua)
    editorScroll.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    context.coordinator.observeStorage()
    context.coordinator.updateToolbar()
    return stack
  }
  func updateNSView(_ view: NSStackView, context: Context) {
    context.coordinator.owner = self
    context.coordinator.applyNote()
    view.appearance = NSAppearance(named: context.environment.colorScheme == .dark ? .darkAqua : .aqua)
    context.coordinator.updateToolbar()
  }
  static func dismantleNSView(_ view: NSStackView, coordinator: Coordinator) {
    coordinator.editor?.delegate = nil
    coordinator.stopObservingStorage()
    coordinator.releaseColors()
    coordinator.editor = nil
    coordinator.buttons.removeAll()
  }
}
struct FilesPane: View {
  @ObservedObject var store: Store
  var compact = false
  var onPresentationChange: ((Bool) -> Void)?
  @StateObject private var previewWindow = ShelfPreviewWindow()
  @State private var query = ""
  @State private var group = "all"
  @State private var preview: ShelfItem?
  var items: [ShelfItem] {
    // Pinning protects a file from cleanup; keep its card under the pointer
    // instead of moving another file's pin button into the same position.
    store.data.shelf.filter {
      (group == "all" || $0.group == group)
        && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query))
    }.sorted { $0.added > $1.added }
  }
  var body: some View {
    VStack(spacing: 16) {
      HStack(spacing: compact ? IslandToolbarMetrics.controlSpacing : nil) {
        CapsuleSearch(title: L("搜索文件"), text: $query)
        ChoiceMenu(title: L("分组"), selection: $group, options: [("all", L("全部"))] +
          Array(Set(store.data.shelf.map(\.group))).sorted().map { ($0, groupTitle($0)) },
          islandToolbar: compact)
          .frame(width: compact ? IslandToolbarMetrics.filterWidth : 130)
        Button(L("添加文件"), systemImage: "plus", action: chooseFiles)
          .buttonStyle(PillButtonStyle(primary: true, islandToolbar: compact))
      }.islandPageLayer(.toolbar)
      Group {
        if items.isEmpty {
          if compact {
            VStack(spacing: 10) {
              Text(L(store.data.shelf.isEmpty ? "把文件拖到这里，就会放进暂存" : "没有匹配的文件"))
                .font(.system(size: 13, weight: .medium))
              if store.data.shelf.isEmpty {
                Text(L("只记录文件位置，不移动或删除原文件。支持文件和文件夹。"))
                  .font(.system(size: 11)).foregroundStyle(.secondary)
                  .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 380)
              }
            }.multilineTextAlignment(.center).padding(.horizontal, 20)
              .frame(maxWidth: .infinity, maxHeight: .infinity)
          } else {
            EmptyContent(
              icon: "tray.and.arrow.down", title: L(store.data.shelf.isEmpty ? "把文件拖到这里，就会放进暂存" : "没有匹配的文件"),
              detail: store.data.shelf.isEmpty ? L("只记录文件位置，不移动或删除原文件。支持文件和文件夹。") : "")
              .frame(minHeight: 280).background(Style.card, in: RoundedRectangle(cornerRadius: 16))
          }
        } else if compact {
          AppScrollView { fileGrid }.frame(maxHeight: .infinity)
        } else {
          fileGrid
        }
        if !store.data.shelf.isEmpty {
          Text(L("拖出文件即可使用 · 钉住的文件不会自动清理 · 空格预览请使用预览按钮"))
            .font(.system(size: compact ? 10 : 11)).foregroundStyle(.secondary)
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity).padding(.top, compact ? 4 : 0)
        }
      }.islandPageLayer(.content)
    }.padding(compact ? 4 : 0).frame(maxWidth: .infinity, minHeight: compact ? 220 : 300, maxHeight: compact ? .infinity : nil, alignment: .top).dropDestination(
      for: URL.self
    ) { urls, _ in
      store.addFiles(urls)
      return !urls.isEmpty
    }.sheet(item: Binding(get: { compact ? nil : preview }, set: { preview = $0 })) { item in
      ShelfPreviewContent(item: item, store: store) { preview = nil }
    }.onDisappear {
      previewWindow.close()
      preview = nil
      onPresentationChange?(false)
    }
  }
  private var fileGrid: some View {
      LazyVGrid(columns: [GridItem(.adaptive(minimum: compact ? 110 : 140))], spacing: 14) {
        ForEach(items) { item in
          VStack(spacing: 8) {
            VStack(spacing: 8) {
              Image(nsImage: NSWorkspace.shared.icon(forFile: item.path)).resizable().scaledToFit()
                .frame(width: compact ? 36 : 48, height: compact ? 36 : 48)
              GeometryReader { geometry in
                Text(Self.displayName(item.name, width: geometry.size.width))
                  .font(.system(size: 12, weight: .medium)).lineLimit(1)
                  .frame(maxWidth: .infinity)
              }.frame(height: 16).clipped().help(item.name).accessibilityLabel(item.name)
              if !FileManager.default.fileExists(atPath: item.path) {
                Text(L("文件已移动或不可访问")).font(.caption2).foregroundStyle(.orange)
              }
            }.frame(maxWidth: .infinity).contentShape(Rectangle())
              .onTapGesture(count: 2) { openFile(item) }
              .accessibilityElement(children: .combine)
              .accessibilityAction(named: Text(L("打开"))) { openFile(item) }
            HStack {
              Button {
                if let i = store.data.shelf.firstIndex(where: { $0.id == item.id }) {
                  store.data.shelf[i].pinned.toggle()
                }
              } label: {
                Image(systemName: item.pinned ? "pin.fill" : "pin")
                  .font(.system(size: 11, weight: .regular))
                  .frame(width: 24, height: 24).contentShape(Rectangle())
              }
              .help(L(item.pinned ? "取消固定" : "固定文件"))
              .accessibilityLabel(L(item.pinned ? "取消固定" : "固定文件"))
              Spacer(minLength: 8)
              Button { openPreview(item) } label: {
                Image(systemName: preview?.id == item.id ? "doc.viewfinder.fill" : "doc.viewfinder")
                  .frame(width: 24, height: 24).contentShape(Rectangle())
              }.help(L("预览")).accessibilityLabel(L("预览"))
            }.font(.system(size: 13, weight: .regular))
              .symbolRenderingMode(.monochrome).buttonStyle(.borderless).foregroundStyle(.secondary)
          }.padding(compact ? 10 : 14).frame(maxWidth: .infinity, minHeight: compact ? 116 : 140).background(
            Style.card, in: RoundedRectangle(cornerRadius: 14)
          ).onDrag {
            if let u = store.resolve(item) { return NSItemProvider(object: u as NSURL) }
            return NSItemProvider()
          }.contextMenu {
            Button(L("打开")) { openFile(item) }
            Button(L("在访达中显示")) {
              if let u = store.resolve(item) { NSWorkspace.shared.activateFileViewerSelecting([u]) }
            }
            Menu(L("分组")) {
              ForEach(["inbox", "work", "personal"], id: \.self) { name in
                Button(groupTitle(name)) {
                  if let i = store.data.shelf.firstIndex(where: { $0.id == item.id }) {
                    store.data.shelf[i].group = name
                  }
                }
              }
            }
            Button(L("移出暂存（保留原文件）"), role: .destructive) {
              store.data.shelf.removeAll { $0.id == item.id }
            }
          }
        }
      }
  }
  // Measure the rendered font so Chinese, emoji and wide Latin names share the same bound.
  static func displayName(_ name: String, width: CGFloat) -> String {
    let singleLine = String(name.map { $0.isNewline || $0 == "\t" ? " " : $0 })
    let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12, weight: .medium)]
    func fits(_ value: String) -> Bool {
      (value as NSString).size(withAttributes: attributes).width <= width
    }
    if fits(singleLine) { return singleLine }
    guard fits("...") else { return "" }
    var prefix = singleLine
    while !prefix.isEmpty {
      prefix.removeLast()
      if fits(prefix + "...") { return prefix + "..." }
    }
    return "..."
  }
  func groupTitle(_ key: String) -> String {
    switch key {
    case "inbox": L("暂存")
    case "work": L("工作")
    case "personal": L("生活")
    default: key
    }
  }
  @discardableResult
  func openFile(_ item: ShelfItem, using openURL: (URL) -> Bool = { NSWorkspace.shared.open($0) }) -> Bool {
    guard let url = store.resolve(item) else { return false }
    let access = url.startAccessingSecurityScopedResource()
    defer { if access { url.stopAccessingSecurityScopedResource() } }
    return openURL(url)
  }
  private func chooseFiles() {
    onPresentationChange?(true)
    defer { onPresentationChange?(preview != nil) }
    store.chooseFiles(aboveIsland: compact)
  }
  func openPreview(_ item: ShelfItem) {
    guard store.resolve(item) != nil else { return }
    if compact {
      previewWindow.close()
      preview = item
      onPresentationChange?(true)
      previewWindow.show(item: item, store: store, screen: NSApp.keyWindow?.screen) {
        preview = nil
        onPresentationChange?(false)
      }
    } else { preview = item }
  }
}
struct ShelfPreviewContent: View {
  let item: ShelfItem
  let store: Store
  let close: () -> Void
  var body: some View {
    VStack {
      HStack {
        Text(item.name).font(.headline).lineLimit(1)
        Spacer()
        Button(L("关闭"), action: close).keyboardShortcut(.cancelAction)
      }
      QuickPreview(item: item, store: store).frame(width: 650, height: 470)
    }.padding(20).appLanguage().foregroundStyle(Color.primary).environment(\.colorScheme, .light)
  }
}
@MainActor final class ShelfPreviewWindow: NSObject, ObservableObject, NSWindowDelegate {
  private(set) var window: NSWindow?
  private var onClose: (() -> Void)?
  func show(item: ShelfItem, store: Store, screen: NSScreen?, onClose: @escaping () -> Void) {
    close()
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 690, height: 539),
      styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.identifier = NSUserInterfaceItemIdentifier("CreatWall.FilePreview")
    window.title = item.name
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    window.level = .statusBar
    window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
    window.delegate = self
    window.contentView = NSHostingView(rootView: ShelfPreviewContent(item: item, store: store) { [weak self] in self?.close() })
    if let frame = (screen ?? NSScreen.main)?.visibleFrame {
      window.setFrameOrigin(NSPoint(x: frame.midX - window.frame.width / 2, y: frame.midY - window.frame.height / 2))
    }
    self.window = window
    self.onClose = onClose
    window.makeKeyAndOrderFront(nil)
  }
  func close() { window?.close() }
  func windowWillClose(_ notification: Notification) {
    window?.contentView = nil
    window = nil
    let callback = onClose
    onClose = nil
    callback?()
  }
}
struct QuickPreview: NSViewRepresentable {
  let item: ShelfItem
  let store: Store
  class Coordinator {
    var url: URL?
    var accessing = false
    func close() {
      if accessing { url?.stopAccessingSecurityScopedResource() }
      accessing = false
      url = nil
    }
  }
  func makeCoordinator() -> Coordinator { Coordinator() }
  func makeNSView(context: Context) -> QLPreviewView {
    let view = QLPreviewView(frame: .zero, style: .normal)!
    if let url = store.resolve(item) {
      context.coordinator.url = url
      context.coordinator.accessing = url.startAccessingSecurityScopedResource()
      view.previewItem = url as NSURL
    }
    return view
  }
  func updateNSView(_ view: QLPreviewView, context: Context) {}
  static func dismantleNSView(_ view: QLPreviewView, coordinator: Coordinator) {
    view.previewItem = nil
    coordinator.close()
  }
}
