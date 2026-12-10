import AppKit

@MainActor private var pendingTabSwitch: (window: MacWindow, outgoing: Window, activation: TabNativeFocusActivation, task: Task<Void, Never>)?

@MainActor
func isPreparingWindowTabSwitch(_ window: TreeNode) -> Bool {
    pendingTabSwitch?.window === window
}

@MainActor
func isObservingPendingTabSwitch(_ window: Window?) -> Bool {
    guard let pendingTabSwitch, let window else { return false }
    return pendingTabSwitch.outgoing === window || pendingTabSwitch.activation.hasAttempted(windowId: window.windowId)
}

@MainActor
func shouldDeferNativeFocusForTabSwitch(_ window: Window?) -> Bool {
    if isObservingPendingTabSwitch(window) { return true }
    if window != nil {
        pendingTabSwitch?.task.cancel()
        pendingTabSwitch = nil
    }
    return false
}

@MainActor
func focusWindowFromTabStrip(_ windowId: UInt32, fallbackWorkspace: String) {
    guard TrayMenuModel.shared.isEnabled else { return }
    let canceledCloseActivation = MacApp.cancelClosingTabFocus()
    let activation = pendingTabSwitch?.activation ?? canceledCloseActivation ?? TabNativeFocusActivation()
    pendingTabSwitch?.task.cancel()
    pendingTabSwitch = nil
    guard let window = Window.get(byId: windowId),
          let liveFocus = window.toLiveFocusOrNil()
    else {
        _ = Workspace.existing(byName: fallbackWorkspace)?.focusWorkspace()
        scheduleRefreshSession(.menuBarButton)
        return
    }
    if let window = window as? MacWindow, let group = window.nearestWindowTabGroup, group.showsWindowTabs,
       window.parent === group, let outgoing = group.tabActiveWindow, outgoing !== window,
       let visibleRect = onScreenWindowServerFrame(of: outgoing) ?? outgoing.lastAppliedLayoutPhysicalRect
    {
        debugTabHandoff(pid: window.app.pid, "click incoming=\(windowId) outgoing=\(outgoing.windowId) group=\(ObjectIdentifier(group)) target=\(visibleRect)")
        let startingFocus = focus.windowOrNil
        let nativeContext = TabNativeFocusContext(
            sourcePid: NSWorkspace.shared.frontmostApplication?.processIdentifier,
            activation: activation,
        )
        let task = Task { @MainActor in
            defer {
                if !Task.isCancelled {
                    pendingTabSwitch = nil
                    scheduleRefreshSession(.onTabSwitched)
                }
            }
            let stillCurrent = {
                TrayMenuModel.shared.isEnabled && group.showsWindowTabs && group.tabActiveWindow === outgoing &&
                    window.parent === group && window.nodeWorkspace === liveFocus.workspace && liveFocus.workspace.isVisible &&
                    focus.windowOrNil === startingFocus
            }
            do {
                guard stillCurrent(), nativeContext.permitsForeground(target: nil) else { return }
                let observed = try await window.macApp.placeTabAtSlot(windowId, visibleRect)
                try checkCancellation()
                guard let observed, tabContentFramesMatch(observed, visibleRect), stillCurrent(),
                      nativeContext.permitsForeground(target: nil) else { return }
                debugTabHandoff(pid: window.app.pid, "switch placed target=\(windowId) observed=\(observed)")
                guard try await window.macApp.focusPlacedTab(windowId, context: nativeContext) else { return }
                try checkCancellation()
                guard stillCurrent(), nativeContext.permitsForeground(target: window.app.pid) else { return }
                _ = setFocus(to: liveFocus)
            } catch {
                return
            }
        }
        pendingTabSwitch = (window, outgoing, activation, task)
        return
    }
    window.markAsMostRecentChild()
    _ = setFocus(to: liveFocus)
    window.nativeFocus()
    Task { @MainActor in
        await updateWindowTabModel()
    }
    scheduleRefreshSession(.menuBarButton)
}

@MainActor
func focusWindowFromTabStripClick(_ windowId: UInt32, fallbackWorkspace: String) {
    if isWindowTabStripDragInProgress(), !isLeftMouseButtonDown {
        cancelManipulatedWithMouseState()
    }
    focusWindowFromTabStrip(windowId, fallbackWorkspace: fallbackWorkspace)
}
