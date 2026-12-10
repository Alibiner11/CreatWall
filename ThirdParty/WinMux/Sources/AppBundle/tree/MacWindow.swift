import AppKit
import Common

final class MacWindow: Window {
    let macApp: MacApp
    private var prevUnhiddenProportionalPositionInsideWorkspaceRect: CGPoint?
    private var sizeBeforeTabStandby: CGSize?

    @MainActor
    private init(_ id: UInt32, _ actor: MacApp, lastFloatingSize: CGSize?, parent: NonLeafTreeNodeObject, adaptiveWeight: CGFloat, index: Int) {
        self.macApp = actor
        super.init(id: id, actor, lastFloatingSize: lastFloatingSize, parent: parent, adaptiveWeight: adaptiveWeight, index: index)
    }

    @MainActor static var allWindowsMap: [UInt32: MacWindow] = [:]
    @MainActor static var allWindows: [MacWindow] { Array(allWindowsMap.values) }

    @MainActor
    @discardableResult
    static func getOrRegister(windowId: UInt32, macApp: MacApp) async throws -> MacWindow? {
        if let existing = allWindowsMap[windowId] {
            // No AX round-trip for known windows: this runs for every window on every refresh
            // barrier, and lastKnownActualRect stays correct without polling because moved /
            // resized AX events invalidate it and consumers re-fetch on demand.
            return existing
        }
        let rect = try await macApp.getAxRect(windowId)
        let returnWorkspace = isStartup ? nil : newWindowReturnWorkspace(appPid: macApp.pid)
        let data = try await unbindAndGetBindingDataForNewWindow(
            windowId,
            macApp,
            isStartup
                ? (rect?.center.monitorApproximation ?? mainMonitor).activeWorkspace
                : returnWorkspace ?? focus.workspace,
            window: nil,
        )
        if returnWorkspace != nil, data.parent.nodeWorkspace == returnWorkspace {
            consumeNewWindowReturnWorkspace() // popups don't take the slot
        }

        // atomic synchronous section
        if let existing = allWindowsMap[windowId] { return existing }
        let window = MacWindow(windowId, macApp, lastFloatingSize: rect?.size, parent: data.parent, adaptiveWeight: data.adaptiveWeight, index: data.index)
        window.recordAuthoritativeActualRect(rect)
        allWindowsMap[windowId] = window

        try await debugWindowsIfRecording(window)
        let didRestorePersistedFrozenWorld = try await restorePersistedFrozenWorldIfNeeded(newlyDetectedWindow: window)
        let didRestoreClosedWindowsCache = try await restoreClosedWindowsCacheIfNeeded(newlyDetectedWindow: window)
        if !didRestorePersistedFrozenWorld && !didRestoreClosedWindowsCache {
            try await tryOnWindowDetected(window)
        }
        return window
    }

    // var description: String {
    //     let description = [
    //         ("title", title),
    //         ("role", axWindow.get(Ax.roleAttr)),
    //         ("subrole", axWindow.get(Ax.subroleAttr)),
    //         ("identifier", axWindow.get(Ax.identifierAttr)),
    //         ("modal", axWindow.get(Ax.modalAttr).map { String($0) } ?? ""),
    //         ("windowId", String(windowId)),
    //     ].map { "\($0.0): '\(String(describing: $0.1))'" }.joined(separator: ", ")
    //     return "Window(\(description))"
    // }

    func isWindowHeuristic(_ windowLevel: MacOsWindowLevel?) async throws -> Bool { // todo cache
        try await macApp.isWindowHeuristic(windowId, windowLevel)
    }

    func isDialogHeuristic(_ windowLevel: MacOsWindowLevel?) async throws -> Bool { // todo cache
        try await macApp.isDialogHeuristic(windowId, windowLevel)
    }

    func dumpAxInfo() async throws -> [String: Json] {
        try await macApp.dumpWindowAxInfo(windowId: windowId)
    }

    func setNativeFullscreen(_ value: Bool) {
        macApp.setNativeFullscreen(windowId, value)
    }

    func setNativeMinimized(_ value: Bool) {
        macApp.setNativeMinimized(windowId, value)
    }

    @MainActor
    func hasNativeWindowContinuingAfterTabClosure(_ nativeFocused: Window?) -> Bool {
        guard let nativeFocused, nativeFocused !== self, nativeFocused.app.pid == macApp.pid,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == macApp.pid,
              nearestWindowTabGroup?.showsWindowTabs == true
        else { return false }
        // Apps can open their next window and then close the old one (for example a profile
        // picker). Auto-add can already have joined the new window to this group. A parked
        // or standby sibling, by contrast, is still a fallback.
        return nativeFocused.participatesInWorkspaceFocus && !nativeFocused.isHiddenInCorner
    }

    // skipClosedWindowsCache is an optimization when it's definitely not necessary to cache closed window.
    //                        If you are unsure, it's better to pass `false`
    @MainActor
    func garbageCollect(
        skipClosedWindowsCache: Bool, shouldRestoreFocus: Bool = true,
        observedNativeFocus: Window? = nil, nativeClosureConfirmed: Bool = false,
    ) {
        let backdrop = WindowTabHandoffBackdropController.shared
        backdrop.discardClosingSuccessor(windowId)
        var keepsBackdrop = false
        defer { if !keepsBackdrop { backdrop.discardOwner(windowId) } }
        let group = nearestWindowTabGroup
        let wasActiveTab = group?.showsWindowTabs == true && group?.tabActiveWindow === self
        let closingFrame = lastAppliedLayoutPhysicalRect
        if MacWindow.allWindowsMap.removeValue(forKey: windowId) == nil {
            return
        }
        if !skipClosedWindowsCache { cacheClosedWindowIfNeeded() }
        let parent = unbindFromParent().parent
        let deadWindowWorkspace = parent.nodeWorkspace
        let currentFocus = focus
        let previousFocus = prevFocus
        let previousPreviousFocus = prevPrevFocus
        let refreshSnapshot = refreshSessionFocusSnapshot
        let refreshSnapshotCloseFallback = refreshSnapshot?.fallbackWhenFocusedWindowCloses?.liveOrNil
        let refreshSnapshotPreviousFocus = refreshSessionFocusSnapshot?.prevFocus?.liveOrNil
        let refreshSnapshotPreviousPreviousFocus = refreshSessionFocusSnapshot?.prevPrevFocus?.liveOrNil
        debugFocusLog(
            "MacWindow.garbageCollect closing=\(windowId) currentFocus=\(debugDescribe(currentFocus)) prev=\(debugDescribe(previousFocus)) prevPrev=\(debugDescribe(previousPreviousFocus)) snapshot=\(debugDescribe(refreshSnapshot))"
        )
        debugTabHandoff(pid: macApp.pid, "gc closing=\(windowId) current=\(String(describing: currentFocus.windowOrNil?.windowId)) snapshot=\(String(describing: refreshSnapshot?.focus.windowId))")
        // Snapshot focus, not live focus: `unbindFromParent()` above already dropped this window
        // out of `focus`. Outside a refresh session there is no snapshot and the live value can
        // no longer name the closing window, which leaves focus where it is -- the safe direction.
        let focusedWindowIdBeforeClosure = refreshSnapshot?.focus.windowId ?? currentFocus.windowOrNil?.windowId
        if shouldRestoreFocus, let replacementFocus = focusAfterWindowClosure(
            closingWindow: self,
            focusedWindowIdBeforeClosure: focusedWindowIdBeforeClosure,
            deadWindowWorkspace: deadWindowWorkspace,
            currentFocus: currentFocus,
            previousFocus: previousFocus,
            previousPreviousFocus: previousPreviousFocus,
            refreshSnapshotCloseFallback: refreshSnapshotCloseFallback,
            refreshSnapshotPreviousFocus: refreshSnapshotPreviousFocus,
            refreshSnapshotPreviousPreviousFocus: refreshSnapshotPreviousPreviousFocus,
            previousFocusedWorkspace: prevFocusedWorkspace,
            previousFocusedWorkspaceDate: prevFocusedWorkspaceDate,
        ) {
            switch parent.cases {
                case .tilingContainer, .workspace, .macosHiddenAppsWindowsContainer, .macosFullscreenWindowsContainer:
                    debugFocusLog("MacWindow.garbageCollect replacement closing=\(windowId) replacement=\(debugDescribe(replacementFocus))")
                    debugTabHandoff(pid: macApp.pid, "gc replacement closing=\(windowId) target=\(String(describing: replacementFocus.windowOrNil?.windowId)) parked=\(String(describing: replacementFocus.windowOrNil?.isHiddenInCorner))")
                    _ = setFocus(to: replacementFocus)
                    if wasActiveTab, let group, let successor = replacementFocus.windowOrNil as? MacWindow,
                       successor.parent === group, let closingFrame {
                        let context = TabNativeFocusContext(
                            sourcePid: NSWorkspace.shared.frontmostApplication?.processIdentifier,
                            activation: TabNativeFocusActivation(),
                        )
                        let presentation = backdrop.beginClosure(
                            group: group, owner: self, successor: successor, nativeFocusConfirmed: successor === observedNativeFocus,
                            nativeClosureConfirmed: nativeClosureConfirmed, focusContext: context,
                        )
                        keepsBackdrop = presentation != .none
                        guard context.permitsForeground(target: successor.app.pid) else {
                            backdrop.discardClosingSuccessor(successor.windowId)
                            return
                        }
                        // Removing the old model can already make the successor the logical
                        // focus, including when no native app has activated it yet.
                        if successor !== observedNativeFocus || presentation == .aboveClosedOwner {
                            let collapsesWithBackdrop = keepsBackdrop && !group.usesWindowTabBehavior
                            let hasClosingFrame = successor.lastKnownActualRect.map { tabContentFramesMatch($0, closingFrame) } == true
                            let placement = collapsesWithBackdrop || hasClosingFrame ? nil : closingFrame
                            let groupId = ObjectIdentifier(group)
                            let successorId = successor.windowId
                            let onResult: (@MainActor (Bool) -> Void)?
                            if keepsBackdrop {
                                onResult = { @MainActor [windowId] success in
                                    backdrop.nativeFocusFinished(groupId: groupId, ownerId: windowId, successorId: successorId, success: success)
                                }
                            } else {
                                onResult = nil
                            }
                            successor.macApp.nativeFocus(successorId, placingAt: placement, tabHandoff: context, onResult: onResult)
                        }
                    } else if replacementFocus.windowOrNil != currentFocus.windowOrNil {
                        replacementFocus.windowOrNil?.nativeFocus()
                    }
                case .macosPopupWindowsContainer, .macosMinimizedWindowsContainer:
                    break // Don't switch back on popup destruction
            }
        }
    }

    @MainActor override var title: String { get async throws { try await macApp.getAxTitle(windowId) ?? "" } }
    @MainActor override var isMacosFullscreen: Bool { get async throws { try await macApp.isMacosNativeFullscreen(windowId) == true } }
    @MainActor override var isMacosMinimized: Bool { get async throws { try await macApp.isMacosNativeMinimized(windowId) == true } }

    @MainActor
    override func nativeFocus() {
        macApp.nativeFocus(windowId)
    }

    @MainActor
    func requestCloseForProjectDeletion(timeout: TimeInterval = 1.5) async -> Bool {
        guard (try? await macApp.pressCloseButton(windowId)) == true else { return false }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if (try? await macApp.containsAxWindow(windowId)) == false {
                garbageCollect(skipClosedWindowsCache: true)
                return true
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return false
    }

    override func closeAxWindow() {
        garbageCollect(skipClosedWindowsCache: true)
        macApp.closeAndUnregisterAxWindow(windowId)
    }

    @MainActor
    func placeTabStandby(at rect: Rect, from currentRect: Rect, while isCurrent: @MainActor () -> Bool) async throws -> Bool {
        guard isCurrent() else { return false }
        if !isHiddenInCorner { rememberPositionBeforeHiding(currentRect) }
        if tabContentFramesMatch(currentRect, rect) { return true }
        if sizeBeforeTabStandby == nil { sizeBeforeTabStandby = currentRect.size }
        let token = nativeStateObservationToken()
        let observed: Rect?
        do {
            observed = try await macApp.placeTabAtSlot(windowId, rect)
        } catch is CancellationError {
            try checkCancellation()
            return false
        }
        try checkCancellation()
        guard isCurrent() else { return false }
        recordObservedActualRect(observed, token: token)
        debugTabHandoff(pid: macApp.pid, "standby target=\(windowId) observed=\(String(describing: observed))")
        return observed.map { tabContentFramesMatch($0, rect) } == true
    }

    @MainActor
    private func rememberPositionBeforeHiding(_ rect: Rect) {
        let monitorRect = rect.center.monitorApproximation.rect
        let absolutePoint = rect.topLeftCorner - monitorRect.topLeftCorner
        prevUnhiddenProportionalPositionInsideWorkspaceRect =
            CGPoint(x: absolutePoint.x / monitorRect.width, y: absolutePoint.y / monitorRect.height)
    }

    // todo it's part of the window layout and should be moved to layoutRecursive.swift
    @MainActor
    func hideInCorner(
        _ corner: OptimalHideCorner,
        force: Bool = false,
        while isCurrent: @MainActor () -> Bool,
    ) async throws {
        guard isCurrent() else { return }
        let actualRect: Rect?
        if isHiddenInCorner, !force, let cached = lastKnownActualRect {
            actualRect = cached
        } else {
            actualRect = try await getAxRect()
        }
        try checkCancellation()
        guard isCurrent(), let nodeMonitor else { return }

        // Later repairs keep the original visible position, even if the app moved its parked window.
        if !isHiddenInCorner {
            guard let actualRect else { return }
            rememberPositionBeforeHiding(actualRect)
        }

        let p: CGPoint
        switch corner {
            case .bottomLeftCorner:
                guard let width = actualRect?.width ?? lastFloatingSize?.width else { fallthrough }
                // Zoom will jump off if you do one pixel offset https://github.com/nikitabobko/WinMux/issues/527
                // todo this ad hoc won't be necessary once I implement optimization suggested by Zalim
                let onePixelOffset = macApp.appId == .zoom ? .zero : CGPoint(x: 1, y: -1)
                p = nodeMonitor.visibleRect.bottomLeftCorner + onePixelOffset + CGPoint(x: -width, y: 0)
            case .bottomRightCorner:
                // Zoom will jump off if you do one pixel offset https://github.com/nikitabobko/WinMux/issues/527
                // todo this ad hoc won't be necessary once I implement optimization suggested by Zalim
                let onePixelOffset = macApp.appId == .zoom ? .zero : CGPoint(x: 1, y: 1)
                p = nodeMonitor.visibleRect.bottomRightCorner - onePixelOffset
        }
        if let actualRect, abs(actualRect.minX - p.x) <= 0.5, abs(actualRect.minY - p.y) <= 0.5 { return }
        // A native app may reject or clamp the write, or move again before its observation arrives.
        // Only the observed frame may satisfy the parked-window fast path on the next pass.
        let observationToken = nativeStateObservationToken()
        let placedRect: Rect?
        do {
            placedRect = try await macApp.setAxParkingPosition(windowId, p)
        } catch is CancellationError {
            try checkCancellation()
            return // A newer frame operation on this window replaced the parking request.
        }
        try checkCancellation()
        guard isCurrent() else { return }
        recordObservedActualRect(placedRect, token: observationToken)
        if let sizeBeforeTabStandby, placedRect != nil, nearestWindowTabGroup?.usesWindowTabBehavior != true {
            self.sizeBeforeTabStandby = nil
            setAxFrame(nil, sizeBeforeTabStandby)
        }
    }

    @MainActor
    func unhideFromCorner() {
        guard let prevUnhiddenProportionalPositionInsideWorkspaceRect else { return }
        guard let nodeWorkspace else { return } // hiding only makes sense for workspace windows
        guard let parent else { return }
        macApp.cancelPendingFrameWrite(windowId)

        func restoreToSavedWorkspacePosition() {
            let workspaceRect = nodeWorkspace.workspaceMonitor.rect
            var newX = workspaceRect.topLeftX + workspaceRect.width * prevUnhiddenProportionalPositionInsideWorkspaceRect.x
            var newY = workspaceRect.topLeftY + workspaceRect.height * prevUnhiddenProportionalPositionInsideWorkspaceRect.y
            let windowWidth = sizeBeforeTabStandby?.width ?? lastKnownActualRect?.width ?? lastFloatingSize?.width ?? 0
            let windowHeight = sizeBeforeTabStandby?.height ?? lastKnownActualRect?.height ?? lastFloatingSize?.height ?? 0
            newX = newX.coerce(in: workspaceRect.minX ... max(workspaceRect.minX, workspaceRect.maxX - windowWidth))
            newY = newY.coerce(in: workspaceRect.minY ... max(workspaceRect.minY, workspaceRect.maxY - windowHeight))
            setAxFrame(CGPoint(x: newX, y: newY), sizeBeforeTabStandby)
            WindowTabHandoffBackdropController.shared.setFinalFrame(
                for: self, Rect(topLeftX: newX, topLeftY: newY, width: windowWidth, height: windowHeight),
            )
        }

        switch getChildParentRelation(child: self, parent: parent) {
            // Just a small optimization to avoid unnecessary AX calls for non floating windows
            // Tiling windows should be unhidden with layoutRecursive anyway
            case .floatingWindow:
                restoreToSavedWorkspacePosition()
            case .tiling where !config.forceTiling && nearestWindowTabGroup?.usesWindowTabBehavior != true:
                restoreToSavedWorkspacePosition()
            case .macosNativeFullscreenWindow, .macosNativeHiddenAppWindow, .macosNativeMinimizedWindow,
                 .macosPopupWindow, .tiling, .rootTilingContainer, .shimContainerRelation: break
        }

        self.prevUnhiddenProportionalPositionInsideWorkspaceRect = nil
        self.sizeBeforeTabStandby = nil
        recordAuthoritativeActualRect(nil)
    }

    override var isHiddenInCorner: Bool {
        prevUnhiddenProportionalPositionInsideWorkspaceRect != nil
    }

    override func getAxSize() async throws -> CGSize? {
        try await macApp.getAxSize(windowId)
    }

    override func setAxFrame(_ topLeft: CGPoint?, _ size: CGSize?) {
        macApp.setAxFrame(windowId, topLeft, size)
    }

    func setAxFrameBlocking(_ topLeft: CGPoint?, _ size: CGSize?) async throws {
        try await macApp.setAxFrameBlocking(windowId, topLeft, size)
    }

    @MainActor
    override func getAxRect() async throws -> Rect? {
        let observationToken = await nativeStateObservationToken()
        let rect = try await macApp.getAxRect(windowId)
        let windowId = self.windowId
        await MainActor.run {
            Window.get(byId: windowId)?.recordObservedActualRect(rect, token: observationToken)
        }
        return rect
    }
}
