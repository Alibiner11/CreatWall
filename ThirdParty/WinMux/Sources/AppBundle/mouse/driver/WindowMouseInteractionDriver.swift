import AppKit
import Common

let resizeGestureCalibrationInterval: TimeInterval = 1.0 / 30.0
let resizePreviewVisibleChangeThreshold = CGFloat(0.5)
private let shakeToggleCooldown: TimeInterval = 1.25

@MainActor
final class WindowMouseInteractionDriver {
    static let shared = WindowMouseInteractionDriver()

    struct MoveSession: Equatable {
        let windowId: UInt32
        let subject: WindowDragSubject
        let detachOrigin: TabDetachOrigin
        let startedInSidebar: Bool
        var freeSourceWorkspaceId: WorkspaceId? = nil
        var freeSwapAnchor: Rect? = nil
        var usesFreePlacement: Bool { freeSourceWorkspaceId != nil }
    }

    struct ResizeSession: Equatable {
        let windowId: UInt32
    }

    struct TabGroupMove {
        let window: Window
        let group: TilingContainer
        let workspace: Workspace
        let baseFrame: Rect
        // Nil for native title drags: the system owns the window position.
        let stripPointerStart: CGPoint?
        let isTiledPreview: Bool
        var retiringBackdropWindowId: UInt32?
        var lastRequestedPosition: CGPoint?
        var samplingFrame = false
        var pendingFrameWrite: RunLoopJob?
    }

    struct PendingResizeCandidate {
        let windowId: UInt32
        let baseRect: Rect
        let observedRect: Rect
        let edges: ResizeGestureEdges
        let mouseSample: MousePointerSample
    }

    struct DragSourcePreviewState {
        let windowId: UInt32
        let subject: WindowDragSubject
        let anchorRect: Rect
        let mouseOffset: CGPoint
    }

    var moveSession: MoveSession?
    private(set) var tabGroupMove: TabGroupMove?
    var resizeSession: ResizeSession?
    var dragSourcePreviewState: DragSourcePreviewState?
    var pendingResizeCandidate: PendingResizeCandidate?
    var resizeGesture: ResizeGestureSessionState?
    var isResizeSampleInFlight = false
    var isMouseUpResetScheduled = false
    var lastRenderedResizePreviewRect: Rect?
    var shakeGesture: WindowShakeGestureRecognizer?
    var didToggleLayoutWithShake = false
    private var freeMoveStart: FreeWindowPlacementSurface?
    private var capturedTabGroup: (group: TilingContainer, workspace: Workspace)?
    private var freeResizeWindowId: UInt32?
    private(set) var interactionGeneration: UInt64 = 0
    private var resettingGeneration: UInt64?
    var isResettingMouseInteraction: Bool { resettingGeneration == interactionGeneration }

    private init() {}
}

extension WindowMouseInteractionDriver {
    func startDisplayLoop() {
        DisplayRefreshDriver.shared.add(owner: self) { [weak self] _ in
            self?.displayFrame()
        }
    }

    func displayFrame() {
        guard isLeftMouseButtonDown else {
            finishAfterMissedMouseUpIfNeeded()
            return
        }
        if moveSession == nil, resizeSession == nil {
            if !trackCapturedNativeTabGroupDrag() { DisplayRefreshDriver.shared.remove(owner: self) }
            return
        }
        renderMoveFrame(force: false)
        sampleResizeFrame(force: false)
    }

    func finishAfterMissedMouseUpIfNeeded() {
        guard resizeSession != nil || moveSession != nil else {
            logWindowDragLive("resizePreview hide requested reason=displayLoop.idle mouseDown=\(isLeftMouseButtonDown)")
            DisplayRefreshDriver.shared.remove(owner: self)
            WindowResizePreviewPanel.shared.endStableFrame()
            WindowResizePreviewPanel.shared.hide(reason: "displayLoop.idle")
            return
        }
        guard !isMouseUpResetScheduled else { return }
        isMouseUpResetScheduled = true
        DisplayRefreshDriver.shared.remove(owner: self)
        let generation = interactionGeneration
        let releasePoint = mouseLocation
        let releaseModifiers = currentSessionModifierFlags()
        Task { @MainActor in
            try? await resetManipulatedWithMouseIfPossible(
                generation: generation, releasePoint: releasePoint, releaseModifiers: releaseModifiers
            )
        }
    }
}

extension WindowMouseInteractionDriver {
    func noteGlobalDragActivity() {
        if moveSession != nil, tabGroupMove == nil || tabGroupMove?.stripPointerStart != nil {
            renderMoveFrame(force: false)
        }
        if resizeSession != nil {
            sampleResizeFrame(force: false)
        }
    }

    func beginMouseUpReset(generation: UInt64) -> Bool {
        guard generation == interactionGeneration, resettingGeneration != generation else { return false }
        resettingGeneration = generation
        return true
    }

    private func advanceInteractionGeneration() {
        interactionGeneration &+= 1
        isMouseUpResetScheduled = false
        resettingGeneration = nil
    }

    func flushBeforeMouseUp(generation: UInt64, releasePoint: CGPoint, releaseModifiers: CGEventFlags) async {
        guard generation == interactionGeneration else { return }
        if let session = moveSession {
            if let tabGroupMove {
                await flushTabGroupMove(tabGroupMove, generation: generation, releasePoint: releasePoint, modifiers: releaseModifiers)
            } else if session.usesFreePlacement {
                await flushFreeMove(session: session, generation: generation, releasePoint: releasePoint, modifiers: releaseModifiers)
            } else if currentlyManipulatedWithMouseWindowId == session.windowId,
                      Window.get(byId: session.windowId) != nil {
                renderMoveFrame(force: true, mouseLocation: releasePoint, modifiers: releaseModifiers)
            }
        }
        guard interactionGeneration == generation, let resizeSession else { return }
        defer {
            if interactionGeneration == generation { finishResizeFlush(session: resizeSession) }
        }
        guard let window = Window.get(byId: resizeSession.windowId) else { return }
        guard let rect = await finalResizeRect(for: resizeSession, window: window) else { return }
        guard interactionGeneration == generation, self.resizeSession == resizeSession else { return }
        updateResizePreviewIfNeeded(window: window, rect: rect, force: true)
        applyResizeWithMouse(window, rect: rect)
    }

    private func flushFreeMove(session: MoveSession, generation: UInt64, releasePoint: CGPoint, modifiers: CGEventFlags) async {
        guard let source = Window.get(byId: session.windowId), let workspace = source.nodeWorkspace,
              workspace.id == session.freeSourceWorkspaceId
        else {
            clearPendingWindowDragIntent()
            return
        }
        // The WindowServer bounds can lag a native resize immediately followed by release.
        let actualFrame = try? await source.getAxRect()
        guard interactionGeneration == generation else { return }
        guard !config.forceTiling, moveSession == session, getCurrentMouseManipulationKind() == .move,
              currentlyManipulatedWithMouseWindowId == session.windowId,
              Window.get(byId: session.windowId) === source, source.nodeWorkspace === workspace,
              workspace.isVisible, source.participatesInWorkspaceFocus, !source.isHiddenInCorner,
              source.nearestWindowTabGroup?.usesWindowTabBehavior != true,
              let anchor = draggedWindowAnchorRect(for: session.windowId), let actualFrame,
              abs(anchor.width - actualFrame.width) <= 1, abs(anchor.height - actualFrame.height) <= 1
        else {
            clearPendingWindowDragIntent()
            return
        }
        renderMoveFrame(force: true, mouseLocation: releasePoint, modifiers: modifiers)
        if debugPendingWindowDragIntentSummary() == nil {
            rebindNaturallyMovedFreeWindow(source, frame: actualFrame)
        }
    }

    func stop() {
        logWindowDragLive("driver.stop moveSession=\(String(describing: moveSession)) resizeSession=\(String(describing: resizeSession)) manipulated=\(currentlyManipulatedWithMouseWindowId?.description ?? "nil") kind=\(getCurrentMouseManipulationKind()) mouseDown=\(isLeftMouseButtonDown)")
        advanceInteractionGeneration()
        DisplayRefreshDriver.shared.remove(owner: self)
        moveSession = nil
        clearTabGroupMove()
        resizeSession = nil
        dragSourcePreviewState = nil
        pendingResizeCandidate = nil
        freeMoveStart = nil
        capturedTabGroup = nil
        freeResizeWindowId = nil
        shakeGesture = nil
        didToggleLayoutWithShake = false
        resetResizeTrackingState()
        WindowResizePreviewPanel.shared.endStableFrame()
        WindowResizePreviewPanel.shared.hide(reason: "driver.stop")
        WindowMouseInteractionOpacityController.shared.restore()
        WindowTabStripPanelController.shared.showChromeDuringMouseInteraction()
    }

    func finishResizeFlush(session: ResizeSession) {
        if resizeSession == session {
            resizeSession = nil
        }
        pendingResizeCandidate = nil
        resetResizeTrackingState()
        WindowResizePreviewPanel.shared.endStableFrame()
        WindowResizePreviewPanel.shared.hide(reason: "driver.finishResizeFlush")
    }
}

extension WindowMouseInteractionDriver {
    func beginCompositedMovePreview(sourceWindow: Window, session: MoveSession, pointerStart: CGPoint? = nil) {
        guard session.subject == .group else {
            clearMovePreview()
            return
        }
        guard let anchorRect = draggedWindowAnchorRect(for: sourceWindow.windowId) ??
            resolvedDraggedWindowAnchorRect(for: sourceWindow, subject: session.subject),
            anchorRect.width > 0,
            anchorRect.height > 0
        else {
            clearMovePreview()
            return
        }
        let mouseLocation = MousePointerTracker.shared.currentSample.point
        let pointerStart = pointerStart ?? mouseLocation
        dragSourcePreviewState = DragSourcePreviewState(
            windowId: sourceWindow.windowId,
            subject: session.subject,
            anchorRect: anchorRect,
            mouseOffset: CGPoint(x: pointerStart.x - anchorRect.topLeftX, y: pointerStart.y - anchorRect.topLeftY)
        )
        updateCompositedMovePreview(sourceWindow: sourceWindow, mouseLocation: mouseLocation)
    }

    func updateCompositedMovePreview(sourceWindow: Window, mouseLocation: CGPoint) {
        guard let state = dragSourcePreviewState,
              state.windowId == sourceWindow.windowId,
              state.subject == .group
        else { return }
        let frame = Rect(
            topLeftX: mouseLocation.x - state.mouseOffset.x,
            topLeftY: mouseLocation.y - state.mouseOffset.y,
            width: state.anchorRect.width,
            height: state.anchorRect.height,
        )
        guard let item = windowDragSourcePreviewItem(window: sourceWindow, subject: state.subject, frame: frame)
        else { return }
        if let stableFrame = windowResizePreviewAllScreensFrame() {
            WindowResizePreviewPanel.shared.beginStableFrame(stableFrame)
        } else {
            WindowResizePreviewPanel.shared.endStableFrame()
        }
        WindowResizePreviewPanel.shared.show([item])
    }
}

extension WindowMouseInteractionDriver {
    func renderMoveFrame(force: Bool, mouseLocation: CGPoint? = nil, modifiers: CGEventFlags = currentSessionModifierFlags()) {
        guard let session = moveSession else { return }
        guard (isLeftMouseButtonDown || force), getCurrentMouseManipulationKind() == .move else { return }
        guard !isResettingMouseInteraction || force else { return }
        let generation = interactionGeneration
        if tabGroupMove != nil, !validateTabGroupMove(generation: generation) { return }
        guard currentlyManipulatedWithMouseWindowId == session.windowId,
              let sourceWindow = Window.get(byId: session.windowId)
        else {
            clearPendingWindowDragIntent()
            stop()
            return
        }

        let mouse = mouseLocation ?? MousePointerTracker.shared.currentSample.point
        if let tabGroupMove, !tabGroupMove.isTiledPreview {
            if tabGroupMove.stripPointerStart == nil {
                // Follow the composited content without waiting for a remote AX frame read.
                if let frame = onScreenWindowServerFrame(of: sourceWindow) {
                    WindowTabStripPanelController.shared.updateMovingTabGroupChrome(window: sourceWindow, activeWindowRect: frame)
                }
                return
            }
            requestTabGroupPosition(tabGroupMove, pointer: mouse, generation: generation)
            sampleMovingTabGroupFrame(sourceWindow)
        }
        if !session.usesFreePlacement && tabGroupMove == nil {
            detectShakeIfNeeded(sourceWindow: sourceWindow, session: session)
        }
        updateCompositedMovePreview(sourceWindow: sourceWindow, mouseLocation: mouse)
        let isPointerInsideSidebar = WorkspaceSidebarPanel.panel(containing: mouse) != nil
        let shouldProcess = session.startedInSidebar || isPointerInsideSidebar || WindowDragFrameGate.shared.shouldProcess(
            windowId: sourceWindow.windowId,
            point: mouse,
            force: force,
        )
        let gateState = WindowDragFrameGate.shared.state(for: sourceWindow.windowId)
        logWindowDragHitTestIfNeeded(
            signature: "drag-live:frame:window=\(sourceWindow.windowId):bucket=\(debugDescribeDragPointBucket(mouse)):process=\(shouldProcess):settled=\(gateState?.isSettled.description ?? "nil")",
            "[drag-live] frame window=\(sourceWindow.windowId) subject=\(debugDescribe(session.subject)) origin=\(session.detachOrigin) mouse=\(debugDescribe(mouse)) bucket=\(debugDescribeDragPointBucket(mouse)) shouldProcess=\(shouldProcess) velocity=\(gateState?.velocity.description ?? "nil") settled=\(gateState?.isSettled.description ?? "nil") force=\(force)"
        )
        guard shouldProcess else { return }

        renderManagedMoveFrame(sourceWindow: sourceWindow, mouseLocation: mouse, session: session, modifiers: modifiers)
    }

    func renderManagedMoveFrame(sourceWindow: Window, mouseLocation: CGPoint, session: MoveSession, modifiers: CGEventFlags) {
        if didToggleLayoutWithShake {
            clearPendingWindowDragIntent()
            if sourceWindow.isFloating {
                moveFloatingWindowWithMouse(sourceWindow)
            }
            return
        }
        if WorkspaceSidebarPanel.panel(containing: mouseLocation) != nil {
            _ = updatePendingWindowDragIntent(
                sourceWindow: sourceWindow,
                mouseLocation: mouseLocation,
                subject: session.subject,
                detachOrigin: session.detachOrigin,
                modifiers: modifiers,
            )
            return
        }
        if session.startedInSidebar {
            refreshActiveWorkspaceSidebarDragPreviewIfNeeded()
            _ = updatePendingWindowDragIntent(
                sourceWindow: sourceWindow,
                mouseLocation: mouseLocation,
                subject: session.subject,
                detachOrigin: session.detachOrigin,
                modifiers: modifiers,
            )
            return
        }
        if session.usesFreePlacement {
            _ = updatePendingWindowDragIntent(
                sourceWindow: sourceWindow,
                mouseLocation: mouseLocation,
                subject: session.subject,
                detachOrigin: session.detachOrigin,
                modifiers: modifiers,
            )
            return
        }
        switch sourceWindow.parent?.cases {
            case .workspace:
                moveFloatingWindowWithMouse(sourceWindow)
            case .tilingContainer:
                _ = updatePendingWindowDragIntent(
                    sourceWindow: sourceWindow,
                    mouseLocation: mouseLocation,
                    subject: session.subject,
                    detachOrigin: session.detachOrigin,
                    modifiers: modifiers,
                )
            case .macosMinimizedWindowsContainer, .macosFullscreenWindowsContainer,
                 .macosPopupWindowsContainer, .macosHiddenAppsWindowsContainer, nil:
                clearPendingWindowDragIntent()
        }
    }
}

extension WindowMouseInteractionDriver {
    func startMove(
        windowId: UInt32,
        subject: WindowDragSubject,
        detachOrigin: TabDetachOrigin,
        startedInSidebar: Bool,
        freeSourceWorkspaceId: WorkspaceId? = nil,
        freeSwapAnchor: Rect? = nil,
        tabGroupMove: TabGroupMove? = nil,
    ) {
        let session = MoveSession(
            windowId: windowId,
            subject: subject,
            detachOrigin: detachOrigin,
            startedInSidebar: startedInSidebar,
            freeSourceWorkspaceId: freeSourceWorkspaceId,
            freeSwapAnchor: freeSwapAnchor,
        )
        let isNewSession = moveSession != session
        if isNewSession {
            advanceInteractionGeneration()
            clearTabGroupMove()
            self.tabGroupMove = tabGroupMove
            WindowDragFrameGate.shared.reset(windowId: windowId)
            shakeGesture = WindowShakeGestureRecognizer()
            didToggleLayoutWithShake = false
        }
        moveSession = session
        if shouldHideOtherWindowsDuringMove(session: session) {
            WindowMouseInteractionOpacityController.shared.update(
                activeWindowId: windowId,
                hidesPassiveTabGroupChrome: false,
            )
        } else {
            WindowMouseInteractionOpacityController.shared.restore()
        }
        if isNewSession {
            configureMoveChrome(windowId: windowId, session: session)
        }
        startDisplayLoop()
        renderMoveFrame(force: isNewSession)
    }

    func shouldHideOtherWindowsDuringMove(session: MoveSession) -> Bool {
        false
    }

    func configureMoveChrome(windowId: UInt32, session: MoveSession) {
        if let tabGroupMove, tabGroupMove.isTiledPreview {
            WindowTabStripPanelController.shared.hideChromeDuringMouseInteraction(showFrameOnly: false)
            beginCompositedMovePreview(
                sourceWindow: tabGroupMove.window, session: session, pointerStart: tabGroupMove.stripPointerStart,
            )
        } else if tabGroupMove != nil {
            clearMovePreview()
            WindowTabStripPanelController.shared.showChromeDuringMouseInteraction()
        } else if shouldShowCompositedGroupMovePreview(session: session) {
            WindowTabStripPanelController.shared.hideChromeDuringMouseInteraction(showFrameOnly: false)
            if let sourceWindow = Window.get(byId: windowId) {
                beginCompositedMovePreview(sourceWindow: sourceWindow, session: session)
            }
        } else {
            clearMovePreview()
            WindowTabStripPanelController.shared.showChromeDuringMouseInteraction()
        }
    }

    func clearMovePreview() {
        dragSourcePreviewState = nil
        WindowResizePreviewPanel.shared.endStableFrame()
        WindowResizePreviewPanel.shared.hide(reason: "moveStart.clearMovePreview")
    }
}

func freeTabGroupTargetPosition(base: Rect, start: CGPoint, current: CGPoint) -> CGPoint {
    CGPoint(x: base.minX + current.x - start.x, y: base.minY + current.y - start.y)
}

extension WindowMouseInteractionDriver {
    @discardableResult
    func startTabGroupMove(
        _ window: Window, origin: TabDetachOrigin, frame: Rect?, stripPointerStart: CGPoint? = nil,
    ) -> Bool {
        let isTiledPreview = config.forceTiling
        guard !isTiledPreview || stripPointerStart != nil,
              !window.isHiddenInCorner, window.participatesInWorkspaceFocus,
              let group = window.nearestWindowTabGroup, group.showsWindowTabs,
              group.tabActiveWindow === window,
              let workspace = group.nodeWorkspace, workspace.isVisible,
              let frame
        else { return false }
        guard beginWindowMoveWithMouseSessionIfNeeded(
            windowId: window.windowId, subject: .group, detachOrigin: origin, startedInSidebar: false,
            anchorRect: group.lastAppliedLayoutPhysicalRect, refreshActualRects: false,
        ) else { return tabGroupMove?.window === window && validateTabGroupMove(generation: interactionGeneration) }
        let retiringBackdrop = isTiledPreview ? nil
            : WindowTabHandoffBackdropController.shared.withdrawPreparedBackdrop(for: group, owner: window)
        clearPendingWindowDragIntent()
        startMove(
            windowId: window.windowId, subject: .group, detachOrigin: origin, startedInSidebar: false,
            tabGroupMove: TabGroupMove(
                window: window, group: group, workspace: workspace, baseFrame: frame,
                stripPointerStart: stripPointerStart, isTiledPreview: isTiledPreview,
                retiringBackdropWindowId: stripPointerStart == nil ? nil : retiringBackdrop,
            ),
        )
        return true
    }

    @discardableResult
    func validateTabGroupMove(generation: UInt64) -> Bool {
        guard interactionGeneration == generation, let move = tabGroupMove else { return false }
        let window = move.window
        guard move.isTiledPreview == config.forceTiling,
              moveSession?.subject == .group, moveSession?.windowId == window.windowId,
              getCurrentMouseManipulationKind() == .move, currentlyManipulatedWithMouseWindowId == window.windowId,
              Window.get(byId: window.windowId) === window, window.nearestWindowTabGroup === move.group,
              move.group.showsWindowTabs, move.group.tabActiveWindow === window,
              window.nodeWorkspace === move.workspace, move.group.nodeWorkspace === move.workspace,
              move.workspace.isVisible, window.participatesInWorkspaceFocus, !window.isHiddenInCorner
        else {
            cancelTabGroupMoveIfPresent()
            return false
        }
        return true
    }

    func cancelTabGroupMoveIfPresent() {
        guard tabGroupMove != nil else { return }
        cancelManipulatedWithMouseState()
        clearPendingWindowDragIntent()
    }

    private func clearTabGroupMove() {
        tabGroupMove?.pendingFrameWrite?.cancel()
        tabGroupMove = nil
        WindowTabStripPanelController.shared.clearMovingTabGroupChrome()
    }

    private func requestTabGroupPosition(_ move: TabGroupMove, pointer: CGPoint, generation: UInt64) {
        guard let start = move.stripPointerStart, validateTabGroupMove(generation: generation) else { return }
        let proposed = freeTabGroupTargetPosition(base: move.baseFrame, start: start, current: pointer)
        guard proposed != move.baseFrame.topLeftCorner || tabGroupMove?.lastRequestedPosition != nil else { return }
        guard tabGroupBackdropHasRetired() else { return }
        let content = Rect(topLeftX: proposed.x, topLeftY: proposed.y, width: move.baseFrame.width, height: move.baseFrame.height)
        let monitor = windowTabContentMonitor(for: content, preferred: move.workspace.workspaceMonitor)
        let position = monitor.map { reservingWindowTabRailSpace(in: content, visibleRect: $0.visibleRect).topLeftCorner } ?? proposed
        guard position != tabGroupMove?.lastRequestedPosition else { return }
        tabGroupMove?.lastRequestedPosition = position
        if let native = move.window as? MacWindow {
            tabGroupMove?.pendingFrameWrite = native.macApp.setAxFrame(native.windowId, position, nil)
        } else {
            move.window.setAxFrame(position, nil)
        }
    }

    private func tabGroupBackdropHasRetired() -> Bool {
        guard let id = tabGroupMove?.retiringBackdropWindowId else { return true }
        // Order-out in this process and the next AX move in another process are published
        // separately. Keep the body at its old frame until WindowServer drops the cover.
        guard let windows = windowServerDescriptions(for: id) else { return false }
        guard !windows.contains(where: {
            ($0[kCGWindowIsOnscreen as String] as? Bool) == true && ($0[kCGWindowAlpha as String] as? Double ?? 1) > 0
        }) else { return false }
        tabGroupMove?.retiringBackdropWindowId = nil
        return true
    }

    private func sampleMovingTabGroupFrame(_ window: Window) {
        let generation = interactionGeneration
        guard tabGroupMove?.window === window, tabGroupMove?.samplingFrame == false,
              resettingGeneration != generation
        else { return }
        tabGroupMove?.samplingFrame = true
        Task { @MainActor in
            let axFrame = try? await window.getAxRect()
            guard self.validateTabGroupMove(generation: generation) else { return }
            self.tabGroupMove?.samplingFrame = false
            guard self.resettingGeneration != generation,
                  let frame = onScreenWindowServerFrame(of: window) ?? axFrame
            else { return }
            WindowTabStripPanelController.shared.updateMovingTabGroupChrome(window: window, activeWindowRect: frame)
        }
    }

    private func flushTabGroupMove(_ move: TabGroupMove, generation: UInt64, releasePoint: CGPoint, modifiers: CGEventFlags) async {
        guard validateTabGroupMove(generation: generation) else { return }
        if move.isTiledPreview {
            renderMoveFrame(force: true, mouseLocation: releasePoint, modifiers: modifiers)
            return
        }
        let isNativeTitleDrag = move.stripPointerStart == nil
        if !isNativeTitleDrag {
            // An immediate mouse-up may precede the first compositor acknowledgement.
            // Give that same in-flight withdrawal time to finish before the final write.
            let deadline = ContinuousClock.now + .milliseconds(100)
            while !tabGroupBackdropHasRetired(), ContinuousClock.now < deadline {
                guard (try? await Task.sleep(for: .milliseconds(8))) != nil,
                      validateTabGroupMove(generation: generation) else { return }
            }
            requestTabGroupPosition(move, pointer: releasePoint, generation: generation)
        }
        // Mouse-up pauses the display loop. Publish its last native position while AX settles.
        if isNativeTitleDrag, let frame = onScreenWindowServerFrame(of: move.window) {
            WindowTabStripPanelController.shared.updateMovingTabGroupChrome(window: move.window, activeWindowRect: frame)
        }
        // This also records the final AX frame and waits behind any cancellable strip position write.
        let axFrame = try? await move.window.getAxRect()
        guard validateTabGroupMove(generation: generation) else { return }
        let frame = isNativeTitleDrag ? onScreenWindowServerFrame(of: move.window) ?? axFrame : axFrame
        if let frame {
            WindowTabStripPanelController.shared.updateMovingTabGroupChrome(window: move.window, activeWindowRect: frame)
        }
        if !isNativeTitleDrag { renderMoveFrame(force: true, mouseLocation: releasePoint, modifiers: modifiers) }
    }
}

extension WindowMouseInteractionDriver {
    func detectShakeIfNeeded(sourceWindow: Window, session: MoveSession) {
        guard config.enableShakeToToggleTiling,
              !didToggleLayoutWithShake,
              shouldRecognizeWindowShake(
                  kind: getCurrentMouseManipulationKind(),
                  subject: session.subject,
                  detachOrigin: session.detachOrigin,
                  startedInSidebar: session.startedInSidebar,
                  isPointerInsideSidebar: WorkspaceSidebarPanel.panel(
                      containing: MousePointerTracker.shared.currentSample.point
                  ) != nil,
              ),
              var gesture = shakeGesture
        else { return }
        let sample = MousePointerTracker.shared.currentSample
        guard gesture.observe(sample) else {
            shakeGesture = gesture
            return
        }
        shakeGesture = gesture
        let state = sourceWindow.shakeWindowState
        guard sample.timestamp - state.lastToggleTimestamp >= shakeToggleCooldown else { return }

        clearPendingWindowDragIntent()
        toggleFloatingForShake(sourceWindow)
        state.lastToggleTimestamp = sample.timestamp
        didToggleLayoutWithShake = true
    }

    func toggleFloatingForShake(_ window: Window) {
        guard let workspace = window.nodeWorkspace else { return }
        let state = window.shakeWindowState
        if window.isFloating {
            if let placement = state.tilingPlacement,
               let parent = placement.parent,
               parent.isBound,
               parent.nodeWorkspace === workspace
            {
                window.bind(
                    to: parent,
                    adaptiveWeight: placement.adaptiveWeight,
                    index: min(placement.index, parent.children.count),
                )
            } else {
                let placement = bindingDataForNewTilingWindow(workspace, window: window)
                window.bind(to: placement.parent, adaptiveWeight: placement.adaptiveWeight, index: placement.index)
            }
            state.tilingPlacement = nil
        } else {
            window.lastFloatingSize = window.lastKnownActualRect?.size ??
                window.lastAppliedLayoutPhysicalRect?.size ??
                window.lastFloatingSize
            if let placement = window.bindAsFloatingWindow(to: workspace) {
                state.tilingPlacement = WindowShakeTilingPlacement(placement)
            }
        }
        window.lastAppliedLayoutPhysicalRect = nil
    }
}

extension WindowMouseInteractionDriver {
    func calibrateResizeGesture(window: Window, session: ResizeSession, force: Bool) {
        guard force || !isResizeSampleInFlight else { return }
        isResizeSampleInFlight = true
        let sessionWindowId = session.windowId
        let sample = MousePointerTracker.shared.currentSample
        Task { @MainActor in
            defer { isResizeSampleInFlight = false }
            guard resizeSession?.windowId == sessionWindowId, isLeftMouseButtonDown else { return }
            guard let rect = try? await window.getAxRect() else { return }
            guard resizeSession?.windowId == sessionWindowId, isLeftMouseButtonDown else { return }
            updateCalibratedResizeGesture(
                window: window,
                rect: rect,
                sessionWindowId: sessionWindowId,
                initialSample: sample,
            )
        }
    }

    func updateCalibratedResizeGesture(
        window: Window,
        rect: Rect,
        sessionWindowId: UInt32,
        initialSample: MousePointerSample,
    ) {
        let freshSample = MousePointerTracker.shared.currentSample
        if var gesture = resizeGesture, gesture.windowId == sessionWindowId {
            gesture.calibrate(observedRect: rect, mouse: freshSample.point, timestamp: freshSample.timestamp)
            resizeGesture = gesture
            updateResizePreviewIfNeeded(window: window, rect: gesture.predictedRect(mouse: freshSample.point))
        } else if let gesture = makeResizeGesture(window: window, observedRect: rect, sample: initialSample) {
            resizeGesture = gesture
            updateResizePreviewIfNeeded(window: window, rect: gesture.predictedRect(mouse: freshSample.point), force: true)
        } else {
            updateResizePreviewIfNeeded(window: window, rect: rect, force: true)
        }
    }
}

extension WindowMouseInteractionDriver {
    func makePendingResizeCandidate() async -> PendingResizeCandidate? {
        // The candidate is best-effort calibration data: makeResizeGesture discards it unless
        // its windowId matches the window that actually reports resize events (which is
        // re-verified live there). So the logical focus is good enough here, and it avoids a
        // getNativeFocusedWindow AX round-trip to the focused app on every single left click.
        guard getCurrentMouseManipulationKind() == .none,
              let window = focus.windowOrNil,
              window.parent is TilingContainer,
              !window.isHiddenInCorner
        else { return nil }
        let sample = MousePointerTracker.shared.currentSample
        guard cachedResizeCandidateIsViable(window: window, sample: sample) else { return nil }
        let cachedRect = window.lastKnownActualRect ?? window.lastAppliedLayoutPhysicalRect
        guard let observedRect = (try? await window.getAxRect()) ?? cachedRect else { return nil }
        let baseRect = window.lastAppliedLayoutPhysicalRect ?? observedRect
        let edges = resizeGestureCandidateEdges(mouse: sample.point, rect: observedRect)
        guard edges.hasAny else { return nil }
        return PendingResizeCandidate(
            windowId: window.windowId,
            baseRect: baseRect,
            observedRect: observedRect,
            edges: edges,
            mouseSample: sample,
        )
    }

    func cachedResizeCandidateIsViable(window: Window, sample: MousePointerSample) -> Bool {
        guard let cachedRect = window.lastKnownActualRect ?? window.lastAppliedLayoutPhysicalRect else { return true }
        return resizeGestureCandidateEdges(mouse: sample.point, rect: cachedRect).hasAny
    }
}

extension WindowMouseInteractionDriver {
    func captureFreeMoveStart(at point: CGPoint) {
        if moveSession?.usesFreePlacement == true || tabGroupMove != nil {
            clearPendingWindowDragIntent()
            cancelManipulatedWithMouseState()
        }
        guard getCurrentMouseManipulationKind() == .none else { return }
        advanceInteractionGeneration()
        freeResizeWindowId = nil
        freeMoveStart = freeWindowPlacementSurface(at: point, in: point.monitorApproximation.activeWorkspace)
        capturedTabGroup = nil
        if let window = freeMoveStart?.window, let group = window.nearestWindowTabGroup,
           group.showsWindowTabs, group.tabActiveWindow === window, let workspace = window.nodeWorkspace {
            capturedTabGroup = (group, workspace)
        }
    }

    func trackCapturedNativeTabGroupDrag(observedWindow: Window? = nil) -> Bool {
        guard !config.forceTiling, getCurrentMouseManipulationKind() == .none,
              let start = freeMoveStart, let captured = capturedTabGroup,
              observedWindow == nil || observedWindow === start.window,
              RunSessionGuard.isServerEnabled != nil
        else { return false }

        let window = start.window
        guard Window.get(byId: window.windowId) === window, !isResizingFreeWindow(window),
              !window.isHiddenInCorner, window.participatesInWorkspaceFocus,
              window.nearestWindowTabGroup === captured.group, captured.group.showsWindowTabs,
              captured.group.tabActiveWindow === window, window.nodeWorkspace === captured.workspace,
              captured.workspace.isVisible
        else {
            // An AX notification from the old owner must not restart a drag after the capture lost ownership.
            return observedWindow != nil
        }
        guard let frame = onScreenWindowServerFrame(of: window) else { return false }

        // A top/left resize moves the origin too. Only a translation of the captured window
        // at its original size starts a move; movement of a detached browser window is irrelevant.
        if frame.size != start.frame.size {
            noteFreeWindowResize(window, isLeftButtonDown: true)
            return observedWindow != nil
        }
        if frame.topLeftCorner != start.frame.topLeftCorner {
            return startTabGroupMove(window, origin: .window, frame: start.frame)
        }
        return true
    }

    func capturePendingResizeCandidate() async {
        let generation = interactionGeneration
        let candidate = await makePendingResizeCandidate()
        guard interactionGeneration == generation else { return }
        pendingResizeCandidate = candidate
    }

    func startFreeWindowMove(_ window: Window, fallbackAnchor: Rect?, isLeftButtonDown: Bool = isLeftMouseButtonDown) -> Bool {
        if moveSession?.windowId == window.windowId, moveSession?.usesFreePlacement == true { return true }
        let original = freeMoveStart?.window === window ? freeMoveStart?.frame : nil
        guard freeResizeWindowId != window.windowId, isLeftButtonDown,
              let workspace = window.nodeWorkspace, workspace.isVisible, !window.isHiddenInCorner,
              let anchor = original ?? fallbackAnchor
        else { return false }
        _ = beginWindowMoveWithMouseSessionIfNeeded(
            windowId: window.windowId, subject: .window, detachOrigin: .window, startedInSidebar: false,
            anchorRect: anchor, refreshActualRects: true
        )
        startMove(windowId: window.windowId, subject: .window, detachOrigin: .window,
                  startedInSidebar: false, freeSourceWorkspaceId: workspace.id, freeSwapAnchor: original)
        return true
    }

    func ownsFreeWindowMove(_ window: Window) -> Bool {
        moveSession?.windowId == window.windowId && moveSession?.usesFreePlacement == true
    }

    func isResizingFreeWindow(_ window: Window) -> Bool {
        freeResizeWindowId == window.windowId
    }

    func noteFreeWindowResize(_ window: Window, isLeftButtonDown: Bool) {
        let ownsMove = ownsFreeWindowMove(window) || ownsNativeFreeTabGroupMove(window)
        guard isLeftButtonDown, focus.windowOrNil === window || ownsMove || freeMoveStart?.window === window
        else { return }
        if ownsMove {
            clearPendingWindowDragIntent()
            cancelManipulatedWithMouseState()
        }
        freeResizeWindowId = window.windowId
    }

    func ownsNativeFreeTabGroupMove(_ window: Window) -> Bool {
        tabGroupMove?.window === window && tabGroupMove?.stripPointerStart == nil
    }

    func makeResizeGesture(window: Window, observedRect: Rect?, sample: MousePointerSample) -> ResizeGestureSessionState? {
        guard let observedRect = observedRect ?? window.lastKnownActualRect ?? window.lastAppliedLayoutPhysicalRect else { return nil }
        if let pendingResizeCandidate,
           pendingResizeCandidate.windowId == window.windowId
        {
            return makeResizeGestureSession(
                windowId: window.windowId,
                baseRect: pendingResizeCandidate.baseRect,
                observedRect: pendingResizeCandidate.observedRect,
                mouse: pendingResizeCandidate.mouseSample.point,
                edges: pendingResizeCandidate.edges,
                timestamp: pendingResizeCandidate.mouseSample.timestamp,
            )
        }
        return makeResizeGestureFromObservedRect(window: window, observedRect: observedRect, sample: sample)
    }

    func makeResizeGestureFromObservedRect(
        window: Window,
        observedRect: Rect,
        sample: MousePointerSample,
    ) -> ResizeGestureSessionState? {
        let baseRect = window.lastAppliedLayoutPhysicalRect ?? observedRect
        return makeResizeGestureSession(
            windowId: window.windowId,
            baseRect: baseRect,
            observedRect: observedRect,
            mouse: sample.point,
            edges: resizeGestureEdges(baseRect: baseRect, observedRect: observedRect, mouse: sample.point),
            timestamp: sample.timestamp,
        )
    }
}

extension WindowMouseInteractionDriver {
    func beginStableResizePreviewFrame(for window: Window) {
        guard let workspace = window.nodeWorkspace else { return }
        WindowResizePreviewPanel.shared.beginStableFrame(workspace.workspaceMonitor.rect.toAppKitScreenRect)
    }

    func updateResizePreviewIfNeeded(window: Window, rect: Rect, force: Bool = false) {
        guard force || resizePreviewHasVisibleChange(from: lastRenderedResizePreviewRect, to: rect) else { return }
        lastRenderedResizePreviewRect = rect
        updateCompositedResizePreview(window, rect: rect)
    }
}

func resizePreviewHasVisibleChange(from previous: Rect?, to next: Rect) -> Bool {
    guard let previous else { return true }
    return abs(previous.topLeftX - next.topLeftX) >= resizePreviewVisibleChangeThreshold ||
        abs(previous.topLeftY - next.topLeftY) >= resizePreviewVisibleChangeThreshold ||
        abs(previous.width - next.width) >= resizePreviewVisibleChangeThreshold ||
        abs(previous.height - next.height) >= resizePreviewVisibleChangeThreshold
}

extension WindowMouseInteractionDriver {
    func sampleResizeFrame(force: Bool) {
        guard let session = resizeSession else {
            logWindowDragLive("resize.sample skipped reason=no-session force=\(force) mouseDown=\(isLeftMouseButtonDown) kind=\(getCurrentMouseManipulationKind())")
            return
        }
        guard isLeftMouseButtonDown, getCurrentMouseManipulationKind() == .resize else {
            logWindowDragLive("resize.sample skipped reason=inactive session=\(session.windowId) force=\(force) mouseDown=\(isLeftMouseButtonDown) kind=\(getCurrentMouseManipulationKind())")
            return
        }
        guard let window = Window.get(byId: session.windowId) else {
            logWindowDragLive("resize.sample missing-window session=\(session.windowId); stopping driver")
            stop()
            return
        }

        let sample = MousePointerTracker.shared.currentSample
        if var gesture = resizeGesture, gesture.windowId == session.windowId {
            let rect = gesture.predictedRect(mouse: sample.point)
            logWindowDragLive("resize.sample predicted session=\(session.windowId) force=\(force) mouse=\(debugDescribe(sample.point)) rect=\(debugDescribe(rect))")
            gesture.latestRect = rect
            resizeGesture = gesture
            updateResizePreviewIfNeeded(window: window, rect: rect, force: force)
            if force || sample.timestamp - gesture.lastCalibrationTimestamp >= resizeGestureCalibrationInterval {
                calibrateResizeGesture(window: window, session: session, force: false)
            }
            return
        }

        guard force || !isResizeSampleInFlight else {
            logWindowDragLive("resize.sample skipped reason=calibration-in-flight session=\(session.windowId)")
            return
        }
        logWindowDragLive("resize.sample calibrating session=\(session.windowId) force=\(force)")
        calibrateResizeGesture(window: window, session: session, force: force)
    }

    func finalResizeRect(for session: ResizeSession, window: Window) async -> Rect? {
        if let rect = try? await window.getAxRect() {
            return rect
        }
        if let resizeGesture, resizeGesture.windowId == session.windowId {
            return resizeGesture.predictedRect(mouse: MousePointerTracker.shared.currentSample.point)
        }
        return window.lastKnownActualRect ?? window.lastAppliedLayoutPhysicalRect
    }
}

extension WindowMouseInteractionDriver {
    func startResize(windowId: UInt32) {
        let session = ResizeSession(windowId: windowId)
        let isNewSession = resizeSession != session
        logWindowDragLive("resize.start window=\(windowId) isNewSession=\(isNewSession) existingSession=\(String(describing: resizeSession)) mouseDown=\(isLeftMouseButtonDown) kind=\(getCurrentMouseManipulationKind())")
        if isNewSession {
            advanceInteractionGeneration()
            if tabGroupMove != nil {
                moveSession = nil
                dragSourcePreviewState = nil
                clearTabGroupMove()
            }
            resetResizeTrackingState()
            clearPendingWindowDragIntent()
        }
        resizeSession = session
        currentlyManipulatedWithMouseWindowId = windowId
        WindowMouseInteractionOpacityController.shared.update(
            activeWindowId: windowId,
            hidesPassiveTabGroupChrome: true,
        )
        setCurrentMouseManipulationKind(.resize)
        configureResizeChrome(windowId: windowId)
        startDisplayLoop()
        sampleResizeFrame(force: true)
    }

    func configureResizeChrome(windowId: UInt32) {
        guard let window = Window.get(byId: windowId) else {
            logWindowDragLive("resize.configureChrome missing-window window=\(windowId)")
            WindowTabStripPanelController.shared.hideChromeDuringMouseInteraction()
            return
        }
        logWindowDragLive("resize.configureChrome window=\(windowId) lastKnown=\(debugDescribe(window.lastKnownActualRect)) lastApplied=\(debugDescribe(window.lastAppliedLayoutPhysicalRect))")
        WindowTabStripPanelController.shared.hideChromeDuringMouseInteraction(showFrameOnly: false)
        if resizeGesture == nil {
            let sample = MousePointerTracker.shared.currentSample
            resizeGesture = makeResizeGesture(window: window, observedRect: window.lastKnownActualRect, sample: sample)
        }
        guard let rect = resizeGesture?.predictedRect(mouse: MousePointerTracker.shared.currentSample.point) ??
            window.lastAppliedLayoutPhysicalRect ??
            window.lastKnownActualRect
        else { return }
        beginStableResizePreviewFrame(for: window)
        updateResizePreviewIfNeeded(window: window, rect: rect, force: true)
    }

    func resetResizeTrackingState() {
        resizeGesture = nil
        isResizeSampleInFlight = false
        isMouseUpResetScheduled = false
        lastRenderedResizePreviewRect = nil
    }
}
