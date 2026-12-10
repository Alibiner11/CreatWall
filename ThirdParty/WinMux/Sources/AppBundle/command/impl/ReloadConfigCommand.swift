import AppKit
import Common

/// Becomes true once the initial workspace model exists. Config parsing happens earlier during
/// launch, when scheduling a live layout pass would race app initialization.
@MainActor var isWinMuxRuntimeReady = false

struct ReloadConfigCommand: Command {
    let args: ReloadConfigCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = false

    func run(_ env: CmdEnv, _ io: CmdIo) async throws -> Bool {
        var stdout = ""
        let isOk = try await reloadConfig(args: args, stdout: &stdout)
        if !stdout.isEmpty {
            io.out(stdout)
        }
        return isOk
    }
}

@MainActor func reloadConfig(forceConfigUrl: URL? = nil) async throws -> Bool {
    var devNull = ""
    return try await reloadConfig(forceConfigUrl: forceConfigUrl, stdout: &devNull)
}

@MainActor func reloadConfig(
    args: ReloadConfigCmdArgs = ReloadConfigCmdArgs(rawArgs: []),
    forceConfigUrl: URL? = nil,
    stdout: inout String,
) async throws -> Bool {
    let result: Bool
    switch readConfig(forceConfigUrl: forceConfigUrl) {
        case .success(let (parsedConfig, url)):
            if !args.dryRun {
                let configuration = embeddedConfiguration(parsedConfig)
                try WinMuxHostSettings.validateShortcuts(in: configuration)
                if configuration.startAtLogin != config.startAtLogin {
                    try WinMuxHostSettings.applyStartAtLogin(configuration.startAtLogin)
                }
                resetHotKeys()
                let previousForceTiling = config.forceTiling
                config = configuration
                if previousForceTiling != config.forceTiling {
                    cancelManipulatedWithMouseState()
                    clearPendingWindowDragIntent()
                    for app in MacApp.allAppsMap.values { await app.cancelEmbeddedWrites() }
                    if config.forceTiling { try await promoteFloatingWindowsForForcedTiling() }
                }
                configUrl = url
                if isWinMuxRuntimeReady, RunSessionGuard.isServerEnabled != nil {
                    try await activateMode(activeMode ?? mainModeId)
                }
                applyReloadedConfigurationToRunningApp()
                MessageModel.shared.message = nil
                ShortcutSettingsModel.shared.reload()
            }
            result = true
        case .failure(let msg):
            stdout.append(msg)
            if !args.noGui {
                Task { @MainActor in
                    MessageModel.shared.message = Message(description: "WinMux Config Error", body: msg)
                }
            }
            result = false
    }
    if !args.dryRun {
        syncConfigFileWatcher()
    }
    return result
}

/// Apply a newly loaded config to all running surfaces. This is intentionally part of config
/// reload rather than individual Settings controls, so GUI edits, config-editor saves, and
/// filesystem auto-reloads share the same live-update behavior.
@MainActor private func applyReloadedConfigurationToRunningApp() {
    guard isWinMuxRuntimeReady, RunSessionGuard.isServerEnabled != nil else { return }
    WorkspaceSidebarPanel.refreshAll()
    WindowTabStripPanelController.shared.refresh()
    SecureInputPanel.shared.refresh()

    guard isWinMuxRuntimeReady else { return }
    scheduleRefreshSession(.configAutoReload)
}
