import CoreGraphics

@MainActor
func updateDetachedTabFromTabStrip(_ windowId: UInt32) {
    guard let window = Window.get(byId: windowId) else {
        clearPendingWindowDragIntent()
        cancelManipulatedWithMouseState()
        return
    }
    startTabStripWindowMove(window: window, subject: .window, detachOrigin: .tabStrip)
}

@MainActor
func updateMoveFromTabStrip(_ windowId: UInt32, groupDragStart: CGPoint? = nil) {
    guard let window = Window.get(byId: windowId) else {
        clearPendingWindowDragIntent()
        cancelManipulatedWithMouseState()
        return
    }
    if shouldDeferWindowTabStripGroupDragToDetachedTabDrag() {
        return
    }
    if let groupDragStart {
        WindowMouseInteractionDriver.shared.startTabGroupMove(
            window, origin: .tabStrip, frame: window.lastKnownActualRect ?? window.lastAppliedLayoutPhysicalRect,
            stripPointerStart: groupDragStart,
        )
        return
    }
    startTabStripWindowMove(window: window, subject: .group, detachOrigin: .tabStrip)
}

@MainActor
func finishMoveFromTabStrip(generation: UInt64 = WindowMouseInteractionDriver.shared.interactionGeneration) {
    guard shouldHandleWindowTabStripGroupDragEnd() else { return }
    let releasePoint = MousePointerTracker.shared.currentSample.point
    Task { @MainActor in
        try? await resetManipulatedWithMouseIfPossible(generation: generation, releasePoint: releasePoint)
    }
}

@MainActor
private func startTabStripWindowMove(window: Window, subject: WindowDragSubject, detachOrigin: TabDetachOrigin) {
    beginWindowMoveWithMouseSessionIfNeeded(
        windowId: window.windowId,
        subject: subject,
        detachOrigin: detachOrigin,
        startedInSidebar: false,
        anchorRect: resolvedDraggedWindowAnchorRect(for: window, subject: subject),
        refreshActualRects: true,
    )
    WindowMouseInteractionDriver.shared.startMove(
        windowId: window.windowId,
        subject: subject,
        detachOrigin: detachOrigin,
        startedInSidebar: false,
    )
}
