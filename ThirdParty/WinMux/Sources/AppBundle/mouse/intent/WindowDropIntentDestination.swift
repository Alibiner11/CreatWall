import CoreGraphics

@MainActor
func destinationFromWindowDropIntent(
    _ resolution: WindowDropIntentResolution,
    sourceWindow: Window,
    targetWindow: Window,
    mouseLocation: CGPoint,
    subject: WindowDragSubject,
    detachOrigin: TabDetachOrigin,
    usesFreePlacement: Bool = false,
    freeSwapAnchor: Rect? = nil,
) -> WindowDragIntentDestination? {
    func intentOverlayDestination(_ destination: WindowDragIntentDestination) -> WindowDragIntentDestination {
        var result = destination
        result.previewRect = windowDropIntentActivePreviewRect(for: resolution)
        result.interactionRect = resolution.targetFrame
        result.dropIntentOverlay = WindowDropIntentOverlayModel(
            targetFrame: resolution.targetFrame,
            activeZone: resolution.intent.zone,
            cornerRadius: resolution.targetCornerRadius.map(CGFloat.init)
        )
        return result
    }

    if usesFreePlacement, resolution.intent.zone != .tab {
        guard sourceWindow.nearestWindowTabGroup?.usesWindowTabBehavior != true,
              targetWindow.nearestWindowTabGroup?.usesWindowTabBehavior != true
        else { return nil }
        let position = resolution.intent.zone.stackSplitPosition
        let kind: WindowDragIntentKind
        if let position {
            kind = .stackSplit(targetWindowId: targetWindow.windowId, position: position)
        } else {
            guard freeSwapAnchor != nil else { return nil }
            kind = .swap(targetWindowId: targetWindow.windowId)
        }
        return intentOverlayDestination(WindowDragIntentDestination(
            kind: kind,
            previewRect: resolution.targetFrame,
            interactionRect: resolution.targetFrame,
            title: position?.title ?? "Swap Positions",
            subtitle: position?.subtitle ?? "Drop in the body to swap these windows",
            previewStyle: position == nil ? .swap : .stackSplit,
            previewGeometry: position?.previewGeometry ?? .rounded,
            isGroup: false,
        ))
    }

    switch resolution.intent.zone {
        case .tab:
            if let destination = sameTabGroupReturnDestination(
                resolution: resolution,
                sourceWindow: sourceWindow,
                targetWindow: targetWindow,
                subject: subject,
                detachOrigin: detachOrigin
            ) {
                return intentOverlayDestination(destination)
            }
            guard config.windowTabs.enabled,
                  isWindowDragIntentKindEnabled(.tabStack(targetWindowId: targetWindow.windowId)),
                  !shouldSuppressSameTabGroupTabDestination(
                      sourceWindow: sourceWindow,
                      targetWindow: targetWindow,
                      detachOrigin: detachOrigin
                  )
            else { return nil }
            return intentOverlayDestination(WindowDragIntentDestination(
                kind: .tabStack(targetWindowId: targetWindow.windowId),
                previewRect: windowDropIntentActivePreviewRect(for: resolution),
                interactionRect: resolution.targetFrame,
                title: "Insert Into Tabs",
                subtitle: "Drop in the top zone to add this window",
                previewStyle: .tabInsert,
                previewGeometry: .tabStrip,
                isGroup: false,
            ))
        case .middle:
            if let destination = sameTabGroupReturnDestination(
                resolution: resolution,
                sourceWindow: sourceWindow,
                targetWindow: targetWindow,
                subject: subject,
                detachOrigin: detachOrigin
            ) {
                return intentOverlayDestination(destination)
            }
            guard let destination = swapDestination(
                sourceWindow: sourceWindow,
                targetWindow: targetWindow,
                subject: subject,
                detachOrigin: detachOrigin,
            ) else { return nil }
            return intentOverlayDestination(destination)
        case .left, .right, .top, .bottom:
            guard let position = resolution.intent.zone.stackSplitPosition else { return nil }
            guard let destination = stackSplitDestination(
                sourceWindow: sourceWindow,
                targetWindow: targetWindow,
                subject: subject,
                position: position,
                detachOrigin: detachOrigin,
            ) else { return nil }
            return intentOverlayDestination(destination)
    }
}

@MainActor
private func sameTabGroupReturnDestination(
    resolution: WindowDropIntentResolution,
    sourceWindow: Window,
    targetWindow: Window,
    subject: WindowDragSubject,
    detachOrigin: TabDetachOrigin,
) -> WindowDragIntentDestination? {
    guard subject == .window,
          detachOrigin == .tabStrip,
          config.windowTabs.enabled,
          let sourceParent = sourceWindow.parent as? TilingContainer,
          sourceParent.layout == .tabGroup,
          targetWindow.parent === sourceParent
    else { return nil }
    return WindowDragIntentDestination(
        kind: .reorderTab(windowId: sourceWindow.windowId, targetIndex: sourceWindow.ownIndex ?? 0),
        previewRect: windowDropIntentActivePreviewRect(for: resolution),
        interactionRect: resolution.targetFrame,
        title: "Return To Tabs",
        subtitle: "Drop to keep this tab in the current group",
        previewStyle: .tabInsert,
        previewGeometry: .tabStrip,
        isGroup: false,
    )
}

func windowDropIntentActivePreviewRect(for resolution: WindowDropIntentResolution) -> Rect {
    resolution.zones.first { $0.zone == resolution.intent.zone }?.frame ?? resolution.targetFrame
}

@MainActor
func resolveWindowDropIntent(
    sourceWindow: Window,
    targetWindow: Window,
    targetNode: TreeNode,
    mouseLocation: CGPoint,
) -> WindowDropIntentResolution? {
    let targetFrame: Rect?
    if let tabGroup = targetNode as? TilingContainer, tabGroup.layout == .tabGroup {
        targetFrame = tabGroup.lastAppliedLayoutPhysicalRect
    } else {
        targetFrame = targetNode.windowDragVisibleRect
    }
    guard let targetFrame else { return nil }
    return WindowDropIntentResolver(includesTabZone: config.allowsWindowGrouping).resolve(
        sourceWindowId: sourceWindow.windowId,
        targetWindowId: targetWindow.windowId,
        pointer: mouseLocation,
        targetFrame: targetFrame,
    )
}
