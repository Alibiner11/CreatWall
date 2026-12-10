import AppKit
import Carbon
import MASShortcut

struct WindowSidebarShortcut: Codable, Equatable {
  var keyCode: Int
  var modifiers: UInt
  static let standard = Self(keyCode: Int(kVK_ANSI_3), modifiers: NSEvent.ModifierFlags.control.union(.option).rawValue)
  static let disabled = Self(keyCode: -1, modifiers: 0)
  init(keyCode: Int, modifiers: UInt) { self.keyCode = keyCode; self.modifiers = modifiers }
  init(_ value: MASShortcut?) {
    self = value.map { Self(keyCode: $0.keyCode, modifiers: $0.modifierFlags.intersection([.command, .control, .option, .shift]).rawValue) } ?? .disabled
  }
  var value: MASShortcut? { keyCode < 0 ? nil : MASShortcut(keyCode: keyCode, modifierFlags: .init(rawValue: modifiers)) }
  var carbonModifiers: UInt32 {
    let flags = NSEvent.ModifierFlags(rawValue: modifiers)
    return (flags.contains(.command) ? UInt32(cmdKey) : 0)
      | (flags.contains(.control) ? UInt32(controlKey) : 0)
      | (flags.contains(.option) ? UInt32(optionKey) : 0)
      | (flags.contains(.shift) ? UInt32(shiftKey) : 0)
  }
  var conflictsWithIsland: Bool {
    keyCode == Int(kVK_ANSI_2) && carbonModifiers == UInt32(controlKey | optionKey)
  }
}
