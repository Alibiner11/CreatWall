@testable import AppBundle
import Common
import Foundation
import XCTest

@MainActor
final class ConfigBootstrapTest: XCTestCase {
    func testStarterConfigParses() {
        let (parsedConfig, errors) = parseConfig(starterConfigText())
        assertEquals(errors, [])

        let bindings: [(String, String)] = parsedConfig.modes["main"]?.bindings.values.map {
            ($0.descriptionWithKeyNotation, $0.commands.prettyDescription)
        } ?? []
        let bindingMap: [String: String] = Dictionary(uniqueKeysWithValues: bindings)

        XCTAssertFalse(bindingMap.values.contains { ["focus next", "move next", "join-with auto"].contains($0) })
        XCTAssertEqual(bindingMap["alt-space"], "layout horizontal vertical")
        XCTAssertEqual(bindingMap["ctrl-f"], "open-sidebar")
        XCTAssertNil(bindingMap["alt-h"])
        XCTAssertNil(bindingMap["alt-1"])
        XCTAssertNil(bindingMap["alt-0"])
        XCTAssertNil(bindingMap["alt-tab"])
        XCTAssertNil(bindingMap["alt-shift-tab"])
        XCTAssertEqual(bindingMap["alt-n"], "focus dfs-next")
        XCTAssertNil(bindingMap["alt-shift-h"])
        XCTAssertNil(bindingMap["cmd-shift-h"])
        XCTAssertNil(bindingMap["ctrl-cmd-shift-h"])
        XCTAssertNil(bindingMap["alt-cmd-j"])
        XCTAssertNil(bindingMap["alt-cmd-k"])
        XCTAssertEqual(bindingMap["cmd-shift-i"], "balance-sizes")
        XCTAssertNil(bindingMap["ctrl-1"])
        XCTAssertNil(bindingMap["ctrl-0"])
        XCTAssertNil(bindingMap["ctrl-t"])
        XCTAssertNil(bindingMap["ctrl-h"])
        XCTAssertNil(bindingMap["cmd-ctrl-h"])
        XCTAssertNil(bindingMap["alt-shift-1"])
        XCTAssertNil(bindingMap["ctrl-shift-0"])
        XCTAssertNil(bindingMap["ctrl-shift-h"])
        XCTAssertEqual(bindingMap["alt-shift-t"], "layout floating tiling")
        XCTAssertEqual(bindingMap["alt-shift-m"], "fullscreen")
        XCTAssertNil(bindingMap["alt-slash"])
        XCTAssertNil(bindingMap["alt-comma"])
        XCTAssertFalse(embeddedConfiguration(parsedConfig).windowTabs.enabled)
        XCTAssertEqual(parsedConfig.windowTabs.height, 36)
        XCTAssertTrue(parsedConfig.workspaceSidebar.enabled)
        XCTAssertEqual(parsedConfig.workspaceSidebar.width, 240)
        XCTAssertFalse(parsedConfig.autoReloadConfig)
        if case .constant(let horizontalGap) = parsedConfig.gaps.inner.horizontal {
            XCTAssertEqual(horizontalGap, 0)
        } else {
            XCTFail("Expected constant horizontal gap")
        }
        if case .constant(let verticalGap) = parsedConfig.gaps.inner.vertical {
            XCTAssertEqual(verticalGap, 0)
        } else {
            XCTFail("Expected constant vertical gap")
        }
        if case .constant(let outerLeftGap) = parsedConfig.gaps.outer.left {
            XCTAssertEqual(outerLeftGap, 0)
        } else {
            XCTFail("Expected constant outer left gap")
        }
        XCTAssertEqual(parsedConfig.configVersion, 2)
    }

    func testReadConfigRetiresMainDirectionalChordsWithoutRewritingSource() throws {
        let source = """
            config-version = 2
            # comment retained
            [mode.main.binding]
            alt-h = 'focus left'
            shift-alt-j = 'move down'
            cmd-shift-k = 'join-with up'
            alt-cmd-l = 'swap right'
            alt-y = ['focus right', 'balance-sizes']
            alt-x = 'focus --ignore-floating right'
            alt-z = 'workspace 1'
            alt-shift-j = 'move next'
            [mode.advanced.binding]
            alt-h = 'focus left'
            alt-l = 'swap right'
            """
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("winmux-settings-\(UUID()).toml")
        try source.write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }
        let first = try readConfig(forceConfigUrl: url).get()
        let second = try readConfig(forceConfigUrl: url).get()
        XCTAssertEqual(first.0.modes, second.0.modes)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), source)
        let mainBindings = try XCTUnwrap(first.0.modes[mainModeId]?.bindings)
        XCTAssertEqual(Set(mainBindings.values.map(\.descriptionWithKeyNotation)), ["alt-y", "alt-x", "alt-shift-j"])
        XCTAssertEqual(Set(first.0.modes["advanced"]?.bindings.values.map { $0.commands.prettyDescription } ?? []),
                       ["focus left", "swap right"])
    }

    func testWorkspaceShortcutsAreRetiredAcrossModesAndInputKinds() {
        let source = """
            config-version = 2
            [mode.main.binding]
            ctrl-alt-1 = 'workspace 1'
            ctrl-shift-2 = 'move-node-to-workspace --focus-follows-window 2'
            alt-z = 'workspace-back-and-forth'
            a-b = 'workspace next'
            alt-x = ['workspace prev', 'balance-sizes']
            alt-ctrl-1 = 'focus next'
            [mode.main.binding-tap]
            left-alt = 'workspace next'
            right-alt = 'focus next'
            [mode.custom.binding]
            ctrl-2 = 'workspace 2'
            ctrl-3 = 'summon-workspace 3'
            ctrl-4 = 'move-workspace-to-monitor next'
            ctrl-f = 'focus next'
            [mode.custom.binding-tap]
            left-ctrl = 'move-node-to-workspace 2'
            """
        let (effective, errors) = parseConfig(source, retireDirectionalWindowShortcuts: true)
        assertEquals(errors, [])
        XCTAssertEqual(effective.modes[mainModeId]?.bindings.values.map { $0.commands.prettyDescription }, ["focus next"])
        XCTAssertTrue(effective.modes[mainModeId]?.sequenceBindings.isEmpty == true)
        XCTAssertEqual(effective.modes[mainModeId]?.tapBindings.count, 1)
        XCTAssertEqual(effective.modes["custom"]?.bindings.values.map { $0.commands.prettyDescription }, ["focus next"])
        XCTAssertTrue(effective.modes["custom"]?.tapBindings.isEmpty == true)
        // Ordinary command parsing remains available for mouse actions and CLI dispatch.
        let (rawConfig, rawErrors) = parseConfig("[mode.main.binding]\nctrl-1 = 'workspace 1'\nctrl-2 = 'move-node-to-workspace 2'")
        assertEquals(rawErrors, [])
        XCTAssertEqual(rawConfig.modes[mainModeId]?.bindings.count, 2)
    }

    func testEnsureBootstrapConfigCopiesLegacyConfig() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "WinMuxTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let legacyUrl = tempDir.appending(path: "legacy.toml")
        let targetUrl = tempDir.appending(path: "winmux.toml")
        let legacyText = """
            config-version = 2

            [mode.main.binding]
            alt-h = 'focus left'
            """
        try legacyText.write(to: legacyUrl, atomically: true, encoding: .utf8)

        let didMaterialize = try materializeBootstrapConfigIfNeeded(
            targetUrl: targetUrl,
            existingLegacyUrls: [legacyUrl],
        )

        XCTAssertTrue(didMaterialize)
        let copiedText = try String(contentsOf: targetUrl, encoding: .utf8)
        XCTAssertEqual(copiedText, legacyText)
    }

    func testEnsureBootstrapConfigPrefersFirstLegacyConfigWithoutFailing() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "WinMuxTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let preferredLegacyUrl = tempDir.appending(path: "preferred.toml")
        let secondaryLegacyUrl = tempDir.appending(path: "secondary.toml")
        let targetUrl = tempDir.appending(path: "winmux.toml")
        let preferredText = """
            config-version = 2

            [mode.main.binding]
            alt-h = 'focus left'
            """
        let secondaryText = """
            config-version = 2

            [mode.main.binding]
            alt-l = 'focus right'
            """
        try preferredText.write(to: preferredLegacyUrl, atomically: true, encoding: .utf8)
        try secondaryText.write(to: secondaryLegacyUrl, atomically: true, encoding: .utf8)

        let didMaterialize = try materializeBootstrapConfigIfNeeded(
            targetUrl: targetUrl,
            existingLegacyUrls: [preferredLegacyUrl, secondaryLegacyUrl],
        )

        XCTAssertTrue(didMaterialize)
        let copiedText = try String(contentsOf: targetUrl, encoding: .utf8)
        XCTAssertEqual(copiedText, preferredText)
    }

    func testEnsureBootstrapConfigImportsAerospaceConfigWhenNoWinMuxConfigExists() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "WinMuxTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let aerospaceUrl = tempDir.appending(path: "aerospace.toml")
        let targetUrl = tempDir.appending(path: "winmux.toml")
        let aerospaceText = """
            start-at-login = false
            default-root-container-layout = 'accordion'
            accordion-padding = 22
            window-tabs.enabled = false
            exec-on-workspace-change = ['/bin/sh', '-c', 'echo $AEROSPACE_FOCUSED_WORKSPACE $AEROSPACE_PREV_WORKSPACE $AEROSPACE_WORKSPACE']

            [workspace-sidebar]
            enabled = false

            [mode.main.binding]
            alt-h = 'layout accordion tiles'
            alt-j = 'layout h_accordion v_accordion'
            alt-l = 'exec-and-forget echo $AEROSPACE_WINDOW_ID'
            """
        try aerospaceText.write(to: aerospaceUrl, atomically: true, encoding: .utf8)

        let didMaterialize = try materializeBootstrapConfigIfNeeded(
            targetUrl: targetUrl,
            existingLegacyUrls: [],
            aerospaceImportUrl: aerospaceUrl,
        )

        XCTAssertTrue(didMaterialize)
        let migratedText = try String(contentsOf: targetUrl, encoding: .utf8)
        XCTAssertTrue(migratedText.contains("# Migrated from AeroSpace config by WinMux."))
        XCTAssertTrue(migratedText.contains("[workspace-sidebar]"))
        XCTAssertTrue(migratedText.contains("enabled = true"))
        XCTAssertTrue(migratedText.contains("layout tab-group tiles"))
        XCTAssertTrue(migratedText.contains("layout h_tab_group v_tab_group"))
        XCTAssertTrue(migratedText.contains("$WINMUX_WINDOW_ID"))
        XCTAssertFalse(migratedText.contains("exec-on-workspace-change"))
        XCTAssertFalse(migratedText.contains("accordion"))
        XCTAssertFalse(migratedText.contains("AEROSPACE_"))

        let (parsedConfig, errors) = parseConfig(migratedText)
        XCTAssertEqual(errors.descriptions, [])
        XCTAssertTrue(parsedConfig.workspaceSidebar.enabled)
        XCTAssertFalse(embeddedConfiguration(parsedConfig).windowTabs.enabled)
        XCTAssertEqual(parsedConfig.configVersion, 2)
        XCTAssertEqual(parsedConfig.defaultRootContainerLayout, .tiles)
        XCTAssertEqual(parsedConfig.tabGroupPadding, 30)
        XCTAssertEqual(parsedConfig.modes[mainModeId]?.bindings.values.map(\.descriptionWithKeyNotation).sorted(), ["alt-h", "alt-j", "alt-l"])
    }
}
