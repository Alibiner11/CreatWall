import AppKit
import Carbon
import Foundation
import Testing
@testable import CreatWall

@Test func sidebarShortcutPreservesLegacySettingsAndCustomBinding() throws {
    var old = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(Settings())) as? [String: Any])
    old.removeValue(forKey: "windowSidebarShortcut")
    let settings = try JSONDecoder().decode(Settings.self, from: JSONSerialization.data(withJSONObject: old))
    #expect(settings.windowSidebarShortcut == nil)
    #expect(WindowSidebarShortcut.standard.carbonModifiers == UInt32(controlKey | optionKey))
    var custom = settings
    custom.windowSidebarShortcut = .init(keyCode: Int(kVK_ANSI_4), modifiers: NSEvent.ModifierFlags.control.union(.option).rawValue)
    #expect(try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(custom)).windowSidebarShortcut == custom.windowSidebarShortcut)
    #expect(!WindowSidebarShortcut.standard.conflictsWithIsland)
    #expect(WindowSidebarShortcut(keyCode: Int(kVK_ANSI_2), modifiers: WindowSidebarShortcut.standard.modifiers).conflictsWithIsland)
    #expect(WindowSidebarShortcut.disabled.value == nil)
}
