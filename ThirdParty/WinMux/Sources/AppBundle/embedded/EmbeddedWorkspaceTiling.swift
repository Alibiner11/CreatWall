import AppKit
import Common

extension EmbeddedWindowManager {
    /// One-shot action for existing windows; the new-window policy stays unchanged.
    public func tileCurrentWorkspace() async throws -> Int {
        try Self.validateNativeEnable()
        guard isEnabled, let token = RunSessionGuard.isServerEnabled else {
            throw EmbeddedWindowManagementError.notRunning
        }
        return try await runLightSession(.menuBarButton, token, shouldSchedulePostRefresh: false) {
            let workspace = focus.workspace
            var regularWindows: [Window] = []
            var floatingSizes: [UInt32: CGSize] = [:]
            for window in Array(workspace.allLeafWindowsRecursive) {
                guard let native = window as? MacWindow, !native.macApp.nsApp.isHidden else { continue }
                guard try await !native.isMacosFullscreen else { continue }
                guard try await !native.isMacosMinimized else { continue }
                let type = try await native.macApp.getAxUiElementWindowType(native.windowId, getWindowLevel(for: native.windowId))
                guard case .window = type else { continue }
                if native.isFloating, let rect = try await native.getAxRect() {
                    floatingSizes[native.windowId] = rect.size
                }
                regularWindows.append(native)
            }
            try Task.checkCancellation()
            guard EmbeddedMutationAccess.shared.permitsMutation() else {
                throw EmbeddedWindowManagementError.accessRequired
            }
            let count = tileExistingWorkspaceWindows(regularWindows, in: workspace, floatingSizes: floatingSizes)
            syncClosedWindowsCacheToCurrentWorld()
            return count
        }
    }
}

/// Use the same root binding as native flattening, keeping floating sizes for later toggles.
@MainActor
func tileExistingWorkspaceWindows(_ windows: [Window], in workspace: Workspace, floatingSizes: [UInt32: CGSize]) -> Int {
    var count = 0
    for window in windows {
        guard window.isBound, window.nodeWorkspace === workspace else { continue }
        if window.isFloating, let floatingSize = floatingSizes[window.windowId] {
            window.lastFloatingSize = floatingSize
        }
        window.isFullscreen = false
        window.bind(to: workspace.rootTilingContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        count += 1
    }
    if count > 0 {
        workspace.rootTilingContainer.layout = .tiles
        workspace.explicitTilingRequested = true
    }
    return count
}

@MainActor
func promoteFloatingWindowsForForcedTiling() async throws {
    var candidates: [(Window, Workspace, CGSize?)] = []
    for workspace in Workspace.all {
        for window in Array(workspace.allLeafWindowsRecursive) where window.isFloating {
            guard let native = window as? MacWindow,
                  (try? await native.isMacosFullscreen) == false,
                  (try? await native.isMacosMinimized) == false,
                  let type = try? await native.macApp.getAxUiElementWindowType(native.windowId, getWindowLevel(for: native.windowId)),
                  case .window = type else { continue }
            candidates.append((window, workspace, try? await native.getAxRect()?.size))
        }
    }
    try Task.checkCancellation()
    guard config.forceTiling else { return }
    for (window, workspace, size) in candidates {
        guard window.isBound, window.nodeWorkspace === workspace, window.isFloating,
              MacWindow.allWindowsMap[window.windowId] === window else { continue }
        window.lastFloatingSize = size
        window.bind(to: workspace.rootTilingContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
    }
}
