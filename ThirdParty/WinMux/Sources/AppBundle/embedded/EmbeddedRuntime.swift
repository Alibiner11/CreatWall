import AppKit
import Common

// Host-owned config and lifecycle; never parse host application arguments.
struct ServerArgs: Sendable {
    var configLocation: String? = nil
    var isReadOnly: Bool = false
}
func embeddedServerArgs(arguments: [String] = CommandLine.arguments) -> ServerArgs {
    ServerArgs(configLocation: generatedConfigUrl().path,
               isReadOnly: arguments.contains("--window-management-read-only"))
}
var serverArgs: ServerArgs { embeddedServerArgs() }

@TaskLocal var _isStartup: Bool? = false
var isStartup: Bool { _isStartup ?? false }


@MainActor var embeddedManagedProcessIDs: Set<Int32>?

@MainActor
extension EmbeddedRuntimeEffects {
    static func live(managedProcessIDs: Set<Int32>? = nil) -> Self {
        Self(
            hasAccessibility: { request in
                if request {
                    return AXIsProcessTrustedWithOptions([axTrustedCheckOptionPrompt: true] as CFDictionary)
                }
                return AXIsProcessTrusted()
            },
            start: {
                fputs("[creatwall-windows] start pid=\(ProcessInfo.processInfo.processIdentifier) scope=\(managedProcessIDs?.sorted().description ?? "all") config=\(defaultConfigUrl.path)\n", stderr)
                resetHotKeys()
                TrayMenuModel.shared.isEnabled = true
                MonitorConfigurationObserver.shared.prepareForStartup()
                _ = loadPersistedFrozenWorldForStartupIfPresent()
                Workspace.reconcileWorkspaceState()
                try Task.checkCancellation()
                // Discover existing windows without the standalone startup's smart tiling or focus change.
                try await runRefreshSessionBlocking(.startup, layoutWorkspaces: false)
                try Task.checkCancellation()
                GlobalObserver.initObserver()
                MonitorConfigurationObserver.shared.startObserving()
                isWinMuxRuntimeReady = true
                try await activateMode(mainModeId)
                syncConfigFileWatcher()
                try await startUnixSocketServer()
                try Task.checkCancellation()
                if let token: RunSessionGuard = .isServerEnabled {
                    if config.forceTiling { try await promoteFloatingWindowsForForcedTiling() }
                    try await runLightSession(.startup, token) {
                        _ = try await config.afterStartupCommand.runCmdSeq(.defaultEnv, .emptyStdin)
                    }
                }
                fputs("[creatwall-windows] running windows=\(MacWindow.allWindowsMap.count)\n", stderr)
            },
            showSidebar: { openWorkspaceSidebarFromCommand() },
            quiesce: {
                fputs("[creatwall-windows] quiesce\n", stderr)
                persistFrozenWorldForRestartIfPossible()
                TrayMenuModel.shared.isEnabled = false
                isWinMuxRuntimeReady = false
                resetHotKeys()
                stopConfigFileWatcher()
                stopUnixSocketServer()
                SwitcherPalettePanel.shared.dismiss()
                GlobalObserver.stopObserver()
                MonitorConfigurationObserver.shared.stopObserving()
                await stopEmbeddedRefreshSessions()
                clearPendingWindowDragIntent()
                cancelManipulatedWithMouseState()
                for app in MacApp.allAppsMap.values { await app.cancelEmbeddedWrites() }
                WorkspaceSidebarPanel.stopEmbeddedPanels()
                WindowTabStripPanelController.shared.hideAll()
            },
            restore: {
                try EmbeddedRestorationJournal.shared.open(at: embeddedJournalURL())
                guard !EmbeddedRestorationJournal.shared.snapshot().isEmpty else { return }
                guard AXIsProcessTrusted() else { throw EmbeddedWindowManagementError.accessibilityRequired }
                try recoverEmbeddedWindowFrames()
                fputs("[creatwall-windows] restored remaining=\(EmbeddedRestorationJournal.shared.snapshot().count)\n", stderr)
            },
            finish: {
                for app in Array(MacApp.allAppsMap.values) { await app.destroyForEmbedding() }
                // Keep the workspace structure for resumption, but drop stale AX owners.
                for window in Array(MacWindow.allWindowsMap.values) where window.isBound {
                    _ = window.unbindFromParent()
                }
                MacWindow.allWindowsMap = [:]
                embeddedManagedProcessIDs = nil
                fputs("[creatwall-windows] stopped\n", stderr)
            },
            acquireOwnership: {
                // Older installed versions may not participate in the namespace lock.
                // In production, reject another instance of this host before touching state.
                #if DEBUG
                let isolated = ProcessInfo.processInfo.environment["CREATWALL_WINDOW_MANAGEMENT_TEST_ROOT"] != nil
                #else
                let isolated = false
                #endif
                if !isolated, let bundleID = Bundle.main.bundleIdentifier,
                   NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).contains(where: {
                       $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && !$0.isTerminated
                   }) {
                    throw EmbeddedWindowManagementError.anotherInstanceIsRunning
                }
                try acquireEmbeddedRuntimeOwnership()
                embeddedManagedProcessIDs = managedProcessIDs
            },
            releaseOwnership: {
                releaseEmbeddedRuntimeOwnership()
                embeddedManagedProcessIDs = nil
            },
            prepare: {
                try EmbeddedRestorationJournal.shared.open(at: embeddedJournalURL())
                guard EmbeddedRestorationJournal.shared.snapshot().isEmpty else {
                    throw EmbeddedWindowManagementError.recoveryRequired
                }
                let path = generatedConfigUrl()
                let exists = FileManager.default.fileExists(atPath: path.path)
                guard case .success(let (loaded, _)) = readConfig(forceConfigUrl: exists ? path : defaultConfigUrl) else {
                    throw EmbeddedWindowManagementError.recoveryRequired
                }
                let configuration = embeddedConfiguration(loaded)
                try WinMuxHostSettings.validateShortcuts(in: configuration)
                try Task.checkCancellation()
                if !exists {
                    try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try Data(contentsOf: defaultConfigUrl).write(to: path, options: .atomic)
                }
                config = configuration
                configUrl = path
            }
        )
    }
}

func embeddedJournalURL() -> URL {
    embeddedStateDirectory().appendingPathComponent("recovery.json")
}

func embeddedConfiguration(_ input: Config) -> Config {
    var configuration = input
    configuration.allowsWindowGrouping = false
    configuration.windowTabs.enabled = false
    configuration.autoAddNewWindowsToTabGroup = false
    configuration.defaultRootContainerLayout = .tiles
    configuration.modes = input.modes.mapValues { mode in
        var allowedMode = mode
        allowedMode.bindings = mode.bindings.filter { _, binding in
            binding.commands.contains { !$0.requiresWindowGrouping }
        }
        allowedMode.tapBindings = mode.tapBindings.filter { _, binding in
            binding.commands.contains { !$0.requiresWindowGrouping }
        }
        allowedMode.sequenceBindings = mode.sequenceBindings.filter { _, binding in
            binding.commands.contains { !$0.requiresWindowGrouping }
        }
        return allowedMode
    }
    return configuration
}
