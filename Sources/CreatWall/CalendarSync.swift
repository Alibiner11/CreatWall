import AppKit
import Combine
import EventKit
import Foundation

@MainActor final class CalendarSync: ObservableObject {
  let events = EKEventStore()
  @Published var calendars: [EKCalendar] = []
  @Published var lists: [EKCalendar] = []
  @Published var busy = false
  @Published var message = L("同步默认关闭，请先授权并选择目标。")
  @Published var lastSync: Date?
  weak var store: Store?
  private var subscriptions = Set<AnyCancellable>()
  private var pendingSync: DispatchWorkItem?
  private var lastCompletedContent: Data?
  static func contentSignature(_ document: Document) -> Data? {
    struct Content: Encodable {
      struct Item: Encodable {
        let id: UUID
        let title: String
        let status: Int
        let priority: Int
        let due: Date?
        let notes: String
        let modified: Date
      }
      let reminders: Bool
      let events: Bool
      let list: String
      let calendar: String
      let tasks: [Item]
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return try? encoder.encode(Content(reminders: document.remindersEnabled, events: document.eventsEnabled,
      list: document.reminderCalendar, calendar: document.eventCalendar, tasks: document.tasks.map {
        Content.Item(id: $0.id, title: $0.title, status: $0.status, priority: $0.priority,
          due: $0.due, notes: $0.notes, modified: $0.modified)
      }))
  }
  private func scheduleSynchronization(external: Bool = false) {
    guard store != nil else { return }
    pendingSync?.cancel()
    let work = DispatchWorkItem { [weak self] in
      guard let self, let store = self.store, store.data.eventsEnabled || store.data.remindersEnabled else { return }
      if self.busy { self.scheduleSynchronization(external: external); return }
      guard external || Self.contentSignature(store.data) != self.lastCompletedContent else { return }
      self.synchronize()
    }
    pendingSync = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: work)
  }
  init(store: Store) {
    self.store = store
    refreshTargets()
    lastCompletedContent = Self.contentSignature(store.data)
    store.$data.dropFirst().sink { [weak self] _ in self?.scheduleSynchronization() }.store(in: &subscriptions)
    NotificationCenter.default.publisher(for: .EKEventStoreChanged).receive(on: RunLoop.main)
      .sink { [weak self] _ in self?.scheduleSynchronization(external: true) }.store(in: &subscriptions)
    NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)
      .receive(on: RunLoop.main).sink { [weak self] note in
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
          app.processIdentifier == ProcessInfo.processInfo.processIdentifier else { return }
        self?.refreshTargets()
        self?.scheduleSynchronization(external: true)
      }.store(in: &subscriptions)
    scheduleSynchronization(external: true)
  }
  var calendarPermission: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }
  var reminderPermission: Bool { EKEventStore.authorizationStatus(for: .reminder) == .fullAccess }
  func authorize(_ reminders: Bool) {
    Task {
      do {
        let ok =
          reminders
          ? try await events.requestFullAccessToReminders()
          : try await events.requestFullAccessToEvents()
        message = ok ? L("已授权，请选择同步目标并开启同步。") : L("未授予访问权限")
        refreshTargets()
      } catch { message = error.localizedDescription }
    }
  }
  func refreshTargets() {
    calendars =
      calendarPermission
      ? events.calendars(for: .event).filter { $0.allowsContentModifications } : []
    lists =
      reminderPermission
      ? events.calendars(for: .reminder).filter { $0.allowsContentModifications } : []
  }
  func synchronize() {
    guard let store, !busy else { return }
    busy = true
    Task {
      defer { busy = false }
      do {
        refreshTargets()
        let settings = store.data
        guard settings.remindersEnabled || settings.eventsEnabled else {
          message = L("同步已关闭")
          return
        }
        if settings.remindersEnabled {
          guard reminderPermission,
            let cal = lists.first(where: { $0.calendarIdentifier == settings.reminderCalendar })
          else { throw SyncError.target(L("提醒列表")) }
          let predicate = events.predicateForReminders(in: [cal])
          let remote: [EKReminder] = await withCheckedContinuation { continuation in
            events.fetchReminders(matching: predicate) { continuation.resume(returning: $0 ?? []) }
          }
          guard SyncConfiguration(store.data) == SyncConfiguration(settings) else {
            throw SyncError.configurationChanged
          }
          guard reminderPermission else { throw SyncError.target(L("提醒列表")) }
          for reminder in remote
          where !store.data.ignoredRemoteIDs.contains(reminder.calendarItemIdentifier)
            && !store.data.tasks.contains(where: {
              $0.reminderID == reminder.calendarItemIdentifier
            })
          {
            var t = TaskItem(title: reminder.title ?? L("未命名提醒"))
            t.status = reminder.isCompleted ? 2 : 0
            t.priority = reminder.priority
            t.due = reminder.dueDateComponents.flatMap { Localization.calendar.date(from: $0) }
            t.notes = reminder.notes ?? ""
            t.reminderID = reminder.calendarItemIdentifier
            t.modified = reminder.lastModifiedDate ?? Date()
            t.reminderSyncedAt = Date()
            store.data.tasks.append(t)
          }
          for id in store.data.tasks.map(\.id) {
            guard let i = store.data.tasks.firstIndex(where: { $0.id == id }) else { continue }
            var task = store.data.tasks[i]
            if task.reminderDeleted { continue }
            let existing = task.reminderID.flatMap {
              events.calendarItem(withIdentifier: $0) as? EKReminder
            }
            if task.reminderID != nil && existing == nil {
              store.data.tasks[i].reminderID = nil
              store.data.tasks[i].reminderDeleted = true
              store.data.tasks[i].status = 2
              continue
            }
            if let remote = existing,
              SyncDecision.action(
                local: task.modified, remote: remote.lastModifiedDate ?? .distantPast,
                synced: task.reminderSyncedAt) == .pull
            {
              task.title = remote.title ?? task.title
              task.status = remote.isCompleted ? 2 : 0
              task.priority = remote.priority
              task.notes = remote.notes ?? ""
              task.due = remote.dueDateComponents.flatMap { Localization.calendar.date(from: $0) }
              task.modified = remote.lastModifiedDate ?? Date()
            } else if existing == nil
              || SyncDecision.action(
                local: task.modified, remote: existing?.lastModifiedDate ?? .distantPast,
                synced: task.reminderSyncedAt) == .push
            {
              let r = existing ?? EKReminder(eventStore: events)
              if existing == nil { r.calendar = cal }
              r.title = task.title
              r.notes = task.notes
              r.isCompleted = task.status == 2
              r.priority = min(9, max(0, task.priority))
              r.dueDateComponents = task.due.map {
                Localization.calendar.dateComponents(
                  [.year, .month, .day, .hour, .minute], from: $0)
              }
              try events.save(r, commit: true)
              task.reminderID = r.calendarItemIdentifier
            }
            task.reminderSyncedAt = Date()
            store.data.tasks[i] = task
          }
        }
        if settings.eventsEnabled {
          guard calendarPermission,
            let cal = calendars.first(where: { $0.calendarIdentifier == settings.eventCalendar })
          else { throw SyncError.target(L("日历")) }
          let start = Localization.calendar.date(byAdding: .month, value: -1, to: Date())!
          let end = Localization.calendar.date(byAdding: .year, value: 1, to: Date())!
          let remote = events.events(
            matching: events.predicateForEvents(withStart: start, end: end, calendars: [cal]))
          for event in remote
          where !store.data.ignoredRemoteIDs.contains(event.eventIdentifier ?? "")
            && !store.data.tasks.contains(where: { $0.eventID == event.eventIdentifier })
          {
            var t = TaskItem(title: event.title ?? L("未命名日程"))
            t.due = event.startDate
            t.notes = event.notes ?? ""
            t.eventID = event.eventIdentifier
            t.modified = event.lastModifiedDate ?? Date()
            t.eventSyncedAt = Date()
            store.data.tasks.append(t)
          }
          for id in store.data.tasks.map(\.id) {
            guard let i = store.data.tasks.firstIndex(where: { $0.id == id }) else { continue }
            var task = store.data.tasks[i]
            if task.eventDeleted { continue }
            guard task.due != nil else { continue }
            let existing = task.eventID.flatMap { events.event(withIdentifier: $0) }
            if task.eventID != nil && existing == nil {
              store.data.tasks[i].eventID = nil
              store.data.tasks[i].eventDeleted = true
              store.data.tasks[i].due = nil
              continue
            }
            if let e = existing,
              SyncDecision.action(
                local: task.modified, remote: e.lastModifiedDate ?? .distantPast,
                synced: task.eventSyncedAt) == .pull
            {
              task.title = e.title ?? task.title
              task.notes = e.notes ?? ""
              task.due = e.startDate
              task.modified = e.lastModifiedDate ?? Date()
            } else if existing == nil
              || SyncDecision.action(
                local: task.modified, remote: existing?.lastModifiedDate ?? .distantPast,
                synced: task.eventSyncedAt) == .push
            {
              let e = existing ?? EKEvent(eventStore: events)
              if existing == nil { e.calendar = cal }
              Self.updateEvent(e, from: task, isNew: existing == nil)
              try events.save(e, span: .thisEvent, commit: true)
              task.eventID = e.eventIdentifier
            }
            task.eventSyncedAt = Date()
            store.data.tasks[i] = task
          }
        }
        lastCompletedContent = Self.contentSignature(store.data)
        lastSync = Date()
        message = L("同步完成。远端修改按最近修改时间合并；已删除的远端提醒标记本地完成，已删除的远端事件取消本地排期。")
      } catch { message = L("同步未完成：{0}", error.localizedDescription) }
    }
  }
  static func updateEvent(_ event: EKEvent, from task: TaskItem, isNew: Bool) {
    guard let due = task.due else { return }
    let duration = isNew ? 1800 : event.endDate.timeIntervalSince(event.startDate)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = event.timeZone ?? .current
    let allDay = !isNew && event.isAllDay
    // EventKit returns floating all-day dates in the default zone, including its native end-of-day value.
    let endDayOffset = allDay ? calendar.dateComponents([.day],
      from: calendar.startOfDay(for: event.startDate), to: calendar.startOfDay(for: event.endDate)).day ?? 0 : 0
    let endTime = allDay ? calendar.dateComponents([.hour, .minute, .second], from: event.endDate) : DateComponents()
    event.title = task.title
    event.notes = task.notes
    event.startDate = allDay ? calendar.startOfDay(for: due) : due
    if allDay, let endDay = calendar.date(byAdding: .day, value: endDayOffset, to: event.startDate) {
      event.endDate = calendar.date(bySettingHour: endTime.hour ?? 0, minute: endTime.minute ?? 0,
                                    second: endTime.second ?? 0, of: endDay)
    } else {
      event.endDate = event.startDate.addingTimeInterval(duration)
    }
  }
  enum SyncError: LocalizedError {
    case target(String)
    case configurationChanged
    var errorDescription: String? {
      switch self {
      case .target(let s): L("请授权并选择可写的{0}。", s)
      case .configurationChanged: L("同步设置已更改，请重新同步。")
      }
    }
  }
}

struct SyncConfiguration: Equatable {
  let remindersEnabled: Bool
  let eventsEnabled: Bool
  let reminderCalendar: String
  let eventCalendar: String
  init(_ document: Document) {
    remindersEnabled = document.remindersEnabled
    eventsEnabled = document.eventsEnabled
    reminderCalendar = document.reminderCalendar
    eventCalendar = document.eventCalendar
  }
}
