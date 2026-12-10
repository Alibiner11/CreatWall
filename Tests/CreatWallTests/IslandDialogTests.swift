import AppKit
import SwiftUI
import Testing
@testable import CreatWall

@Suite(.serialized) @MainActor
struct IslandDialogTests {
  @Test func islandDialogsNeverAttachToOrMoveTheTopEdgePanel() async throws {
    _ = NSApplication.shared
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = Store(directory: root)
    store.data.settings.autoCollapse = false
    store.data.settings.windowManagementEnabled = false
    let suite = "CreatWall.DialogTests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = AppModel(store: store, weather: Weather(defaults: defaults, automaticallyRefresh: false))
    for form in IslandForm.allCases {
      store.data.settings.islandForm = form
      let island = IslandController(model: model, screen: try #require(NSScreen.main), present: false)
      island.pinned = true
      island.expand()
      try await Task.sleep(for: .milliseconds(500))
      let originalFrame = island.panel.frame
      let dialog = IslandDialogWindow()
      var closes = 0
      for id in ["todo", "folder", "shortcut"] {
        island.panel.makeKeyAndOrderFront(nil)
        let task = TaskItem(title: "Dialog regression")
        dialog.show(title: "Dialog regression", id: id, size: CGSize(width: 500, height: 600), onClose: { closes += 1 }) { close in
          TaskEditor(store: store, task: task, isNew: false, closeAction: close)
        }
        let window = try #require(dialog.window)
        #expect(window.sheetParent == nil && window.parent == nil)
        #expect(island.panel.attachedSheet == nil)
        #expect(window.identifier?.rawValue == "CreatWall.IslandDialog." + id)
        #expect(window.appearance?.bestMatch(from: [.aqua, .darkAqua]) == .aqua)
        try await Task.sleep(for: .milliseconds(100))
        #expect(island.panel.frame == originalFrame)
        window.performClose(nil)
        #expect(dialog.window == nil && window.contentView == nil)
        #expect(island.panel.frame == originalFrame)
      }
      #expect(closes == 3)
      dialog.close()
      #expect(closes == 3)
      #expect(store.data.tasks.isEmpty)
      island.close()
    }
  }
}
