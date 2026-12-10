import CoreGraphics

enum WindowDragLayoutTrigger: String {
    static let configKey = "window-drag-layout-trigger"

    case option, control, shift, command, direct

    func allowsLayout(with modifiers: CGEventFlags) -> Bool {
        let required: CGEventFlags
        switch self {
            case .option: required = .maskAlternate
            case .control: required = .maskControl
            case .shift: required = .maskShift
            case .command: required = .maskCommand
            case .direct: return true
        }
        return modifiers.intersection([.maskAlternate, .maskControl, .maskShift, .maskCommand]) == required
    }
}

enum WindowDragIntentKind: Equatable {
    case tabStack(targetWindowId: UInt32)
    case reorderTab(windowId: UInt32, targetIndex: Int)
    case detachTab(windowId: UInt32)
    case stackSplit(targetWindowId: UInt32, position: WindowStackSplitPosition)
    case swap(targetWindowId: UInt32)
    case moveToWorkspace(workspaceName: String)
    case moveToWorkspaceZone(workspaceName: String, zone: WindowDropZone)
    case createWorkspace(projectId: WorkspaceProjectId? = nil, monitorScopeId: String? = nil)
    case sidebarHover
}

@MainActor
func isWindowDragIntentKindEnabled(_ kind: WindowDragIntentKind, modifiers: CGEventFlags = currentSessionModifierFlags()) -> Bool {
    switch kind {
        case .tabStack, .reorderTab:
            return config.allowsWindowGrouping && config.windowTabs.enabled
        case .stackSplit, .swap, .moveToWorkspaceZone:
            return config.windowDragLayoutTrigger.allowsLayout(with: modifiers)
        case .detachTab, .moveToWorkspace, .createWorkspace, .sidebarHover:
            return true
    }
}
