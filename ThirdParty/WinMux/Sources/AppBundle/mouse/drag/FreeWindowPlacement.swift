import AppKit
import Common

struct FreeWindowPlacementSurface {
    let window: Window
    let frame: Rect
}

private func freeWindowPlacementFrame(_ info: [String: Any]) -> Rect? {
    guard let bounds = info[kCGWindowBounds as String] as? NSDictionary,
          let frame = CGRect(dictionaryRepresentation: bounds)
    else { return nil }
    return Rect(topLeftX: frame.minX, topLeftY: frame.minY, width: frame.width, height: frame.height)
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
    guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        as? [[String: Any]] else { return nil }
    return freeWindowPlacementSurface(at: point, in: workspace, excluding: source, from: windows)
}

@MainActor
func freeWindowPlacementSurface(
    at point: CGPoint,
    in workspace: Workspace,
    excluding source: Window?,
    from windows: [[String: Any]],
) -> FreeWindowPlacementSurface? {
    for info in windows {
        guard let id = info[kCGWindowNumber as String] as? UInt32, id != source?.windowId,
              (info[kCGWindowLayer as String] as? Int ?? 0) == 0,
              (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
              let frame = freeWindowPlacementFrame(info), frame.contains(point)
        else { continue }
        guard let window = Window.get(byId: id), window.nodeWorkspace === workspace,
              workspace.isVisible, window.participatesInWorkspaceFocus, !window.isHiddenInCorner
        else { return nil }
        return FreeWindowPlacementSurface(window: window, frame: frame)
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
        let opposite: WindowStackSplitPosition = switch position {
            case .left: .right
            case .right: .left
            case .above: .below
            case .below: .above
        }
        let sourceFrame = targetFrame.stackSplitPlacementRect(position: position)
        let remainingFrame = targetFrame.stackSplitPlacementRect(position: opposite)
        if sourceWorkspace !== targetWorkspace {
            applySidebarWorkspaceMove(sourceNode: source, sourceWindow: source, targetWorkspace: targetWorkspace)
        }
        target.setAxFrame(remainingFrame.topLeftCorner, remainingFrame.size)
        source.setAxFrame(sourceFrame.topLeftCorner, sourceFrame.size)
    } else {
        guard let sourceAnchor else { return false }
        swapNodes(source, target)
        target.setAxFrame(sourceAnchor.topLeftCorner, sourceAnchor.size)
        source.setAxFrame(targetFrame.topLeftCorner, targetFrame.size)
    }
    return source.focusWindow()
}
