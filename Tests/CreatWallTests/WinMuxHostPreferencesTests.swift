import AppKit
import Carbon
import Common
import Foundation
import MASShortcut
import Testing
@testable import AppBundle

@Suite(.serialized) @MainActor
struct WinMuxHostPreferencesTests {
  private func temporaryConfig() throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let url = directory.appendingPathComponent("settings.toml")
    try String(contentsOf: defaultConfigUrl, encoding: .utf8).write(to: url, atomically: true, encoding: .utf8)
    return url
  }

  @Test func invalidExistingConfigRemainsEditableAndInvalidSavePreservesFile() async throws {
    let url = try temporaryConfig()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let invalid = "automatically-tile-new-windows = 'not-a-bool'\n"
    try invalid.write(to: url, atomically: true, encoding: .utf8)
    var reloads = 0
    let editor = WinMuxHostPreferences(url: url, reload: { _ in reloads += 1; return true })
    #expect(editor.text == invalid)
    #expect(editor.error != nil)
    #expect(await editor.save(invalid) == false)
    #expect(try String(contentsOf: url, encoding: .utf8) == invalid)
    #expect(reloads == 0)
  }

  @Test func nativeSaveWhileStoppedPersistsOptionsWithoutRunningEventActions() async throws {
    let url = try temporaryConfig()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let oldConfig = config, oldURL = configUrl, oldReady = isWinMuxRuntimeReady, oldMode = activeMode
    defer { config = oldConfig; configUrl = oldURL; isWinMuxRuntimeReady = oldReady; activeMode = oldMode }
    let marker = url.deletingLastPathComponent().appendingPathComponent("hook-ran")
    isWinMuxRuntimeReady = false
    let editor = WinMuxHostPreferences(url: url, reload: { try await reloadConfig(forceConfigUrl: $0) })
    #expect(!editor.bool(.forceTiling))
    #expect(editor.windowDragLayoutTrigger == "option")
    #expect(!editor.validate("window-drag-layout-trigger = 'invalid'"))
    await editor.set(.forceTiling, to: true)
    await editor.set(.autoTile, to: true)
    await editor.setWindowDragLayoutTrigger("control")
    await editor.set(.shake, to: true)
    await editor.set(.autoHide, to: false)
    await editor.set(.expanded, to: true)
    await editor.set(.width, to: 300)
    await editor.set(.collapsedWidth, to: 50)
    for option in WinMuxNumberPreference.allCases where option != .width && option != .collapsedWidth {
      await editor.set(option, to: 12)
      #expect(editor.number(option) == 12)
    }
    await editor.setOrientation("vertical")
    let withHooks = updateSettingsScalarConfig(in: editor.text, section: nil, key: "on-mode-changed",
      renderedValue: "['exec-and-forget /usr/bin/touch \(marker.path)']")
    #expect(await editor.save(withHooks))
    #expect(editor.error == nil)
    #expect(config.automaticallyTileNewWindows)
    #expect(config.windowDragLayoutTrigger == .control)
    #expect(config.enableShakeToToggleTiling && !config.workspaceSidebar.autoHide && config.workspaceSidebar.alwaysExpanded)
    #expect(config.workspaceSidebar.width == 300 && config.workspaceSidebar.collapsedWidth == 50)
    #expect(editor.orientation == "vertical")
    #expect(!FileManager.default.fileExists(atPath: marker.path))
    #expect(RunSessionGuard.isServerEnabled == nil)
    let reopened = WinMuxHostPreferences(url: url, reload: { _ in true })
    #expect(reopened.bool(.forceTiling))
    #expect(reopened.bool(.autoTile))
    #expect(reopened.windowDragLayoutTrigger == "control")
    #expect(reopened.number(.outerBottom) == 12)
  }

  @Test func everyOfferedShortcutCanBeAssignedReadAndCleared() async throws {
    let url = try temporaryConfig()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let oldConfig = config, oldURL = configUrl, oldReady = isWinMuxRuntimeReady, oldMode = activeMode
    let oldConflict = WinMuxHostSettings.shortcutConflict
    defer {
      config = oldConfig; configUrl = oldURL; isWinMuxRuntimeReady = oldReady; activeMode = oldMode
      WinMuxHostSettings.shortcutConflict = oldConflict
    }
    isWinMuxRuntimeReady = false
    WinMuxHostSettings.shortcutConflict = nil
    let editor = WinMuxHostPreferences(url: url, reload: { try await reloadConfig(forceConfigUrl: $0) })
    let shortcut = try #require(MASShortcut(keyCode: 38, modifierFlags: [.command, .control, .option, .shift]))
    #expect(!editor.shortcuts.contains { $0.id.hasPrefix("workspace-") || $0.id.hasPrefix("move-workspace-") })
    let windowActionPrefixes = ["focus-", "move-", "split-", "join-", "swap-"]
    let windowActionIDs = editor.shortcuts.map(\.id).filter { id in
      !id.hasPrefix("move-workspace-") && windowActionPrefixes.contains { id.hasPrefix($0) }
    }
    #expect(windowActionIDs == ["focus-next", "move-next", "join-auto"])
    for action in editor.shortcuts {
      await editor.setShortcut(shortcut, for: action)
      #expect(editor.error == nil, "assign \(action.id): \(editor.error ?? "")")
      #expect(editor.shortcut(action)?.isEqual(shortcut) == true, "read \(action.id)")
      await editor.setShortcut(nil, for: action)
      #expect(editor.error == nil, "clear \(action.id)")
      #expect(editor.shortcut(action) == nil, "cleared \(action.id)")
    }
    #expect(config.modes[mainModeId]?.bindings.isEmpty != false)
    #expect(RunSessionGuard.isServerEnabled == nil)
  }

  @Test func retiredBindingsDoNotBlockRecorderAndOtherChordsRemainProtected() async throws {
    let url = try temporaryConfig()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let original = """
      config-version = 2
      [mode.main.binding]
      # retain this comment
      shift-alt-j = 'workspace next'
      alt-k = ['focus left', 'balance-sizes']
      [mode.advanced.binding]
      alt-l = 'swap left'
      """
    try original.write(to: url, atomically: true, encoding: .utf8)
    let oldConflict = WinMuxHostSettings.shortcutConflict
    defer { WinMuxHostSettings.shortcutConflict = oldConflict }
    WinMuxHostSettings.shortcutConflict = nil
    var reloads = 0
    let editor = WinMuxHostPreferences(url: url, reload: { _ in reloads += 1; return true })
    let action = try #require(editor.shortcuts.first { $0.id == "move-next" })
    #expect(editor.shortcut(action) == nil)
    #expect(try String(contentsOf: url, encoding: .utf8) == original)

    let reserved = MASShortcut(keyCode: kVK_ANSI_K, modifierFlags: [.option])
    await editor.setShortcut(reserved, for: action)
    #expect(editor.error != nil)
    #expect(reloads == 0)
    #expect(try String(contentsOf: url, encoding: .utf8) == original)

    let reclaimed = try #require(MASShortcut(keyCode: kVK_ANSI_J, modifierFlags: [.option, .shift]))
    await editor.setShortcut(reclaimed, for: action)
    #expect(editor.error == nil)
    #expect(editor.shortcut(action)?.isEqual(reclaimed) == true)
    #expect(reloads == 1)
    let updated = try String(contentsOf: url, encoding: .utf8)
    #expect(updated.contains("# retain this comment"))
    #expect(updated.contains("alt-k = ['focus left', 'balance-sizes']"))
    #expect(updated.contains("alt-l = 'swap left'"))
    let reopened = WinMuxHostPreferences(url: url, reload: { _ in true })
    #expect(reopened.shortcut(action)?.isEqual(reclaimed) == true)
  }

  @Test func reservedShortcutIsRejectedBeforeWritingOrReloading() async throws {
    let url = try temporaryConfig()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let original = try Data(contentsOf: url)
    let oldConflict = WinMuxHostSettings.shortcutConflict
    defer { WinMuxHostSettings.shortcutConflict = oldConflict }
    WinMuxHostSettings.shortcutConflict = { _ in "Reserved shortcut" }
    var reloads = 0
    let editor = WinMuxHostPreferences(url: url, reload: { _ in reloads += 1; return true })
    let action = try #require(editor.shortcuts.first)
    await editor.setShortcut(MASShortcut(keyCode: 38, modifierFlags: [.control, .option]), for: action)
    #expect(editor.error == "Reserved shortcut")
    #expect(try Data(contentsOf: url) == original)
    #expect(reloads == 0)
  }

  @Test func letterAndFunctionKeyCodesSurviveNativeBindingRoundTrip() async throws {
    let url = try temporaryConfig()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let oldConfig = config, oldURL = configUrl, oldReady = isWinMuxRuntimeReady, oldMode = activeMode
    let oldConflict = WinMuxHostSettings.shortcutConflict
    defer {
      config = oldConfig; configUrl = oldURL; isWinMuxRuntimeReady = oldReady; activeMode = oldMode
      WinMuxHostSettings.shortcutConflict = oldConflict
    }
    isWinMuxRuntimeReady = false
    WinMuxHostSettings.shortcutConflict = nil
    let editor = WinMuxHostPreferences(url: url, reload: { try await reloadConfig(forceConfigUrl: $0) })
    let action = try #require(editor.shortcuts.first)
    for keyCode in [kVK_ANSI_K, kVK_F6] {
      let recorded = try #require(MASShortcut(keyCode: keyCode, modifierFlags: [.control, .option, .shift]))
      await editor.setShortcut(recorded, for: action)
      #expect(editor.error == nil)
      let restored = try #require(editor.shortcut(action))
      #expect(restored.keyCode == keyCode)
      #expect(restored.isEqual(recorded))
      let reopened = WinMuxHostPreferences(url: url, reload: { _ in true })
      #expect(reopened.shortcut(action)?.keyCode == keyCode)
      await editor.setShortcut(nil, for: action)
    }
  }

  @Test func failedApplyRestoresPreviousFileAndRuntimeConfiguration() async throws {
    let url = try temporaryConfig()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let original = try Data(contentsOf: url)
    let oldConfig = config, oldURL = configUrl, oldMode = activeMode
    defer { config = oldConfig; configUrl = oldURL; activeMode = oldMode }
    config.automaticallyTileNewWindows = false
    let editor = WinMuxHostPreferences(url: url, reload: { _ in
      config.automaticallyTileNewWindows = true
      throw CocoaError(.fileReadUnknown)
    })
    await editor.set(.autoTile, to: true)
    #expect(editor.error != nil)
    #expect(!config.automaticallyTileNewWindows)
    #expect(try Data(contentsOf: url) == original)
    #expect(!editor.bool(.autoTile))
  }

  @Test func diskRollbackFailureStillRestoresPreviousRuntimeConfiguration() async throws {
    let url = try temporaryConfig()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let oldConfig = config, oldURL = configUrl, oldMode = activeMode
    defer { config = oldConfig; configUrl = oldURL; activeMode = oldMode }
    config.automaticallyTileNewWindows = false
    let editor = WinMuxHostPreferences(url: url, reload: { location in
      config.automaticallyTileNewWindows = true
      try FileManager.default.removeItem(at: location)
      try FileManager.default.createDirectory(at: location, withIntermediateDirectories: false)
      throw CocoaError(.fileReadUnknown)
    })
    await editor.set(.autoTile, to: true)
    #expect(editor.error != nil)
    #expect(!config.automaticallyTileNewWindows)
    #expect(configUrl == oldURL)
    #expect(!editor.bool(.autoTile))
  }

  @Test func explicitImportConvertsOnlySelectedSourceIntoAnUnappliedDraft() throws {
    let url = try temporaryConfig()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let original = try Data(contentsOf: url)
    let originalRuntimeTile = config.automaticallyTileNewWindows
    let originalRuntimeURL = configUrl
    let sourceURL = url.deletingLastPathComponent().appendingPathComponent("aerospace.toml")
    let source = """
      [mode.main.binding]
      alt-j = 'layout accordion'
      alt-k = 'exec-and-forget echo $AEROSPACE_FOCUSED_WORKSPACE'
      """
    try source.write(to: sourceURL, atomically: true, encoding: .utf8)
    var reloads = 0
    let editor = WinMuxHostPreferences(url: url, reload: { _ in reloads += 1; return true })
    let imported = try #require(editor.importCandidate(from: sourceURL, aerospace: true))
    #expect(editor.error == nil)
    #expect(imported.contains("layout tab-group"))
    #expect(imported.contains("$WINMUX_FOCUSED_WORKSPACE"))
    #expect(!imported.contains("$AEROSPACE_FOCUSED_WORKSPACE"))
    #expect(parseConfig(imported).errors.isEmpty)
    #expect(try String(contentsOf: sourceURL, encoding: .utf8) == source)
    #expect(try Data(contentsOf: url) == original)
    #expect(editor.text == String(data: original, encoding: .utf8))
    #expect(config.automaticallyTileNewWindows == originalRuntimeTile)
    #expect(configUrl == originalRuntimeURL)
    #expect(reloads == 0)
    let nativeURL = url.deletingLastPathComponent().appendingPathComponent("winmux.toml")
    try original.write(to: nativeURL)
    #expect(editor.importCandidate(from: nativeURL, aerospace: false) == editor.text)
    #expect(reloads == 0)
  }

  @Test func invalidImportedSourceRemainsEditableWithoutChangingCurrentSettings() throws {
    let url = try temporaryConfig()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let original = try Data(contentsOf: url)
    let sourceURL = url.deletingLastPathComponent().appendingPathComponent("invalid.toml")
    let invalid = "[mode.main.binding\n"
    try invalid.write(to: sourceURL, atomically: true, encoding: .utf8)
    var reloads = 0
    let editor = WinMuxHostPreferences(url: url, reload: { _ in reloads += 1; return true })
    for aerospace in [false, true] {
      #expect(editor.importCandidate(from: sourceURL, aerospace: aerospace) == invalid)
      #expect(editor.error != nil)
    }
    #expect(editor.text == String(data: original, encoding: .utf8))
    #expect(try Data(contentsOf: url) == original)
    #expect(try String(contentsOf: sourceURL, encoding: .utf8) == invalid)
    #expect(reloads == 0)
  }

  @Test func externalNativeReloadRefreshesControlsAndNextStepUsesLatestValue() async throws {
    let url = try temporaryConfig()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let oldConfig = config, oldURL = configUrl, oldReady = isWinMuxRuntimeReady, oldMode = activeMode
    defer { config = oldConfig; configUrl = oldURL; isWinMuxRuntimeReady = oldReady; activeMode = oldMode }
    isWinMuxRuntimeReady = false
    let editor = WinMuxHostPreferences(url: url, reload: { try await reloadConfig(forceConfigUrl: $0) })
    await editor.set(.innerHorizontal, to: 12)
    #expect(editor.number(.innerHorizontal) == 12)
    let external = updateSettingsScalarConfig(in: editor.text, section: "gaps", key: "inner.horizontal", renderedValue: "18")
    try external.write(to: url, atomically: true, encoding: .utf8)
    let revision = ShortcutSettingsModel.shared.settingsRevision
    var dryRun = ReloadConfigCmdArgs(rawArgs: [])
    dryRun.dryRun = true
    var output = ""
    #expect(try await reloadConfig(args: dryRun, forceConfigUrl: url, stdout: &output))
    #expect(ShortcutSettingsModel.shared.settingsRevision == revision)
    #expect(editor.number(.innerHorizontal) == 12)
    #expect(try await reloadConfig(forceConfigUrl: url))
    #expect(editor.number(.innerHorizontal) == 18)
    let appliedRevision = ShortcutSettingsModel.shared.settingsRevision
    try "[invalid".write(to: url, atomically: true, encoding: .utf8)
    var invalid = ReloadConfigCmdArgs(rawArgs: [])
    invalid.noGui = true
    #expect(try await reloadConfig(args: invalid, forceConfigUrl: url, stdout: &output) == false)
    #expect(ShortcutSettingsModel.shared.settingsRevision == appliedRevision)
    #expect(editor.number(.innerHorizontal) == 18)
    try external.write(to: url, atomically: true, encoding: .utf8)
    await editor.set(.innerHorizontal, to: editor.number(.innerHorizontal) + 1)
    #expect(editor.number(.innerHorizontal) == 19)
    let reopened = WinMuxHostPreferences(url: url, reload: { _ in true })
    #expect(reopened.number(.innerHorizontal) == 19)
  }

  @Test func successfulNativeReloadPreservesEditorTextAndValidationError() async throws {
    let url = try temporaryConfig()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let oldConfig = config, oldURL = configUrl, oldReady = isWinMuxRuntimeReady, oldMode = activeMode
    defer { config = oldConfig; configUrl = oldURL; isWinMuxRuntimeReady = oldReady; activeMode = oldMode }
    isWinMuxRuntimeReady = false
    let editor = WinMuxHostPreferences(url: url, reload: { try await reloadConfig(forceConfigUrl: $0) })
    let editingText = editor.text
    #expect(!editor.validate("[invalid draft"))
    let validationError = editor.error
    let external = updateSettingsScalarConfig(in: editingText, section: "gaps", key: "inner.horizontal", renderedValue: "18")
    try external.write(to: url, atomically: true, encoding: .utf8)
    #expect(try await reloadConfig(forceConfigUrl: url))
    #expect(editor.number(.innerHorizontal) == 18)
    #expect(editor.text == editingText)
    #expect(editor.error == validationError)
    // An explicit reopen/reload, after dismissing the draft, reads the latest source.
    editor.load()
    #expect(editor.text == external)
    #expect(editor.error == nil)
  }
}
