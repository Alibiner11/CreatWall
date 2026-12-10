import Testing
import Foundation
@testable import AppBundle

@Test @MainActor func embeddedDefaultConfigurationIsBundled() throws {
    let (configuration, errors) = parseConfig(try String(contentsOf: defaultConfigUrl, encoding: .utf8))
    #expect(errors.isEmpty)
    #expect(configuration.configVersion > 0)
}

@Test @MainActor func embeddedConfigurationRetiresGroupingAndPreservesTiling() throws {
    let raw = """
    after-startup-command = 'exec-and-forget echo forbidden'
    start-at-login = true
    default-root-container-layout = 'tab-group'
    auto-add-new-windows-to-tab-group = true
    [window-tabs]
    enabled = true
    [mode.main.binding]
    alt-tab = 'focus tab-next'
    alt-g = 'layout tab-group'
    alt-j = ['stack-with down', 'layout vertical']
    esc-g = 'stack-with right'
    """
    let (parsed, errors) = parseConfig(raw)
    #expect(errors.isEmpty)
    let configuration = embeddedConfiguration(parsed)
    #expect(!configuration.afterStartupCommand.isEmpty)
    #expect(!configuration.modes.isEmpty)
    #expect(configuration.startAtLogin)
    #expect(!configuration.autoReloadConfig)
    #expect(!configuration.allowsWindowGrouping)
    #expect(!configuration.windowTabs.enabled)
    #expect(!configuration.autoAddNewWindowsToTabGroup)
    #expect(configuration.defaultRootContainerLayout == .tiles)
    let mode = try #require(configuration.modes["main"])
    #expect(mode.bindings.values.map(\.descriptionWithKeyNotation) == ["alt-j"])
    #expect(mode.bindings.values.first?.commands.count == 2)
    #expect(mode.bindings.values.first?.commands.last is LayoutCommand)
    #expect(mode.sequenceBindings.isEmpty)
    #expect(configuration.workspaceSidebar.projectDeletionAction == .moveWindowsToFallback)
}

@Test func configurationUsesCreatWallStorage() {
    #expect(generatedConfigUrl() == embeddedStateDirectory().appendingPathComponent("settings.toml"))
    #expect(embeddedJournalURL() == embeddedStateDirectory().appendingPathComponent("recovery.json"))
    if let root = ProcessInfo.processInfo.environment["CREATWALL_WINDOW_MANAGEMENT_TEST_ROOT"] {
        #expect(embeddedStateDirectory().path == root)
    } else {
        #expect(embeddedStateDirectory().path.hasSuffix("CreatWall/WindowManagement"))
    }
}

@Test func embeddedReadOnlyUsesOnlyTheHostSpecificLaunchArgument() {
    #expect(embeddedServerArgs(arguments: ["CreatWall", "--window-management-read-only"]).isReadOnly)
    #expect(!embeddedServerArgs(arguments: ["CreatWall", "--read-only"]).isReadOnly)
    #expect(!embeddedServerArgs(arguments: ["CreatWall", "--unrelated-host-argument"]).isReadOnly)
}
