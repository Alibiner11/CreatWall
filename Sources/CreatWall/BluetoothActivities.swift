import AppKit
import Combine
import CoreBluetooth
import IOBluetooth
import IOKit
import SwiftUI

struct BluetoothActivityDevice: Identifiable, Equatable {
  let id: String
  let name: String
  let battery: Int?
}

@MainActor final class BluetoothActivities: NSObject, ObservableObject, CBCentralManagerDelegate {
  @Published private(set) var devices: [BluetoothActivityDevice] = []
  @Published private(set) var status = ""
  @Published private(set) var ready = false
  var onEvent: ((String, Bool) -> Void)?
  private var central: CBCentralManager?
  private var connection: IOBluetoothUserNotification?
  private var disconnections: [String: IOBluetoothUserNotification] = [:]
  private var subscriptions = Set<AnyCancellable>()
  private var poller: Timer?
  private var enabled = false
  private var knownDevices: [String: String] = [:]
  init(store: Store?, start: Bool = true) {
    super.init()
    guard start, let store else { return }
    store.$data.receive(on: RunLoop.main).sink { [weak self] document in
      self?.configure(document.settings.bluetoothActivitiesEnabled == true && document.settings.systemActivitiesEnabled != false)
    }.store(in: &subscriptions)
    configure(store.data.settings.bluetoothActivitiesEnabled == true && store.data.settings.systemActivitiesEnabled != false)
  }
  isolated deinit {
    connection?.unregister(); disconnections.values.forEach { $0.unregister() }; poller?.invalidate()
  }
  private func configure(_ active: Bool) {
    guard active != enabled else { return }
    enabled = active
    ready = false
    if active {
      central = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: false])
    } else {
      connection?.unregister(); connection = nil
      disconnections.values.forEach { $0.unregister() }; disconnections = [:]
      poller?.invalidate(); poller = nil; central = nil
      devices = []; knownDevices = [:]; status = ""
    }
  }
  nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
    Task { @MainActor [weak self] in self?.updateState() }
  }
  private func updateState() {
    guard enabled, let central else { return }
    ready = false
    guard CBCentralManager.authorization == .allowedAlways else {
      devices = []; status = L("请在系统设置中允许蓝牙访问。")
      return
    }
    guard central.state == .poweredOn else {
      devices = []
      status = central.state == .unsupported ? L("无设备") : central.state == .poweredOff ? L("蓝牙未开启") : L("无法读取")
      return
    }
    ready = true
    status = ""
    if connection == nil {
      connection = IOBluetoothDevice.register(forConnectNotifications: self, selector: #selector(connected(_:device:)))
    }
    sample(initial: knownDevices.isEmpty)
    if poller == nil {
      let timer = Timer(timeInterval: 120, repeats: true) { [weak self] _ in
        Task { @MainActor in self?.sample(initial: true) }
      }
      poller = timer; RunLoop.main.add(timer, forMode: .common)
    }
  }
  @objc nonisolated private func connected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
    Task { @MainActor [weak self] in self?.sample(initial: false) }
  }
  @objc nonisolated private func disconnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
    Task { @MainActor [weak self] in self?.sample(initial: false) }
  }
  private func sample(initial: Bool) {
    guard enabled, CBCentralManager.authorization == .allowedAlways, central?.state == .poweredOn else { return }
    let batteries = Self.batteryReadings()
    let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []
    let connected = paired.filter { $0.isConnected() }
    var next: [BluetoothActivityDevice] = []
    for device in connected {
      guard let address = device.addressString else { continue }
      let name = device.name ?? L("蓝牙设备")
      next.append(.init(id: address, name: name, battery: batteries[Self.normalizedAddress(address)]))
      if disconnections[address] == nil {
        disconnections[address] = device.register(forDisconnectNotification: self, selector: #selector(disconnected(_:device:)))
      }
    }
    let current = Dictionary(uniqueKeysWithValues: next.map { ($0.id, $0.name) })
    if !initial {
      for (id, name) in current where knownDevices[id] == nil { onEvent?(name, true) }
      for (id, name) in knownDevices where current[id] == nil { onEvent?(name, false) }
    }
    for id in Array(disconnections.keys) where current[id] == nil { disconnections.removeValue(forKey: id)?.unregister() }
    knownDevices = current
    next.sort { $0.id < $1.id }
    if devices != next { devices = next }
  }
  private static func normalizedAddress(_ value: String) -> String { value.lowercased().filter { $0.isHexDigit } }
  private static func batteryReadings() -> [String: Int] {
    var iterator: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleDeviceManagementHIDEventService"), &iterator) == KERN_SUCCESS else { return [:] }
    defer { IOObjectRelease(iterator) }
    var result: [String: Int] = [:]
    while true {
      let service = IOIteratorNext(iterator)
      guard service != 0 else { break }
      defer { IOObjectRelease(service) }
      func property(_ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
      }
      guard let address = property("DeviceAddress") as? String ?? property("BluetoothAddress") as? String,
        let percent = property("BatteryPercent") as? NSNumber, (0...100).contains(percent.intValue) else { continue }
      result[normalizedAddress(address)] = percent.intValue
    }
    return result
  }
}

struct BluetoothActivityList: View {
  @ObservedObject var bluetooth: BluetoothActivities
  var body: some View {
    if !bluetooth.devices.isEmpty || !bluetooth.status.isEmpty {
      GroupCard("", background: .white.opacity(0.07)) {
        ForEach(Array(bluetooth.devices.enumerated()), id: \.element.id) { index, device in
          if index > 0 { DottedDivider() }
          HStack(spacing: 11) {
            SymbolBadge(symbol: "wave.3.right", color: Style.color(.system))
            Text(device.name).font(.system(size: 13)).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
            if let battery = device.battery {
              Text("\(battery)%").font(.system(size: 13, weight: .medium)).monospacedDigit()
                .foregroundStyle(battery < 20 ? .red : .secondary)
            }
          }.frame(minHeight: 32)
        }
        if !bluetooth.status.isEmpty { Text(bluetooth.status).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
      }
    }
  }
}
