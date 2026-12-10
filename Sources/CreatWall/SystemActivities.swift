import AppKit
import AVFoundation
import Combine
import CoreAudio
import Darwin
import Carbon
import Network
import SwiftUI

struct IslandActivity: Identifiable, Equatable {
  let id: String
  let symbol: String
  let title: String
  let detail: String
  var privacy = false
  var priority = 6
  var statusValue: String? = nil
  var allowsCompactPresentation = true
  var trailingValue: String? {
    if let statusValue { return statusValue }
    if ["microphone", "camera", "mic-muted"].contains(id) { return detail }
    let parts = detail.components(separatedBy: " · ")
    if ["charging", "low-battery", "frontmost"].contains(id) { return detail.isEmpty ? nil : parts.first }
    if id.hasPrefix("bluetooth-battery:") { return parts.count > 1 ? parts.last : nil }
    return nil
  }
  var supportingDetail: String {
    if statusValue != nil { return detail }
    if ["microphone", "camera", "mic-muted"].contains(id) { return "" }
    guard trailingValue != nil else { return detail }
    let parts = detail.components(separatedBy: " · ")
    return (id.hasPrefix("bluetooth-battery:") ? Array(parts.dropLast()) : Array(parts.dropFirst())).joined(separator: " · ")
  }
  static func microphone(muted: Bool?, inUse: Bool?) -> IslandActivity {
    .init(id: "microphone", symbol: muted == true ? "mic.slash.fill" : "mic.fill",
      title: L("麦克风"), detail: muted == true ? L("已静音") : inUse == true ? L("使用中") : inUse == false ? L("未使用") : L("无法读取"),
      privacy: true, allowsCompactPresentation: muted == true || inUse == true)
  }
  var tint: Color {
    if privacy { return .orange }
    if priority == 0 || ["thermal", "low-battery", "offline"].contains(id) { return .red }
    if id.hasPrefix("bluetooth-battery:") { return .red }
    if id.hasPrefix("timer:") { return Style.blue }
    if id.hasPrefix("file:") { return Style.color(.files) }
    switch id {
    case "network", "monitor:network": return statusValue == L("未连接") ? .red : .cyan
    case "monitor:thermal": return statusValue == L("设备温度较高") ? .red : .orange
    case "caps-lock", "monitor:caps-lock", "monitor:file-printing": return .purple
    case "mirroring", "monitor:mirroring", "monitor:file-downloading": return .indigo
    case "input-source", "bluetooth", "monitor:input-source", "monitor:bluetooth", "monitor:timer", "monitor:file-copying": return Style.blue
    case "frontmost", "monitor:frontmost", "monitor:file-backup": return .teal
    case "stopwatch", "monitor:file-receiving", "monitor:stopwatch": return .cyan
    case "monitor:file-screenshot": return .pink
    case "monitor:file-volume", "monitor:alarm": return .orange
    case "awake", "monitor:awake": return .yellow
    default: return .green
    }
  }
}

// Keep the status panel current, while the compact island only borrows the
// user's component slot for a short event. Progress ticks never extend a toast.
struct IslandStatusPresentation {
  static let duration: TimeInterval = 6
  private var previous: [String: String]?
  private var previousPower: (level: Int?, external: Bool, charging: Bool)?
  private var event: (activity: IslandActivity, expiry: Date)?
  private var reachedPowerLevels = Set<Int>()

  mutating func update(_ states: [IslandActivity], battery: Int?, external: Bool,
                       charging: Bool, now: Date) -> IslandActivity? {
    let compactStates = states.filter(\.allowsCompactPresentation)
    let signatures = Dictionary(uniqueKeysWithValues: compactStates.map {
      ($0.id, $0.id == "microphone" ? [$0.title, $0.detail, $0.symbol].joined(separator: " · ") : $0.title)
    })
    defer {
      previous = signatures
      previousPower = (battery, external, charging)
    }
    guard let previous, let power = previousPower else {
      reachedPowerLevels = Set([80, 100].filter { external && (battery ?? -1) >= $0 })
      return nil
    }
    if !external { reachedPowerLevels.removeAll() }
    var changes = compactStates.filter { $0.id != "charging" && previous[$0.id] != signatures[$0.id] }
    if let status = compactStates.first(where: { $0.id == "charging" }), external {
      let started = charging && (!power.external || !power.charging)
      let milestone = [80, 100].contains { threshold in
        guard let battery, let old = power.level else { return false }
        return battery >= threshold && old < threshold && !reachedPowerLevels.contains(threshold)
      }
      reachedPowerLevels.formUnion([80, 100].filter { (battery ?? -1) >= $0 })
      if started || milestone { changes.append(status) }
    }
    if let next = changes.first {
      event = (next, now.addingTimeInterval(Self.duration))
    }
    if let event, event.expiry > now, signatures[event.activity.id] != nil {
      // Refresh the displayed reading without restarting its lifetime.
      return compactStates.first(where: { $0.id == event.activity.id })
    }
    event = nil
    return nil
  }

  mutating func reset() { self = Self() }
}

@MainActor final class SystemActivities: ObservableObject {
  @Published private(set) var activities: [IslandActivity] = []
  @Published private(set) var monitoredActivities: [IslandActivity] = []
  @Published private(set) var compactActivity: IslandActivity?
  private var presentation = IslandStatusPresentation()
  @Published private(set) var microphoneAvailable = false
  @Published private(set) var cameraAvailable = false
  @Published private(set) var microphoneMuted: Bool?
  @Published var error: String?
  private var inputDevice: AudioObjectID = 0
  @Published private var muteWritable = false
  var canMuteMicrophone: Bool { microphoneMuted != nil && muteWritable }
  private(set) weak var tools: IslandTools?
  let bluetooth: BluetoothActivities
  let files: FileActivities
  private var fileSnapshot: [FileActivityItem] = []
  private let metrics: Metrics
  private weak var store: Store?
  private var timer: Timer?
  private var subscriptions = Set<AnyCancellable>()
  private let network = NWPathMonitor()
  private var online: Bool?
  private var ownCameraSessions = Set<ObjectIdentifier>()
  private var transient: (activity: IslandActivity, expiry: Date)?
  private var transientExpiry: DispatchWorkItem?
  private var previousAC: Bool?
  private let cameraDiscovery = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
    mediaType: .video, position: .unspecified)

  init(metrics: Metrics, store: Store? = nil, start: Bool = true) {
    self.metrics = metrics
    self.store = store
    self.files = FileActivities(store: store, start: start)
    self.bluetooth = BluetoothActivities(store: store, start: start)
    guard start else { return }
    bluetooth.onEvent = { [weak self] name, connected in
      self?.announce(id: "bluetooth", symbol: "wave.3.right", title: connected ? L("蓝牙已连接：{0}", name) : L("蓝牙已断开：{0}", name))
    }
    bluetooth.$devices.receive(on: RunLoop.main).sink { [weak self] _ in self?.sample() }.store(in: &subscriptions)
    files.$items.sink { [weak self] items in
      self?.fileSnapshot = items
      self?.sample()
    }.store(in: &subscriptions)
    network.pathUpdateHandler = { [weak self] path in
      let connected = path.status == .satisfied
      Task { @MainActor in
        guard let self else { return }
        let changed = self.online != nil && self.online != connected
        self.online = connected
        if changed {
          self.announce(id: "network", symbol: connected ? "wifi" : "wifi.slash",
            title: connected ? L("网络已连接") : L("网络已断开"))
        } else { self.sample() }
      }
    }
    network.start(queue: DispatchQueue(label: "CreatWall.network-state"))
    DistributedNotificationCenter.default().publisher(for: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String))
      .receive(on: RunLoop.main).sink { [weak self] _ in
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
          let value = TISGetInputSourceProperty(source, kTISPropertyLocalizedName) else { return }
        let name = Unmanaged<CFString>.fromOpaque(value).takeUnretainedValue() as String
        self?.announce(id: "input-source", symbol: "keyboard", title: name)
      }.store(in: &subscriptions)
    let center = NSWorkspace.shared.notificationCenter
    center.publisher(for: NSWorkspace.didActivateApplicationNotification).receive(on: RunLoop.main)
      .sink { [weak self] note in
        guard let self, self.store?.data.settings.frontmostAppIntegration == true,
          let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
          app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
          let name = app.localizedName else { return }
        var taskInfo = proc_taskinfo()
        let infoSize = MemoryLayout<proc_taskinfo>.size
        let read = proc_pidinfo(app.processIdentifier, PROC_PIDTASKINFO, 0, &taskInfo, Int32(infoSize))
        let memory = read == infoSize ? ByteCountFormatter.string(fromByteCount: Int64(taskInfo.pti_resident_size), countStyle: .memory) : ""
        self.transient = (.init(id: "frontmost", symbol: "app.fill", title: name, detail: memory, priority: 2),
          Date().addingTimeInterval(self.store?.data.settings.frontmostAppDuration ?? 1))
        self.scheduleTransientExpiry()
        self.sample()
      }.store(in: &subscriptions)
    for (name, title, symbol) in [
      (NSWorkspace.didMountNotification, L("磁盘已连接"), "externaldrive.badge.plus"),
      (NSWorkspace.didUnmountNotification, L("磁盘已推出"), "externaldrive.badge.minus")
    ] {
      center.publisher(for: name).receive(on: RunLoop.main).sink { [weak self] _ in
        self?.announce(id: "volume", symbol: symbol, title: title)
      }.store(in: &subscriptions)
    }
    for (name, running) in [(AVCaptureSession.didStartRunningNotification, true),
                            (AVCaptureSession.didStopRunningNotification, false)] {
      NotificationCenter.default.publisher(for: name).receive(on: RunLoop.main).sink { [weak self] note in
        guard let session = note.object as? AVCaptureSession else { return }
        if running { self?.ownCameraSessions.insert(ObjectIdentifier(session)) }
        else { self?.ownCameraSessions.remove(ObjectIdentifier(session)) }
        self?.sample()
      }.store(in: &subscriptions)
    }
    let sampling = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.sample() }
    }
    timer = sampling
    RunLoop.main.add(sampling, forMode: .common)
    sample()
  }
  deinit { timer?.invalidate(); network.cancel(); transientExpiry?.cancel() }

  func attach(tools: IslandTools) {
    self.tools = tools
    tools.$state.receive(on: RunLoop.main).sink { [weak self] _ in self?.sample() }.store(in: &subscriptions)
    tools.$awake.receive(on: RunLoop.main).sink { [weak self] _ in self?.sample() }.store(in: &subscriptions)
  }
  func announce(id: String, symbol: String, title: String) {
    guard id != "volume" || store?.data.settings.extendedSystemActivities == true else { return }
    transient = (IslandActivity(id: id, symbol: symbol, title: title, detail: "", priority: 2), Date().addingTimeInterval(6))
    scheduleTransientExpiry()
    sample()
  }
  private func scheduleTransientExpiry() {
    transientExpiry?.cancel()
    guard let deadline = transient?.expiry else { return }
    let work = DispatchWorkItem { [weak self] in self?.sample() }
    transientExpiry = work
    DispatchQueue.main.asyncAfter(deadline: .now() + max(0, deadline.timeIntervalSinceNow), execute: work)
  }
  func sample() {
    guard store?.data.settings.systemActivitiesEnabled != false else {
      if !activities.isEmpty { activities = [] }
      monitoredActivities = []
      compactActivity = nil
      transient = nil
      transientExpiry?.cancel()
      presentation.reset()
      previousAC = nil
      return
    }
    if let id = transient?.activity.id,
      (id == "frontmost" && store?.data.settings.frontmostAppIntegration != true)
        || (id == "bluetooth" && store?.data.settings.bluetoothActivitiesEnabled != true)
        || (id == "volume" && store?.data.settings.extendedSystemActivities != true) {
      transient = nil
      transientExpiry?.cancel()
    }
    var result: [IslandActivity] = []
    let microphone = Self.microphoneReading()
    sampleMute()
    if microphoneAvailable != (microphone != nil) { microphoneAvailable = microphone != nil }
    result.append(.microphone(muted: microphoneMuted, inUse: microphone))
    let devices = cameraDiscovery.devices
    if cameraAvailable != !devices.isEmpty { cameraAvailable = !devices.isEmpty }
    if devices.contains(where: { $0.isInUseByAnotherApplication }) || !ownCameraSessions.isEmpty {
      result.append(.init(id: "camera", symbol: "video.fill", title: L("摄像头"),
        detail: L("使用中"), privacy: true))
    }
    if NSEvent.modifierFlags.contains(.capsLock) {
      result.append(.init(id: "caps-lock", symbol: "capslock.fill", title: L("大写锁定已开启"), detail: ""))
    }
    if previousAC != nil, previousAC != metrics.onExternalPower {
      transient = (.init(id: "power-change", symbol: metrics.onExternalPower ? "powerplug.fill" : "battery.100percent",
        title: metrics.onExternalPower ? L("已连接电源") : L("已断开电源"), detail: "", priority: 2), Date().addingTimeInterval(6))
      scheduleTransientExpiry()
    }
    previousAC = metrics.onExternalPower
    if let level = metrics.battery, metrics.onExternalPower {
      result.append(.init(id: "charging", symbol: "battery.100percent.bolt",
        title: metrics.charging ? L("正在充电") : level >= 100 ? L("电池已充满") : L("已连接电源"),
        detail: "\(level)%" + (metrics.minutesToFull.map { " · " + L("约 {0} 分钟充满", $0) } ?? "")))
    }
    if let level = metrics.battery, !metrics.onExternalPower,
      level <= (store?.data.settings.lowBattery ?? 20) || ProcessInfo.processInfo.isLowPowerModeEnabled {
      result.append(.init(id: "low-battery", symbol: "battery.25percent", title: L("电量较低"), detail: "\(level)%"))
    }
    if online == false { result.append(.init(id: "offline", symbol: "wifi.slash", title: L("网络不可用"), detail: "")) }
    if ProcessInfo.processInfo.thermalState == .serious || ProcessInfo.processInfo.thermalState == .critical {
      result.append(.init(id: "thermal", symbol: "thermometer.high", title: L("设备温度较高"), detail: ""))
    }
    var mirroring: Bool?
    var count: UInt32 = 0
    if CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 {
      var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
      if CGGetActiveDisplayList(count, &displays, &count) == .success {
        mirroring = displays.prefix(Int(count)).contains(where: { CGDisplayIsInMirrorSet($0) != 0 })
        if mirroring == true {
          result.append(.init(id: "mirroring", symbol: "rectangle.on.rectangle", title: L("屏幕镜像已开启"), detail: ""))
        }
      }
    }
    for item in fileSnapshot {
      let symbol: String
      switch item.kind {
      case .copying: symbol = "doc.on.doc.fill"
      case .receiving: symbol = "airplayaudio"
      case .downloading: symbol = "arrow.down.circle.fill"
      case .printing: symbol = "printer.fill"
      case .backup: symbol = "clock.arrow.circlepath"
      case .screenshot:
        guard Date().timeIntervalSince(item.createdAt ?? .distantPast) < 6 else { continue }
        symbol = "camera.viewfinder"
      case .volume: continue
      }
      let progress = item.fraction.map { "\(Int($0 * 100))% · " } ?? ""
      result.append(.init(id: "file:" + item.id, symbol: symbol, title: item.title, detail: progress + item.detail, priority: 4))
    }
    for device in bluetooth.devices where (device.battery ?? 100) < 20 {
      result.append(.init(id: "bluetooth-battery:" + device.id, symbol: "battery.25percent", title: device.name,
        detail: L("电量较低") + " · \(device.battery ?? 0)%", priority: 5))
    }
    if let tools {
      for timer in tools.state.timers {
        result.append(.init(id: "timer:" + timer.id.uuidString, symbol: timer.kind == .alarm ? "alarm.fill" : "timer",
          title: timer.ringing ? L("闹钟响铃") : timer.kind == .alarm ? L("闹钟") : L("计时"),
          detail: IslandTools.text(timer.seconds(at: Date())), priority: timer.ringing ? 0 : 3))
      }
      if tools.state.stopwatchStarted != nil || tools.state.stopwatchElapsed > 0 {
        result.append(.init(id: "stopwatch", symbol: "stopwatch", title: L("秒表"), detail: IslandTools.text(tools.stopwatchElapsed)))
      }
      if tools.awake { result.append(.init(id: "awake", symbol: "sun.max.fill", title: L("保持唤醒"), detail: "")) }

    }
    result.sort {
      let left = $0.privacy ? 1 : $0.priority
      let right = $1.privacy ? 1 : $1.priority
      return left == right ? $0.id < $1.id : left < right
    }
    let now = Date()
    let stateEvent = presentation.update(result, battery: metrics.battery, external: metrics.onExternalPower,
                                         charging: metrics.charging, now: now)
    if let transient, transient.expiry > now { result.append(transient.activity) }
    else { transient = nil }
    let visible = stateEvent ?? transient?.activity
    if compactActivity != visible { compactActivity = visible }
    if result != activities { activities = result }
    let monitored = monitorRows(microphone: microphone, mirroring: mirroring)
    if monitoredActivities != monitored { monitoredActivities = monitored }

  }

  private func monitorRows(microphone: Bool?, mirroring: Bool?) -> [IslandActivity] {
    let settings = store?.data.settings
    func row(_ id: String, _ symbol: String, _ title: String, _ value: String, detail: String = "") -> IslandActivity {
      .init(id: "monitor:" + id, symbol: symbol, title: L(title), detail: detail, statusValue: value)
    }
    let cameraInUse = activities.contains { $0.id == "camera" }
    let power = activities.first { ["charging", "low-battery"].contains($0.id) }
    let thermal = ProcessInfo.processInfo.thermalState
    var rows: [IslandActivity] = [
      .microphone(muted: microphoneMuted, inUse: microphone),
      .init(id: "camera", symbol: "video.fill", title: L("摄像头"),
        detail: cameraInUse ? L("使用中") : cameraAvailable ? L("未使用") : L("无设备"), privacy: true),
      row("power", power?.symbol ?? "battery.100percent", "电池", metrics.battery.map { "\($0)%" } ?? L("无电池"),
        detail: power.map { metrics.onExternalPower && !metrics.charging && (metrics.battery ?? 0) >= 100 ? "" : [$0.title, $0.supportingDetail].filter { !$0.isEmpty }.joined(separator: " · ") }
          ?? (metrics.battery != nil ? L("使用电池") : "")),
      row("network", online == false ? "wifi.slash" : "wifi", "网络",
        online.map { $0 ? L("已连接") : L("未连接") } ?? L("无法读取")),
      row("thermal", "thermometer.medium", "温度", thermal == .nominal ? L("正常") : thermal == .fair ? L("偏高") : L("设备温度较高")),
      row("caps-lock", "capslock.fill", "大写锁定", NSEvent.modifierFlags.contains(.capsLock) ? L("已开启") : L("未开启")),
      row("mirroring", "rectangle.on.rectangle", "屏幕镜像", mirroring.map { $0 ? L("使用中") : L("未使用") } ?? L("无法读取"))
    ]
    var inputName = L("无法读取")
    if let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
       let value = TISGetInputSourceProperty(source, kTISPropertyLocalizedName) {
      inputName = Unmanaged<CFString>.fromOpaque(value).takeUnretainedValue() as String
    }
    rows.append(row("input-source", "keyboard", "输入法", inputName))
    rows.append(row("frontmost", "app.fill", "前台应用", settings?.frontmostAppIntegration == true
      ? NSWorkspace.shared.frontmostApplication?.localizedName ?? L("无法读取") : L("已禁用")))
    rows.append(row("bluetooth", "wave.3.right", "蓝牙", settings?.bluetoothActivitiesEnabled != true ? L("已禁用")
      : !bluetooth.status.isEmpty ? L("不可用") : !bluetooth.ready ? L("无法读取") : bluetooth.devices.isEmpty ? L("未连接") : L("已连接"),
      detail: bluetooth.status))
    for (kind, symbol, title) in [(FileActivityItem.Kind.copying, "doc.on.doc", "拷贝"),
      (.receiving, "airplayaudio", "隔空投送"), (.downloading, "arrow.down.circle", "下载"),
      (.screenshot, "camera.viewfinder", "截图"), (.printing, "printer", "打印"),
      (.backup, "clock.arrow.circlepath", "备份"), (.volume, "externaldrive", "外接磁盘")] {
      let extended = [FileActivityItem.Kind.printing, .backup, .volume].contains(kind)
      let active = files.items.contains { $0.kind == kind }
      let value = extended && settings?.extendedSystemActivities != true ? L("已禁用")
        : !extended && (settings?.fileActivityBookmarks ?? []).isEmpty ? L("未设置")
        : !extended && (files.folders.isEmpty || files.folderMonitoringError != nil) ? L("无法读取")
        : kind == .printing && files.printingReadable != true ? L("无法读取")
        : kind == .backup && files.backupReadable != true ? L("无法读取")
        : kind == .volume && files.volumesReadable != true ? L("无法读取")
        : kind == .volume ? (active ? L("已连接") : L("未连接"))
        : kind == .screenshot && active ? L("已完成")
        : active ? L("使用中") : !extended && files.folderMonitoringError != nil ? L("无法读取") : L("未使用")
      rows.append(row("file-" + kind.rawValue, symbol, title, value))
    }
    if tools?.state.timers.contains(where: { $0.kind == .countdown }) != true {
      rows.append(row("timer", "timer", "计时", L("未使用")))
    }
    if tools?.state.timers.contains(where: { $0.kind == .alarm }) != true {
      rows.append(row("alarm", "alarm", "闹钟", L("未使用")))
    }
    if tools?.state.stopwatchStarted == nil && (tools?.state.stopwatchElapsed ?? 0) == 0 {
      rows.append(row("stopwatch", "stopwatch", "秒表", L("未使用")))
    }
    if tools?.awake != true { rows.append(row("awake", "sun.max.fill", "保持唤醒", L("未开启"))) }
    return rows
  }

  private func sampleMute() {
    var property = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
      mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var device: AudioObjectID = 0
    var size = UInt32(MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &property, 0, nil, &size, &device) == noErr,
      device != kAudioObjectUnknown else {
      if microphoneMuted != nil { microphoneMuted = nil }; inputDevice = 0; muteWritable = false
      return
    }
    inputDevice = device
    property = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute,
      mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
    var muted: UInt32 = 0
    size = UInt32(MemoryLayout<UInt32>.size)
    let status = AudioObjectGetPropertyData(device, &property, 0, nil, &size, &muted)
    let reading: Bool? = status == noErr ? muted != 0 : nil
    if microphoneMuted != reading { microphoneMuted = reading }
    var writable = DarwinBoolean(false)
    let writableReading = AudioObjectIsPropertySettable(device, &property, &writable) == noErr && writable.boolValue
    if muteWritable != writableReading { muteWritable = writableReading }
  }
  func toggleMicrophoneMute() {
    // Refresh the selected device immediately before the user-requested write.
    sampleMute()
    guard canMuteMicrophone, let microphoneMuted else { error = L("当前输入设备不支持系统静音。"); return }
    var property = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute,
      mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
    var value: UInt32 = microphoneMuted ? 0 : 1
    let status = AudioObjectSetPropertyData(inputDevice, &property, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
    if status != noErr { error = L("无法更改麦克风静音状态：{0}", status) }
    else { error = nil }
    sample()
  }

  // Process flags can report active input without a reported input device.
  // Read the route with the flag without starting audio I/O.
  static func microphoneReading() -> Bool? {
    guard let processes = audioObjects(kAudioHardwarePropertyProcessObjectList,
      of: AudioObjectID(kAudioObjectSystemObject), scope: kAudioObjectPropertyScopeGlobal) else { return nil }
    return microphoneReading(in: processes, inputRunning: { object in
      var flag: UInt32 = 0
      var size = UInt32(MemoryLayout<UInt32>.size)
      var property = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyIsRunningInput,
        mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
      guard AudioObjectGetPropertyData(object, &property, 0, nil, &size, &flag) == noErr else { return nil }
      return flag != 0
    }, inputDevices: { object in
      audioObjects(kAudioProcessPropertyDevices, of: object, scope: kAudioObjectPropertyScopeInput)
    })
  }

  static func microphoneReading(in processes: [AudioObjectID],
                               inputRunning: (AudioObjectID) -> Bool?,
                               inputDevices: (AudioObjectID) -> [AudioObjectID]?) -> Bool? {
    var unknown = false
    for process in processes {
      guard let running = inputRunning(process) else {
        unknown = true
        continue
      }
      guard running else { continue }
      if inputDevices(process)?.contains(where: { $0 != kAudioObjectUnknown }) == true { return true }
      unknown = true
    }
    return unknown ? nil : false
  }

  private static func audioObjects(_ selector: AudioObjectPropertySelector, of owner: AudioObjectID,
                                  scope: AudioObjectPropertyScope) -> [AudioObjectID]? {
    var address = AudioObjectPropertyAddress(mSelector: selector,
      mScope: scope, mElement: kAudioObjectPropertyElementMain)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(owner, &address, 0, nil, &size) == noErr else { return nil }
    let idSize = MemoryLayout<AudioObjectID>.size
    let count = Int(size) / idSize
    guard count > 0 else { return [] }
    var objects = [AudioObjectID](repeating: 0, count: count)
    let status = objects.withUnsafeMutableBytes {
      AudioObjectGetPropertyData(owner, &address, 0, nil, &size, $0.baseAddress!)
    }
    guard status == noErr else { return nil }
    return Array(objects.prefix(Int(size) / idSize))
  }
}

struct IslandActivityIndicator: View {
  var activity: IslandActivity?
  var body: some View {
    if let activity {
      VStack(spacing: 2) {
        Image(systemName: activity.symbol).font(.system(size: 13, weight: .semibold))
        if activity.id == "charging" || activity.id.hasPrefix("timer:") || activity.id == "stopwatch" {
          Text(activity.detail.components(separatedBy: " · ")[0]).font(.system(size: 7)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
        }
      }.foregroundStyle(activity.tint)
        .help(activity.title + " " + activity.detail)
        .accessibilityLabel(activity.title + " " + activity.detail)
    }
  }
}

struct IslandActivityList: View {
  @Environment(\.dismiss) private var dismiss
  @ObservedObject var activities: SystemActivities
  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 10) {
        SymbolBadge(symbol: "waveform.path", color: Style.blue)
        Text(L("系统状态")).font(.system(size: 14, weight: .semibold))
        Spacer()
        Button(L("完成")) { dismiss() }.keyboardShortcut(.cancelAction)
      }.padding(16)
      IslandPopoverScroll {
        content.padding(.horizontal, 16).padding(.bottom, 16)
      }.frame(height: min(480, max(300, CGFloat(activities.monitoredActivities.count + activities.files.items.count + activities.bluetooth.devices.count) * 64 + 160)))
    }.frame(width: 380).buttonStyle(PillButtonStyle()).preferredColorScheme(.dark)
  }
  private var content: some View {
    VStack(alignment: .leading, spacing: 12) {
      let states = activities.monitoredActivities
      if !states.isEmpty {
        GroupCard("", background: .white.opacity(0.07)) {
          ForEach(Array(states.enumerated()), id: \.element.id) { index, activity in
            if index > 0 { DottedDivider() }
            HStack(alignment: .top, spacing: 11) {
              SymbolBadge(symbol: activity.symbol, color: activity.tint)
              Text(activity.title).font(.system(size: 13)).frame(minHeight: 28, alignment: .leading)
              Spacer(minLength: 8)
              VStack(alignment: .trailing, spacing: 3) {
                HStack(spacing: 8) {
                  if let value = activity.trailingValue {
                    Text(value).font(.system(size: 13, weight: .medium)).monospacedDigit().lineLimit(1)
                  }
                  if activity.id == "microphone" {
                    Button { activities.toggleMicrophoneMute() } label: {
                      Image(systemName: activity.symbol)
                    }.buttonStyle(CircleButtonStyle())
                      .help(!activities.canMuteMicrophone ? L("当前输入设备不支持系统静音。")
                        : activities.microphoneMuted == true ? L("取消麦克风静音") : L("静音默认麦克风"))
                      .accessibilityLabel(activities.microphoneMuted == true ? L("取消麦克风静音") : L("静音默认麦克风"))
                      .disabled(!activities.canMuteMicrophone)
                  }
                }.frame(minHeight: 28, alignment: .trailing)
                if !activity.supportingDetail.isEmpty {
                  Text(activity.supportingDetail).font(.system(size: 11)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
                }
              }.layoutPriority(1)
            }.frame(minHeight: 32)
          }
        }
      }
      if let tools = activities.tools, !tools.state.timers.isEmpty || tools.state.stopwatchStarted != nil
        || tools.state.stopwatchElapsed > 0 || tools.awake || tools.error != nil {
        IslandToolsList(tools: tools)
      }
      if !activities.bluetooth.devices.isEmpty {
        BluetoothActivityList(bluetooth: activities.bluetooth)
      }
      if !activities.files.items.isEmpty || activities.files.error != nil {
        FileActivityList(files: activities.files)
      }
      ChipLayout(spacing: 6, alignment: .trailing) {
        Button(L("打开活动监视器")) {
          if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") { NSWorkspace.shared.open(url) }
        }
        Button(L("打开显示器设置")) {
          if let url = URL(string: "x-apple.systempreferences:com.apple.Displays-Settings.extension") { NSWorkspace.shared.open(url) }
        }
      }
      if let error = activities.error { Text(error).font(.system(size: 11)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
    }
  }
}
