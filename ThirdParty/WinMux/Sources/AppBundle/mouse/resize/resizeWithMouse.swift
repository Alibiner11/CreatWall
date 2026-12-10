import AppKit
import Common

func resizedObs(_: AXObserver, ax: AXUIElement, notif: CFString, _: UnsafeMutableRawPointer?) {
    let notif = notif as String
    let windowId = ax.containingWindowId()
    _ = Task { @MainActor in
        try await handleResizedEvent(windowId: windowId, notif: notif)
    }
}

@MainActor
func handleResizedEvent(windowId: UInt32?, notif: String, isLeftButtonDown: Bool = isLeftMouseButtonDown) async throws {
    let window = windowId.flatMap { Window.get(byId: $0) }
    if scheduleHiddenWorkspaceGeometryRefreshIfNeeded(window: window, notif: notif) { return }
    if WindowMouseInteractionOpacityController.shared.shouldSuppressObserverEvent(windowId: windowId) { return }
    // See movedObs: keep parked windows' logical geometry, but invalidate before ignoring post-drag events.
    window?.invalidateLastKnownNativeState()
    if !isLeftButtonDown, shouldIgnoreAxObserverEventForPostDragSuppression(windowId: windowId, notif: notif) { return }
    guard RunSessionGuard.isServerEnabled != nil else { return }
    guard let windowId, let window else {
        scheduleRefreshSession(.ax(notif))
        return
    }
    let driver = WindowMouseInteractionDriver.shared
    // A native left/top resize sends AXMoved as well. Confirm resize before managed drag deduplication.
    if !config.forceTiling, driver.ownsFreeWindowMove(window) || driver.ownsNativeFreeTabGroupMove(window) {
        driver.noteFreeWindowResize(window, isLeftButtonDown: isLeftButtonDown)
        scheduleRefreshSession(.ax(notif))
        return
    }
    if isContinuingManagedDragSessionForResizedEvent(windowId, isLeftButtonDown: isLeftButtonDown) { return }
    guard config.forceTiling else {
        driver.noteFreeWindowResize(window, isLeftButtonDown: isLeftButtonDown)
        scheduleRefreshSession(.ax(notif))
        return
    }
    let generation = driver.interactionGeneration
    let isManipulated = try await isManipulatedWithMouse(window)
    guard driver.interactionGeneration == generation, config.forceTiling else { return }
    guard isManipulated, window.parent is TilingContainer else {
        scheduleRefreshSession(.ax(notif))
        return
    }
    driver.startResize(windowId: window.windowId)
}

@MainActor
@discardableResult
func resetManipulatedWithMouseIfPossible(
    generation: UInt64? = nil,
    releasePoint: CGPoint? = nil,
    releaseModifiers: CGEventFlags = currentSessionModifierFlags(),
) async throws -> Bool {
    let driver = WindowMouseInteractionDriver.shared
    let generation = generation ?? driver.interactionGeneration
    guard driver.beginMouseUpReset(generation: generation) else { return false }
    let isTabGroupMove = driver.tabGroupMove != nil
    let releasePoint = releasePoint ?? MousePointerTracker.shared.currentSample.point
    await driver.flushBeforeMouseUp(generation: generation, releasePoint: releasePoint, releaseModifiers: releaseModifiers)
    guard driver.interactionGeneration == generation else { return false }
    if isTabGroupMove, !driver.validateTabGroupMove(generation: generation) { return false }
    let didApplyPendingDragIntent = applyPendingWindowDragIntentIfPossible(
        mouseLocation: releasePoint, modifiers: releaseModifiers
    )
    clearPendingWindowDragIntent()
    if currentlyManipulatedWithMouseWindowId != nil || didApplyPendingDragIntent {
        armGlobalPostDragAxObserverSuppression()
        cancelManipulatedWithMouseState()
        scheduleRefreshSession(.resetManipulatedWithMouse, optimisticallyPreLayoutWorkspaces: true)
    } else {
        driver.stop()
    }
    return true
}

private let adaptiveWeightBeforeResizeWithMouseKey = TreeNodeUserDataKey<CGFloat>(key: "adaptiveWeightBeforeResizeWithMouseKey")

@MainActor
func updateCompositedResizePreview(_ window: Window, rect: Rect) {
    syncClosedWindowsCacheToCurrentWorld()
    // The actively resized content stays real. Hide all tab chrome, including the active
    // group, so every inactive group can be represented by one uninterrupted glass pane.
    WindowTabStripPanelController.shared.hideChromeDuringMouseInteraction(showFrameOnly: false)
    guard let workspace = window.nodeWorkspace,
          workspace.isVisible,
          let weightMap = proposedResizeWeightMap(window, rect: rect)
    else {
        logWindowDragLive("resizePreview hide requested reason=resizePreview.no-workspace-or-weightMap window=\(window.windowId) workspace=\(window.nodeWorkspace?.name.description ?? "nil") visible=\(window.nodeWorkspace?.isVisible.description ?? "nil") hasWeightMap=\(proposedResizeWeightMap(window, rect: rect) != nil)")
        WindowResizePreviewPanel.shared.endStableFrame()
        WindowResizePreviewPanel.shared.hide(reason: "resizePreview.no-workspace-or-weightMap")
        return
    }
    WindowResizePreviewPanel.shared.beginStableFrame(workspace.workspaceMonitor.rect.toAppKitScreenRect)
    let items = windowResizePreviewItems(
        in: workspace,
        weightMap: weightMap,
        excludingActiveWindowId: window.windowId,
    )
    guard !items.isEmpty else {
        logWindowDragLive("resizePreview hide requested reason=resizePreview.no-items window=\(window.windowId)")
        WindowTabStripPanelController.shared.clearHiddenPassiveTabGroupChrome()
        WindowResizePreviewPanel.shared.endStableFrame()
        WindowResizePreviewPanel.shared.hide(reason: "resizePreview.no-items")
        return
    }
    currentlyManipulatedWithMouseWindowId = window.windowId
    setCurrentMouseManipulationKind(.resize)
    WindowResizePreviewPanel.shared.show(items, presentation: .resizeOverlay)
}

@MainActor
func applyResizeWithMouse(_ window: Window, rect: Rect) {
    syncClosedWindowsCacheToCurrentWorld()
    guard let weightMap = proposedResizeWeightMap(window, rect: rect) else { return }
    for change in weightMap.changes {
        change.node.setWeight(change.orientation, change.weight)
    }
    currentlyManipulatedWithMouseWindowId = window.windowId
    setCurrentMouseManipulationKind(.resize)
    clearPendingWindowDragIntent()
}

struct WindowResizeWeightChange {
    let node: TreeNode
    let orientation: Orientation
    let weight: CGFloat
}

struct WindowResizePreviewWeightMap {
    private var weights: [WindowResizeWeightKey: CGFloat] = [:]
    private var nodes: [ObjectIdentifier: TreeNode] = [:]

    @MainActor
    var changes: [WindowResizeWeightChange] {
        weights.compactMap { key, weight in
            guard let node = nodes[key.nodeId] else { return nil }
            return WindowResizeWeightChange(node: node, orientation: key.orientation, weight: weight)
        }
    }

    mutating func set(_ weight: CGFloat, for node: TreeNode, orientation: Orientation) {
        let nodeId = ObjectIdentifier(node)
        weights[WindowResizeWeightKey(nodeId: nodeId, orientation: orientation)] = weight
        nodes[nodeId] = node
    }

    @MainActor
    func weight(for node: TreeNode, orientation: Orientation) -> CGFloat {
        weights[WindowResizeWeightKey(nodeId: ObjectIdentifier(node), orientation: orientation)] ??
            node.getWeight(orientation)
    }
}

private struct WindowResizeWeightKey: Hashable {
    let nodeId: ObjectIdentifier
    let orientation: Orientation
}

@MainActor
func proposedResizeWeightMap(_ window: Window, rect: Rect) -> WindowResizePreviewWeightMap? {
    guard window.parent is TilingContainer else { return nil }
    guard let lastAppliedLayoutRect = window.lastAppliedLayoutPhysicalRect else { return nil }
    var weightMap = WindowResizePreviewWeightMap()
    let (lParent, lOwnIndex) = window.closestParent(hasChildrenInDirection: .left, withLayout: .tiles) ?? (nil, nil)
    let (dParent, dOwnIndex) = window.closestParent(hasChildrenInDirection: .down, withLayout: .tiles) ?? (nil, nil)
    let (uParent, uOwnIndex) = window.closestParent(hasChildrenInDirection: .up, withLayout: .tiles) ?? (nil, nil)
    let (rParent, rOwnIndex) = window.closestParent(hasChildrenInDirection: .right, withLayout: .tiles) ?? (nil, nil)
    let table: [(CGFloat, TilingContainer?, Int?, Int?)] = [
        (lastAppliedLayoutRect.minX - rect.minX, lParent, 0,                        lOwnIndex),               // Horizontal, to the left of the window
        (rect.maxY - lastAppliedLayoutRect.maxY, dParent, dOwnIndex.map { $0 + 1 }, dParent?.children.count), // Vertical, to the down of the window
        (lastAppliedLayoutRect.minY - rect.minY, uParent, 0,                        uOwnIndex),               // Vertical, to the up of the window
        (rect.maxX - lastAppliedLayoutRect.maxX, rParent, rOwnIndex.map { $0 + 1 }, rParent?.children.count), // Horizontal, to the right of the window
    ]
    for (diff, parent, startIndex, pastTheEndIndex) in table {
        if let parent, let startIndex, let pastTheEndIndex, pastTheEndIndex - startIndex > 0 && abs(diff) > 5 { // 5 pixels should be enough to fight with accumulated floating precision error
            let orientation = parent.orientation
            let resizedNodes = Array(window.parentsWithSelf.lazy
                .prefix(while: { $0 != parent })
                .filter {
                    let parent = $0.parent as? TilingContainer
                    return parent?.orientation == orientation && parent?.layout == .tiles
                })
            let siblings = Array(parent.children[startIndex ..< pastTheEndIndex])
            let siblingMultiplier = -CGFloat(1).div(siblings.count).orDie()
            let constrainedDiff = constrainedTiledResizeDiff(
                diff,
                adjustments: resizedNodes.map {
                    TiledResizeAdjustment(weight: $0.getWeightBeforeResize(orientation), multiplier: 1)
                } + siblings.map {
                    TiledResizeAdjustment(weight: $0.getWeightBeforeResize(orientation), multiplier: siblingMultiplier)
                },
            )
            let siblingDiff = constrainedDiff.div(siblings.count).orDie()

            for node in resizedNodes {
                weightMap.set(node.getWeightBeforeResize(orientation) + constrainedDiff, for: node, orientation: orientation)
            }
            for sibling in siblings {
                weightMap.set(sibling.getWeightBeforeResize(orientation) - siblingDiff, for: sibling, orientation: orientation)
            }
        }
    }
    return weightMap
}

extension TreeNode {
    @MainActor
    func getWeightBeforeResize(_ orientation: Orientation) -> CGFloat {
        let currentWeight = getWeight(orientation) // Check assertions
        return getUserData(key: adaptiveWeightBeforeResizeWithMouseKey)
            ?? (lastAppliedLayoutVirtualRect?.getDimension(orientation) ?? currentWeight)
            .also { putUserData(key: adaptiveWeightBeforeResizeWithMouseKey, data: $0) }
    }

    func resetResizeWeightBeforeResizeRecursive() {
        cleanUserData(key: adaptiveWeightBeforeResizeWithMouseKey)
        for child in children {
            child.resetResizeWeightBeforeResizeRecursive()
        }
    }
}
