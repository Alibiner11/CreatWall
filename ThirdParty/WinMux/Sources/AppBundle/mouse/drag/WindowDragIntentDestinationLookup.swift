import AppKit

@MainActor
func currentWindowDragIntentDestination(
    sourceWindow: Window,
    mouseLocation: CGPoint,
    subject: WindowDragSubject,
    detachOrigin: TabDetachOrigin,
    usesFreePlacement: Bool = false,
    freeSwapAnchor: Rect? = nil,
    modifiers: CGEventFlags = currentSessionModifierFlags(),
) -> WindowDragIntentDestination? {
    if let sidebarDestination = currentSidebarWorkspaceDropDestination(sourceWindow: sourceWindow, mouseLocation: mouseLocation, subject: subject) {
        return sidebarDestination
    }
    if isMouseInsideWorkspaceSidebar(mouseLocation) {
        return nil
    }

    let sourceNode = dragSubjectNode(for: sourceWindow, subject: subject)
    let targetWorkspace = mouseLocation.monitorApproximation.activeWorkspace
    let sourceWorkspace = sourceNode.nodeWorkspace
    let allowsLayout = config.windowDragLayoutTrigger.allowsLayout(with: modifiers)
    if usesFreePlacement {
        guard allowsLayout else { return nil }
        let windows = visiblePlacementWindows()
        WindowMouseInteractionDriver.shared.updateOptionDragTargets(sourceId: sourceWindow.windowId, windows: windows)
        guard let target = freeWindowPlacementSurface(at: mouseLocation, in: targetWorkspace, excluding: sourceWindow, from: windows),
              let resolution = WindowDropIntentResolver(includesTabZone: config.allowsWindowGrouping).resolve(
                sourceWindowId: sourceWindow.windowId,
                targetWindowId: target.window.windowId,
                pointer: mouseLocation,
                targetFrame: target.frame,
              )
        else { return nil }
        var destination = destinationFromWindowDropIntent(
            resolution, sourceWindow: sourceWindow, targetWindow: target.window, mouseLocation: mouseLocation,
            subject: subject, detachOrigin: detachOrigin, usesFreePlacement: true, freeSwapAnchor: freeSwapAnchor
        )
        destination?.hasNativeTilingPreview = target.hasNativeTilingPreview
        return destination
    }
    if allowsLayout, let surfaceDestination = currentWindowSurfaceDestination(
        sourceWindow: sourceWindow,
        mouseLocation: mouseLocation,
        subject: subject,
        detachOrigin: detachOrigin,
    ) {
        return surfaceDestination
    }

    if allowsLayout, let stickyDestination = currentStickyWindowDragIntentDestination(
        sourceWindow: sourceWindow,
        mouseLocation: mouseLocation,
        subject: subject,
        detachOrigin: detachOrigin,
    ) {
        return stickyDestination
    }

    if subject == .window,
       detachOrigin != .tabStrip,
       let detachDestination = currentTabDetachDestination(sourceWindow: sourceWindow, mouseLocation: mouseLocation, origin: detachOrigin)
    {
        return detachDestination
    }

    if allowsLayout, let zoneDestination = workspaceZoneMoveDestination(
        targetWorkspace: targetWorkspace,
        sourceWorkspace: sourceWorkspace,
        mouseLocation: mouseLocation,
        subject: subject,
    ) {
        return zoneDestination
    }
    return workspaceMoveDestination(
        targetWorkspace: targetWorkspace,
        sourceWorkspace: sourceWorkspace,
        subject: subject,
    )
}

@MainActor
private func isMouseInsideWorkspaceSidebar(_ mouseLocation: CGPoint) -> Bool {
    WorkspaceSidebarPanel.panel(containing: mouseLocation) != nil
}

@MainActor
private func workspaceZoneMoveDestination(
    targetWorkspace: Workspace,
    sourceWorkspace: Workspace?,
    mouseLocation: CGPoint,
    subject: WindowDragSubject,
) -> WindowDragIntentDestination? {
    guard targetWorkspace != sourceWorkspace else { return nil }
    let workspaceRect = targetWorkspace.workspaceMonitor.visibleRectPaddedByOuterGaps
    let zones = WindowIntentZoneBuilder.zones(in: workspaceRect, includesTabZone: config.allowsWindowGrouping)
    guard let previewZone = zones.last(where: { $0.frame.contains(mouseLocation) }),
          previewZone.zone.stackSplitPosition != nil
    else {
        return nil
    }
    let zone = previewZone.zone
    return WindowDragIntentDestination(
        kind: .moveToWorkspaceZone(workspaceName: targetWorkspace.name, zone: zone),
        previewRect: previewZone.frame,
        interactionRect: workspaceRect,
        title: zone.workspaceMoveTitle,
        subtitle: "Drop to move this item to \(targetWorkspace.name)",
        previewStyle: zone.previewStyleForWorkspaceMove,
        previewGeometry: zone.previewGeometryForWorkspaceMove,
        isGroup: subject == .group,
        dropIntentOverlay: WindowDropIntentOverlayModel(
            targetFrame: workspaceRect,
            activeZone: zone,
            cornerRadius: nil,
        ),
    )
}

private extension WindowDropZone {
    var previewStyleForWorkspaceMove: WindowTabDropPreviewStyle {
        switch self {
            case .left, .right, .top, .bottom:
                .stackSplit
            case .tab, .middle:
                .workspaceMove
        }
    }

    var previewGeometryForWorkspaceMove: WindowTabDropPreviewGeometry {
        switch self {
            case .left:
                .splitLeft
            case .right:
                .splitRight
            case .top:
                .splitAbove
            case .bottom:
                .splitBelow
            case .tab, .middle:
                .rounded
        }
    }

    var workspaceMoveTitle: String {
        switch self {
            case .left:
                "Move Left"
            case .right:
                "Move Right"
            case .top:
                "Move Above"
            case .bottom:
                "Move Below"
            case .tab, .middle:
                "Move Here"
        }
    }
}

@MainActor
private func workspaceMoveDestination(
    targetWorkspace: Workspace,
    sourceWorkspace: Workspace?,
    subject: WindowDragSubject,
) -> WindowDragIntentDestination? {
    guard targetWorkspace != sourceWorkspace else { return nil }
    let previewRect = targetWorkspace.workspaceMonitor.visibleRectPaddedByOuterGaps
    return WindowDragIntentDestination(
        kind: .moveToWorkspace(workspaceName: targetWorkspace.name),
        previewRect: previewRect,
        interactionRect: previewRect,
        title: "Move Here",
        subtitle: "Drop to move this item to this workspace",
        previewStyle: .workspaceMove,
        previewGeometry: .rounded,
        isGroup: subject == .group,
    )
}
