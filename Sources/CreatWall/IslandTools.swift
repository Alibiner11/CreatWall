import AppKit
import IOKit.pwr_mgt
import SwiftUI

struct QuickTimerEntry: Codable, Identifiable {
  enum Kind: String, Codable { case countdown, alarm }
  var id = UUID()
  var kind: Kind = .countdown
  var duration: TimeInterval
  var remaining: TimeInterval
  var deadline: Date?
  var ringing = false
  func seconds(at now: Date) -> TimeInterval { max(0, deadline?.timeIntervalSince(now) ?? remaining) }
}
struct IslandToolState: Codable {
  var timers: [QuickTimerEntry] = []
  var stopwatchStarted: Date?
  var stopwatchElapsed: TimeInterval = 0
  var laps: [TimeInterval] = []
}
enum IslandToolSetup: String, Identifiable { case countdown, alarm; var id: String { rawValue } }

@MainActor final class IslandTools: ObservableObject {
  @Published private(set) var state: IslandToolState
  @Published private(set) var now = Date()
  @Published private(set) var awake = false
  @Published private(set) var awakeUntil: Date?
  @Published var error: String?
  var onFinished: ((String) -> Void)?
  private weak var store: Store?
  private var ticker: Timer?
  private var assertion: IOPMAssertionID = 0
  private var sound: NSSound?
  private let audible: Bool
  init(store: Store, start: Bool = true, audible: Bool = true) {
    self.store = store
    self.audible = audible
    state = store.data.islandTools ?? IslandToolState()
    guard start else { return }
    let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.tick(at: Date()) }
    }
    ticker = timer
    RunLoop.main.add(timer, forMode: .common)
  }
  isolated deinit {
    ticker?.invalidate(); sound?.stop()
    if assertion != 0 { IOPMAssertionRelease(assertion) }
  }
  private func persist() { store?.data.islandTools = state }
  func addCountdown(seconds: TimeInterval) {
    guard seconds.isFinite, seconds > 0, seconds <= 86_400 else { return }
    now = Date()
    state.timers.append(.init(duration: seconds, remaining: seconds, deadline: now.addingTimeInterval(seconds)))
    persist()
  }
  func addAlarm(at date: Date) {
    guard date > Date() else { return }
    state.timers.append(.init(kind: .alarm, duration: date.timeIntervalSinceNow,
      remaining: date.timeIntervalSinceNow, deadline: date))
    persist()
  }
  func toggleTimer(_ id: UUID, at date: Date = Date()) {
    guard let i = state.timers.firstIndex(where: { $0.id == id }), state.timers[i].kind == .countdown else { return }
    if state.timers[i].deadline != nil {
      state.timers[i].remaining = state.timers[i].seconds(at: date)
      state.timers[i].deadline = nil
    } else { state.timers[i].deadline = date.addingTimeInterval(state.timers[i].remaining) }
    persist()
  }
  func removeTimer(_ id: UUID) {
    state.timers.removeAll { $0.id == id }
    if !state.timers.contains(where: \.ringing) { sound?.stop(); sound = nil }
    persist()
  }
  var stopwatchElapsed: TimeInterval { state.stopwatchElapsed + (state.stopwatchStarted.map { max(0, now.timeIntervalSince($0)) } ?? 0) }
  func toggleStopwatch(at date: Date = Date()) {
    now = date
    if let start = state.stopwatchStarted {
      state.stopwatchElapsed += max(0, date.timeIntervalSince(start)); state.stopwatchStarted = nil
    } else { state.stopwatchStarted = date }
    persist()
  }
  func lap() { guard state.stopwatchStarted != nil else { return }; state.laps.append(stopwatchElapsed); persist() }
  func resetStopwatch() { state.stopwatchElapsed = 0; state.stopwatchStarted = nil; state.laps = []; persist() }
  func keepAwake(minutes: Int?) {
    endKeepAwake()
    let result = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
      IOPMAssertionLevel(kIOPMAssertionLevelOn), "CreatWall — user requested keep awake" as CFString, &assertion)
    guard result == kIOReturnSuccess else { assertion = 0; error = L("无法保持唤醒：{0}", result); return }
    awake = true; awakeUntil = minutes.map { Date().addingTimeInterval(Double($0) * 60) }
  }
  func endKeepAwake() {
    if assertion != 0 { IOPMAssertionRelease(assertion); assertion = 0 }
    awake = false; awakeUntil = nil
  }
  func tick(at date: Date) {
    now = date
    var changed = false
    for id in state.timers.map(\.id) {
      guard let i = state.timers.firstIndex(where: { $0.id == id }), let deadline = state.timers[i].deadline, deadline <= date else { continue }
      if state.timers[i].kind == .alarm {
        state.timers[i].ringing = true; state.timers[i].deadline = nil; state.timers[i].remaining = 0
        if audible && sound == nil { sound = NSSound(named: "Glass"); sound?.loops = true; sound?.play() }
        onFinished?(L("闹钟响铃"))
      } else {
        state.timers.remove(at: i)
        if audible { NSSound(named: "Glass")?.play() }
        onFinished?(L("计时结束"))
      }
      changed = true
    }
    if let awakeUntil, awakeUntil <= date { endKeepAwake(); onFinished?(L("保持唤醒已结束")) }
    if changed { persist() }
  }
  static func text(_ seconds: TimeInterval) -> String {
    let value = Int(max(0, ceil(seconds)))
    return value >= 3600 ? String(format: "%d:%02d:%02d", value / 3600, value / 60 % 60, value % 60)
      : String(format: "%02d:%02d", value / 60, value % 60)
  }
}

struct IslandToolsSetupView: View {
  @Environment(\.dismiss) private var dismiss
  let setup: IslandToolSetup
  @ObservedObject var tools: IslandTools
  @State private var minutes = 25
  @State private var alarm = Date().addingTimeInterval(3600)
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack(spacing: 10) {
        SymbolBadge(symbol: setup == .countdown ? "timer" : "alarm.fill", color: Style.blue)
        Text(setup == .countdown ? L("新建计时") : L("新建闹钟")).font(.system(size: 14, weight: .semibold))
      }
      GroupCard("", background: .white.opacity(0.07)) {
        if setup == .countdown {
          HStack(spacing: 12) {
            Button { minutes -= 1 } label: { Image(systemName: "minus") }
              .buttonStyle(CircleButtonStyle()).buttonRepeatBehavior(.enabled)
              .disabled(minutes <= 1).accessibilityLabel(L("减少"))
            VStack(spacing: 3) {
              TextField(L("自定时长…"), value: $minutes, format: .number.grouping(.never))
                .textFieldStyle(.plain).multilineTextAlignment(.center)
                .font(.system(size: 26, weight: .medium, design: .rounded)).monospacedDigit()
                .frame(width: 100, height: 38).background(.gray.opacity(0.09), in: Capsule())
                .accessibilityIdentifier("island.timer.minutes")
              Text(L("分钟")).font(.system(size: 11)).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity)
            Button { minutes += 1 } label: { Image(systemName: "plus") }
              .buttonStyle(CircleButtonStyle()).buttonRepeatBehavior(.enabled)
              .disabled(minutes >= 1440).accessibilityLabel(L("增加"))
          }.frame(maxWidth: .infinity).padding(.vertical, 10)
          HStack(spacing: 6) {
            ForEach([1, 5, 15, 25], id: \.self) { value in
              Button(L("{0} 分钟", value)) { minutes = value }
                .buttonStyle(PillButtonStyle(primary: minutes == value))
            }
          }.frame(maxWidth: .infinity)
        } else {
          Text(L("时间")).font(.system(size: 12)).foregroundStyle(.secondary)
          DatePicker(L("时间"), selection: $alarm, in: Date()..., displayedComponents: [.date, .hourAndMinute])
            .labelsHidden().font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading)
        }
      }
      Text(L("请保持 CreatWall 运行以接收提醒。")).font(.system(size: 11)).foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
      HStack {
        Button(L("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
        Spacer()
        Button(L("开始")) {
          if setup == .countdown { tools.addCountdown(seconds: Double(minutes) * 60) }
          else { tools.addAlarm(at: alarm) }
          dismiss()
        }.buttonStyle(PillButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
          .disabled(setup == .countdown && !(1...1440).contains(minutes))
      }
    }.padding(18).frame(width: 380).buttonStyle(PillButtonStyle()).preferredColorScheme(.dark)
  }
}

struct IslandToolsList: View {
  @ObservedObject var tools: IslandTools
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      ForEach(tools.state.timers) { timer in
        GroupCard("", background: .white.opacity(0.07)) {
          HStack(spacing: 10) {
            SymbolBadge(symbol: timer.kind == .alarm ? "alarm.fill" : "timer", color: timer.ringing ? .orange : Style.blue)
            Text(timer.kind == .alarm ? L("闹钟") : L("计时")).font(.system(size: 13))
            Spacer(minLength: 8)
            Text(timer.ringing ? L("闹钟响铃") : IslandTools.text(timer.seconds(at: tools.now)))
              .font(.system(size: 22, weight: .medium, design: .rounded)).monospacedDigit()
              .lineLimit(1).minimumScaleFactor(0.75).layoutPriority(1)
          }
          if timer.kind == .countdown, timer.duration > 0 {
            ProgressView(value: min(1, max(0, 1 - timer.seconds(at: tools.now) / timer.duration))).tint(Style.blue)
          }
          HStack(spacing: 8) {
            if timer.kind == .countdown {
              Button(timer.deadline == nil ? L("继续") : L("暂停")) { tools.toggleTimer(timer.id) }
            }
            Button(timer.ringing ? L("停止") : L("取消")) { tools.removeTimer(timer.id) }
          }
        }
      }
      if tools.state.stopwatchStarted != nil || tools.state.stopwatchElapsed > 0 {
        GroupCard("", background: .white.opacity(0.07)) {
          HStack(spacing: 10) {
            SymbolBadge(symbol: "stopwatch", color: Style.blue)
            Text(L("秒表")).font(.system(size: 13))
            Spacer(minLength: 8)
            Text(IslandTools.text(tools.stopwatchElapsed))
              .font(.system(size: 22, weight: .medium, design: .rounded)).monospacedDigit()
              .lineLimit(1).minimumScaleFactor(0.75).layoutPriority(1)
          }
          ChipLayout(spacing: 6) {
            Button(tools.state.stopwatchStarted == nil ? L("继续") : L("暂停")) { tools.toggleStopwatch() }
            Button(L("计次")) { tools.lap() }.disabled(tools.state.stopwatchStarted == nil)
            Button(L("重置")) { tools.resetStopwatch() }
          }
          ForEach(Array(tools.state.laps.enumerated()), id: \.offset) { index, elapsed in
            HStack {
              Text("\(index + 1)").foregroundStyle(.secondary)
              Spacer()
              Text(IslandTools.text(elapsed)).monospacedDigit()
            }.font(.system(size: 11))
          }
        }
      }
      if tools.awake {
        GroupCard("", background: .white.opacity(0.07)) {
          HStack(spacing: 10) {
            SymbolBadge(symbol: "sun.max.fill", color: .orange)
            Text(L("保持唤醒")).font(.system(size: 13))
            Spacer()
            Button(L("停止")) { tools.endKeepAwake() }
          }
        }
      }
      if let error = tools.error { Text(error).font(.system(size: 11)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
    }.buttonStyle(PillButtonStyle())
  }
}
