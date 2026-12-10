import Foundation
import Testing
@testable import CreatWall

@Test @MainActor func windowManagementPreferenceSurvivesCleanupAndExplicitDisable() async throws {
  let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: directory) }
  let store = Store(directory: directory)
  let feature = WindowManagementFeature(store: store)
  #expect(store.data.settings.windowManagementEnabled == nil)
  await feature.restoreIfEnabled()
  #expect(!feature.running && !feature.busy && !feature.showAccessibilityPrompt)
  feature.reveal()
  #expect(feature.error == L("请先开启窗口管理。"))
  #expect(!feature.showAccessibilityPrompt)
  #expect(store.page == .home)
  store.data.settings.windowManagementEnabled = true
  // Shutdown cleanup must preserve the user's choice for the next launch.
  try await feature.stop()
  #expect(Store(directory: directory).data.settings.windowManagementEnabled == true)
  await feature.disable()
  let reopened = Store(directory: directory)
  #expect(reopened.data.settings.windowManagementEnabled == false)
  let next = WindowManagementFeature(store: reopened)
  await next.restoreIfEnabled()
  #expect(!next.running && !next.busy && !next.showAccessibilityPrompt)
}

@Test func oldWindowManagementSettingsStillDecode() throws {
  var old = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(Settings())) as? [String: Any])
  old.removeValue(forKey: "windowManagementEnabled")
  let settings = try JSONDecoder().decode(Settings.self, from: JSONSerialization.data(withJSONObject: old))
  #expect(settings.windowManagementEnabled == nil)
}
