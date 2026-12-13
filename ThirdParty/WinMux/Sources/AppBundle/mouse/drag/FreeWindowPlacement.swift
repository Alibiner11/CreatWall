import AppKit
import Common

struct FreeWindowPlacementSurface {
    let window: Window
    let frame: Rect
    var hasNativeTilingPreview = false
}

private func freeWindowPlacementFrame(_ info: [String: Any]) -> Rect? {
    guard let bounds = info[kCGWindowBounds as String] as? NSDictionary,
          let frame = CGRect(dictionaryRepresentation: bounds)
    else { return nil }
    return Rect(topLeftX: frame.minX, topLeftY: frame.minY, width: frame.width, height: frame.height)
}

private func placementLayer(_ info: [String: Any], excluding sourceId: UInt32?) -> (id: UInt32, frame: Rect)? {
    guard let id = info[kCGWindowNumber as String] as? UInt32, id != sourceId,
          (info[kCGWindowLayer as String] as? Int ?? 0) == 0,
          (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
          let frame = freeWindowPlacementFrame(info) else { return nil }
    return (id, frame)
}

func visiblePlacementWindows() -> [[String: Any]] {
    CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        as? [[String: Any]] ?? []
}

// Preserve front-to-back order, including unmanaged windows that block a drop.
// The event tap needs only geometry and IDs, never a synchronous WindowServer query.
func freeDragHitRegions(from windows: [[String: Any]], excluding sourceId: UInt32,
                        systemPids: Set<pid_t>) -> [(id: UInt32, frame: Rect)] {
    windows.compactMap { info in
        if let pid = info[kCGWindowOwnerPID as String] as? pid_t, systemPids.contains(pid) { return nil }
        return placementLayer(info, excluding: sourceId)
    }
}

@MainActor
func eligibleFreeDropWindow(_ id: UInt32, in workspace: Workspace) -> Window? {
    guard let window = Window.get(byId: id), window.nodeWorkspace === workspace,
          workspace.isVisible, window.participatesInWorkspaceFocus, !window.isHiddenInCorner else { return nil }
    return window
}

func windowServerDescriptions(for windowId: UInt32) -> [[String: Any]]? {
    // Quartz expects raw CGWindowID values in this array rather than bridged NSNumber objects.
    var id = UnsafeRawPointer(bitPattern: Int(windowId))
    let ids = CFArrayCreate(nil, &id, 1, nil)
    return CGWindowListCreateDescriptionFromArray(ids) as? [[String: Any]]
}

func onScreenWindowServerFrame(of window: Window) -> Rect? {
    let ownerPid = window.app is MacApp ? window.app.pid : myPid
    guard let windows = windowServerDescriptions(for: window.windowId),
          let info = windows.first, info[kCGWindowNumber as String] as? UInt32 == window.windowId,
          info[kCGWindowOwnerPID as String] as? pid_t == ownerPid,
          info[kCGWindowIsOnscreen as String] as? Bool == true,
          let frame = freeWindowPlacementFrame(info), frame.width > 0, frame.height > 0
    else { return nil }
    return frame
}

@MainActor
func freeWindowPlacementSurface(
    at point: CGPoint,
    in workspace: Workspace,
    excluding source: Window? = nil,
) -> FreeWindowPlacementSurface? {
    freeWindowPlacementSurface(at: point, in: workspace, excluding: source, from: visiblePlacementWindows())
}

@MainActor
func freeWindowPlacementSurface(
    at point: CGPoint,
    in workspace: Workspace,
    excluding source: Window?,
    from windows: [[String: Any]],
) -> FreeWindowPlacementSurface? {
    var hasNativeTilingPreview = false
    for info in windows {
        guard let (id, frame) = placementLayer(info, excluding: source?.windowId), frame.contains(point) else { continue }
        // Option-drag inserts two level-zero system preview surfaces around the dragged window.
        // Only look through these during a drop. An unmanaged app still blocks the target behind it.
        if source != nil, let pid = info[kCGWindowOwnerPID as String] as? pid_t,
           NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.apple.WindowManager" {
            hasNativeTilingPreview = true
            continue
        }
        guard let window = eligibleFreeDropWindow(id, in: workspace) else { return nil }
        return FreeWindowPlacementSurface(window: window, frame: frame, hasNativeTilingPreview: hasNativeTilingPreview)
    }
    return nil
}

@MainActor
func rebindNaturallyMovedFreeWindow(_ window: Window, frame: Rect) {
    let targetWorkspace = frame.center.monitorApproximation.activeWorkspace
    if window.nodeWorkspace !== targetWorkspace {
        window.bindAsFloatingWindow(to: targetWorkspace)
    }
}

// The first pair fills the usable monitor. Later drops subdivide only the hovered tile.
// Recognize existing screen halves too, even when they were placed before this session.
func freeSplitBounds(targetFrame: Rect, assigned: Rect?, workArea: Rect) -> Rect {
    if let assigned, workArea.intersection(assigned).isApproximatelyEqual(to: assigned, tolerance: 1) {
        // An app can enforce a minimum size larger than its tile. If it still covers
        // the tile at the assigned origin, never expand the next split over its neighbors.
        if abs(assigned.minX - targetFrame.minX) <= 1, abs(assigned.minY - targetFrame.minY) <= 1,
           targetFrame.width >= assigned.width - 1, targetFrame.height >= assigned.height - 1 {
            return assigned
        }
    }
    let halves: [WindowStackSplitPosition] = [.left, .right, .above, .below]
    if halves.contains(where: { targetFrame.isApproximatelyEqual(to: workArea.stackSplitPlacementRect(position: $0), tolerance: 1) }) {
        return targetFrame
    }
    return workArea
}

@MainActor
func applyFreeWindowPlacement(
    source: Window,
    target: Window,
    sourceAnchor: Rect?,
    targetFrame: Rect,
    position: WindowStackSplitPosition?,
) -> Bool {
    guard source !== target, source.participatesInWorkspaceFocus, target.participatesInWorkspaceFocus,
          !source.isHiddenInCorner, !target.isHiddenInCorner,
          source.nearestWindowTabGroup?.usesWindowTabBehavior != true,
          target.nearestWindowTabGroup?.usesWindowTabBehavior != true,
          let sourceWorkspace = source.nodeWorkspace, sourceWorkspace.isVisible,
          let targetWorkspace = target.nodeWorkspace, targetWorkspace.isVisible
    else { return false }

    if let position {
        let bounds = config.allowsWindowGrouping ? targetFrame : freeSplitBounds(
            targetFrame: targetFrame, assigned: target.freeSplitFrame,
            workArea: targetWorkspace.workspaceMonitor.visibleRectPaddedByOuterGaps
        )
        let (sourceFrame, remainingFrame) = bounds.splitFrames(position: position)
        guard sourceFrame.width > 0, sourceFrame.height > 0, remainingFrame.width > 0, remainingFrame.height > 0 else { return false }
        if sourceWorkspace !== targetWorkspace {
            applySidebarWorkspaceMove(sourceNode: source, sourceWindow: source, targetWorkspace: targetWorkspace)
        }
        source.freeSplitFrame = sourceFrame
        target.freeSplitFrame = remainingFrame
        target.setAxFrame(remainingFrame.topLeftCorner, remainingFrame.size)
        source.setAxFrame(sourceFrame.topLeftCorner, sourceFrame.size)
    } else {
        guard let sourceAnchor else { return false }
        swapNodes(source, target)
        let sourceTile = source.freeSplitFrame
        source.freeSplitFrame = target.freeSplitFrame
        target.freeSplitFrame = sourceTile
        target.setAxFrame(sourceAnchor.topLeftCorner, sourceAnchor.size)
        source.setAxFrame(targetFrame.topLeftCorner, targetFrame.size)
    }
    return source.focusWindow()
}
