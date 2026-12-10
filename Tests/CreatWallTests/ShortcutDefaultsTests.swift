import AppKit
import SwiftUI
import Testing
@testable import CreatWall

@Test @MainActor func shortcutDefaultsComeFromLibraryOnceAndRespectRemovalAcrossReload() throws {
  let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: directory) }
  let store = Store(directory: directory)
  store.initializeShortcutDefaults(from: [])
  #expect(store.data.settings.shortcutDefaultsInitialized != true)
  let names = ["First shortcut", "Second shortcut", "Third shortcut"]
  store.initializeShortcutDefaults(from: names)
  let selected = store.data.pinnedShortcuts
  #expect(selected.count == 2 && Set(selected).count == 2 && selected.allSatisfy(names.contains))
  store.initializeShortcutDefaults(from: ["A replacement"])
  #expect(store.data.pinnedShortcuts == selected)
  store.setPinnedShortcuts(Array(selected.dropFirst()))
  store.initializeShortcutDefaults(from: names)
  #expect(store.data.pinnedShortcuts.count == 1)
  store.setPinnedShortcuts([])
  let restored = Store(directory: directory)
  restored.initializeShortcutDefaults(from: names)
  #expect(restored.data.pinnedShortcuts.isEmpty && restored.data.settings.shortcutDefaultsInitialized == true)
  restored.setPinnedShortcuts([names[2]])
  #expect(Store(directory: directory).data.pinnedShortcuts == [names[2]])
}

@Test @MainActor func existingShortcutChoicesAreKeptAndThreePillsFitTheIsland() throws {
  let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: directory) }
  let store = Store(directory: directory)
  store.data.pinnedShortcuts = ["已有快捷指令"]
  store.initializeShortcutDefaults(from: ["Other"])
  #expect(store.data.pinnedShortcuts == ["已有快捷指令"])
  store.setPinnedShortcuts(["开始工作", "休息一下"])
  let shortcuts = Shortcuts()
  let widget = ShortcutsWidget(store: store, shortcuts: shortcuts, onRun: { _ in }, onAdd: {})
  let renderer = ImageRenderer(content: widget.background(Color(white: 0.035)))
  renderer.scale = 3
  let image = try #require(renderer.cgImage)
  #expect(image.width == 414 && image.height == 336)
  if let path = ProcessInfo.processInfo.environment["CREATWALL_WIDGET_PREVIEW_DIR"] {
    let data = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
    try data.write(to: URL(fileURLWithPath: path).appendingPathComponent("shortcuts.png"))
  }
}
