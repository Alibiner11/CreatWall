import AppKit
import Common

struct EnableCommand: Command {
    let args: EnableCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = false

    func run(_ env: CmdEnv, _ io: CmdIo) async throws -> Bool {
        let prevState = TrayMenuModel.shared.isEnabled
        let newState: Bool = switch args.targetState.val {
            case .on: true
            case .off: false
            case .toggle: !TrayMenuModel.shared.isEnabled
        }
        if newState == prevState {
            if !args.failIfNoop {
                io.out((newState ? "Already enabled" : "Already disabled") +
                    "Tip: use --fail-if-noop to exit with non-zero code")
            }
            return !args.failIfNoop
        }
        try EmbeddedWindowManager.validateNativeEnable()
        TrayMenuModel.shared.isEnabled = newState
        EmbeddedWindowManager.nativeEnabledDidChange(newState)
        if !newState {
            TrayMenuModel.shared.isWorkspaceSidebarExpanded = false
            clearPendingWindowDragIntent()
            cancelManipulatedWithMouseState()
        }
        WorkspaceSidebarPanel.refreshAll()
        WindowTabStripPanelController.shared.refresh()
        if newState {
            for workspace in Workspace.all {
                for window in workspace.allLeafWindowsRecursive where window.isFloating {
                    window.lastFloatingSize = try await window.getAxSize() ?? window.lastFloatingSize
                }
            }
            try await activateMode(mainModeId)
            syncConfigFileWatcher()
        } else {
            resetHotKeys()
            activeMode = nil
            SwitcherPalettePanel.shared.dismiss()
            stopConfigFileWatcher()
        }
        return true
    }
}
