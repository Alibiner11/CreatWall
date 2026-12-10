import AppKit
import Common

extension Workspace {
    @MainActor
    func layoutWorkspace(
        freeTabFrames: [ObjectIdentifier: Rect]? = nil,
        while isCurrent: @escaping @MainActor () -> Bool = { true },
    ) async throws {
        defer { if isCurrent() { explicitTilingRequested = false } }
        try checkCancellation()
        guard isCurrent() else { return }
        if isEffectivelyEmpty { return }
        let rect = workspaceMonitor.visibleRectPaddedByOuterGaps
        let enforce = config.forceTiling || explicitTilingRequested
        let tabFrames: [ObjectIdentifier: Rect]
        if let freeTabFrames { tabFrames = freeTabFrames }
        else { tabFrames = try await captureFreeTabFrames() }
        try checkCancellation()
        guard isCurrent() else { return }
        let context = LayoutContext(self, enforceFrames: enforce, freeTabFrames: tabFrames, isCurrent: isCurrent)
        if let tabGroup = rootTilingContainer.allTabbedContainersRecursive.first(where: \.hasFullscreenTab) {
            var fullscreenContext = context
            fullscreenContext.isCurrent = {
                isCurrent() && self.rootTilingContainer.allTabbedContainersRecursive.first(where: \.hasFullscreenTab) === tabGroup
            }
            lastAppliedLayoutPhysicalRect = rect
            lastAppliedLayoutVirtualRect = rect
            rootTilingContainer.lastAppliedLayoutPhysicalRect = rect
            rootTilingContainer.lastAppliedLayoutVirtualRect = rect
            tabGroup.lastAppliedLayoutPhysicalRect = rect
            tabGroup.lastAppliedLayoutVirtualRect = rect
            try await hideAllWindowsExcept(tabGroup, fullscreenContext)
            try await tabGroup.layoutRecursive(rect.topLeftCorner, width: rect.width, height: rect.height, virtual: rect, fullscreenContext)
            return
        }
        if let fullscreenWindow = rootTilingContainer.mostRecentWindowRecursive, fullscreenWindow.isFullscreen {
            var fullscreenContext = context
            fullscreenContext.isCurrent = {
                isCurrent() && fullscreenWindow.isFullscreen && self.rootTilingContainer.mostRecentWindowRecursive === fullscreenWindow
            }
            lastAppliedLayoutPhysicalRect = rect
            lastAppliedLayoutVirtualRect = rect
            rootTilingContainer.lastAppliedLayoutPhysicalRect = rect
            rootTilingContainer.lastAppliedLayoutVirtualRect = rect
            try await hideAllWindowsExcept(fullscreenWindow, fullscreenContext)
            try checkCancellation()
            guard fullscreenContext.isCurrent() else { return }
            fullscreenWindow.lastAppliedLayoutVirtualRect = rect
            fullscreenWindow.lastAppliedLayoutPhysicalRect = nil
            fullscreenWindow.layoutFullscreen(context)
            return
        }
        // If monitors are aligned vertically and the monitor below has smaller width, then macOS may not allow the
        // window on the upper monitor to take full width. rect.height - 1 resolves this problem
        // But I also faced this problem in monitors horizontal configuration. ¯\_(ツ)_/¯
        try await layoutRecursive(rect.topLeftCorner, width: rect.width, height: rect.height - 1, virtual: rect, context)
    }
}

extension TreeNode {
    @MainActor
    fileprivate func layoutRecursive(_ point: CGPoint, width: CGFloat, height: CGFloat, virtual: Rect, _ context: LayoutContext) async throws {
        try checkCancellation()
        guard context.isCurrent(), nodeWorkspace === context.workspace else { return }
        let physicalRect = Rect(topLeftX: point.x, topLeftY: point.y, width: width, height: height)
        switch nodeCases {
            case .workspace(let workspace):
                lastAppliedLayoutPhysicalRect = physicalRect
                lastAppliedLayoutVirtualRect = virtual
                try await workspace.rootTilingContainer.layoutRecursive(point, width: width, height: height, virtual: virtual, context)
                for window in workspace.children.filterIsInstance(of: Window.self) {
                    guard context.isCurrent() else { return }
                    window.lastAppliedLayoutPhysicalRect = nil
                    window.lastAppliedLayoutVirtualRect = nil
                    try await window.layoutFloatingWindow(context)
                }
            case .window(let window):
                if window.windowId != currentlyManipulatedWithMouseWindowId || isPinnedDraggedWindow(window.windowId) {
                    let previousPhysicalRect = lastAppliedLayoutPhysicalRect
                    lastAppliedLayoutVirtualRect = virtual
                    let isFullscreenTab = window.nearestWindowTabGroup?.hasFullscreenTab == true
                    if window.isFullscreen && !isFullscreenTab && window == context.workspace.rootTilingContainer.mostRecentWindowRecursive {
                        lastAppliedLayoutPhysicalRect = nil
                        window.layoutFullscreen(context)
                    } else {
                        lastAppliedLayoutPhysicalRect = physicalRect
                        if !isFullscreenTab {
                            window.isFullscreen = false
                        }
                        if !context.enforceFrames {
                            let actual = try await window.getAxRect()
                            try checkCancellation()
                            guard context.isCurrent(), nodeWorkspace === context.workspace else { return }
                            lastAppliedLayoutPhysicalRect = actual
                            lastAppliedLayoutVirtualRect = actual
                        } else {
                            let correction = context.tabRailCorrection
                            if let correction, correction.target == physicalRect {
                                if window.getUserData(key: lastTabRailCorrectionKey) != correction {
                                    // A foreign window may refuse its requested geometry. Do not write
                                    // the same correction again on its resulting AX notifications.
                                    window.putUserData(key: lastTabRailCorrectionKey, data: correction)
                                    window.setAxFrame(point, CGSize(width: width, height: height))
                                    if window is MacWindow {
                                        // This read queues behind the correction before chrome is
                                        // rebuilt, even for apps that emit no geometry notification.
                                        let actual = try await window.getAxRect()
                                        try checkCancellation()
                                        if context.isCurrent(), window.getUserData(key: lastTabRailCorrectionKey) == correction,
                                           let actual, actual.minY >= correction.target.minY, actual.maxY <= correction.target.maxY {
                                            _ = window.cleanUserData(key: lastTabRailCorrectionKey)
                                        }
                                    }
                                }
                            } else {
                                _ = window.cleanUserData(key: lastTabRailCorrectionKey)
                                if !canReuseLastAppliedWindowFrame(previousPhysicalRect: previousPhysicalRect, nextPhysicalRect: physicalRect) {
                                    window.setAxFrame(point, CGSize(width: width, height: height))
                                }
                            }
                            WindowTabHandoffBackdropController.shared.setFinalFrame(for: window, physicalRect)
                        }
                    }
                }
            case .tilingContainer(let container):
                if !context.enforceFrames, container.usesWindowTabBehavior {
                    let observed = context.freeTabFrames[ObjectIdentifier(container)]
                        ?? container.lastAppliedLayoutPhysicalRect ?? physicalRect
                    var frame = observed
                    var tabContext = context
                    let isLiveResize = isLeftMouseButtonDown && container.tabActiveWindow.map {
                        WindowMouseInteractionDriver.shared.isResizingFreeWindow($0)
                    } == true
                    if TrayMenuModel.shared.isEnabled, container.showsWindowTabs, !isLiveResize {
                        let content = windowTabContentRect(forGroupFrameRect: observed)
                        if let monitor = windowTabContentMonitor(for: content, preferred: context.workspace.workspaceMonitor) {
                            let target = reservingWindowTabRailSpace(in: content, visibleRect: monitor.visibleRect)
                            if target != content {
                                frame = windowTabGroupFrameRect(forActiveWindowContentRect: target)
                                tabContext.tabRailCorrection = TabRailCorrection(observed: content, target: target)
                            }
                        }
                    }
                    container.lastAppliedLayoutPhysicalRect = frame
                    container.lastAppliedLayoutVirtualRect = frame
                    tabContext.enforceFrames = true
                    try await container.layoutTabGroup(frame.topLeftCorner, width: frame.width, height: frame.height,
                                                       virtual: frame, tabContext)
                    return
                }
                lastAppliedLayoutPhysicalRect = physicalRect
                lastAppliedLayoutVirtualRect = virtual
                if container.usesWindowTabBehavior {
                    debugFocusLog("layoutRecursive tabContainer=\(ObjectIdentifier(container)) physicalRect=\(physicalRect) virtualRect=\(virtual)")
                }
                switch container.layout {
                    case .tiles:
                        try await container.layoutTiles(point, width: width, height: height, virtual: virtual, context)
                    case .tabGroup:
                        try await container.layoutTabGroup(point, width: width, height: height, virtual: virtual, context)
                }
            case .macosMinimizedWindowsContainer, .macosFullscreenWindowsContainer,
                 .macosPopupWindowsContainer, .macosHiddenAppsWindowsContainer:
                return // Nothing to do for weirdos
        }
    }
}

/// layoutTiles redistributes `delta` across children on every pass, and `sum(weight) + n*delta`
/// does not round-trip through binary floating point. Whether that matters depends on the
/// container width and the child count: for many combinations the result is exact and the old
/// `==` comparison worked, but for others every idle relayout makes the rects oscillate in the
/// last ulp (303.6666666666667 <-> 303.66666666666663), so the comparison never matched and
/// every hotkey rewrote the AX frame of every tiled window. In the default test geometry, 6 and
/// 12 children drift on every pass while 2-5, 8 and 9 do not.
///
/// The drift is bounded at one ulp rather than cumulative -- `delta` is recomputed from the
/// absolute target width each pass, so the error cannot integrate -- which is why a sub-pixel
/// tolerance is the right fix and redistributing the weights differently is not needed.
private let reusableFrameTolerance: CGFloat = 1e-6

private func canReuseLastAppliedWindowFrame(previousPhysicalRect: Rect?, nextPhysicalRect: Rect) -> Bool {
    guard refreshSessionEvent?.canReuseLastAppliedWindowFrames == true else { return false }
    guard let previousPhysicalRect else { return false }
    func same(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) <= reusableFrameTolerance }
    return same(previousPhysicalRect.topLeftX, nextPhysicalRect.topLeftX) &&
        same(previousPhysicalRect.topLeftY, nextPhysicalRect.topLeftY) &&
        same(previousPhysicalRect.width, nextPhysicalRect.width) &&
        same(previousPhysicalRect.height, nextPhysicalRect.height)
}

private struct TabRailCorrection: Equatable {
    let observed: Rect
    let target: Rect
}

private let lastTabRailCorrectionKey = TreeNodeUserDataKey<TabRailCorrection>(key: "lastTabRailCorrection")

private struct LayoutContext {
    let workspace: Workspace
    let resolvedGaps: ResolvedGaps
    var enforceFrames: Bool
    var tabRailCorrection: TabRailCorrection?
    let freeTabFrames: [ObjectIdentifier: Rect]
    var isCurrent: @MainActor () -> Bool

    @MainActor
    init(_ workspace: Workspace, enforceFrames: Bool, freeTabFrames: [ObjectIdentifier: Rect], isCurrent: @escaping @MainActor () -> Bool) {
        self.enforceFrames = enforceFrames
        self.freeTabFrames = freeTabFrames
        self.isCurrent = isCurrent
        self.workspace = workspace
        self.resolvedGaps = ResolvedGaps(gaps: config.gaps, monitor: workspace.workspaceMonitor)
    }
}

extension Window {
    @MainActor
    fileprivate func layoutFloatingWindow(_ context: LayoutContext) async throws {
        // With a single monitor the cross-monitor proportional move below is always a no-op,
        // so skip the AX round-trip it would need. This runs for every floating window on
        // every layout pass.
        if monitors.count == 1 {
            if isFullscreen {
                layoutFullscreen(context)
                isFullscreen = false
            }
            return
        }
        let workspace = context.workspace
        let windowRect = try await getAxRect() // Probably not idempotent
        try checkCancellation()
        guard context.isCurrent(), nodeWorkspace === workspace else { return }
        let currentMonitor = windowRect?.center.monitorApproximation
        if let currentMonitor, let windowRect, workspace != currentMonitor.activeWorkspace {
            let windowTopLeftCorner = windowRect.topLeftCorner
            let xProportion = (windowTopLeftCorner.x - currentMonitor.visibleRect.topLeftX) / currentMonitor.visibleRect.width
            let yProportion = (windowTopLeftCorner.y - currentMonitor.visibleRect.topLeftY) / currentMonitor.visibleRect.height

            let workspaceRect = workspace.workspaceMonitor.visibleRect
            var newX = workspaceRect.topLeftX + xProportion * workspaceRect.width
            var newY = workspaceRect.topLeftY + yProportion * workspaceRect.height

            let windowWidth = windowRect.width
            let windowHeight = windowRect.height
            newX = newX.coerce(in: workspaceRect.minX ... max(workspaceRect.minX, workspaceRect.maxX - windowWidth))
            newY = newY.coerce(in: workspaceRect.minY ... max(workspaceRect.minY, workspaceRect.maxY - windowHeight))

            setAxFrame(CGPoint(x: newX, y: newY), nil)
        }
        if isFullscreen {
            layoutFullscreen(context)
            isFullscreen = false
        }
    }

    @MainActor
    fileprivate func layoutFullscreen(_ context: LayoutContext) {
        let monitorRect = noOuterGapsInFullscreen
            ? context.workspace.workspaceMonitor.visibleRect
            : context.workspace.workspaceMonitor.visibleRectPaddedByOuterGaps
        setAxFrame(monitorRect.topLeftCorner, CGSize(width: monitorRect.width, height: monitorRect.height))
    }
}

extension TilingContainer {
    @MainActor
    fileprivate func layoutTiles(_ point: CGPoint, width: CGFloat, height: CGFloat, virtual: Rect, _ context: LayoutContext) async throws {
        var point = point
        var virtualPoint = virtual.topLeftCorner

        guard let delta = ((orientation == .h ? width : height) - CGFloat(children.sumOfDouble { $0.getWeight(orientation) }))
            .div(children.count) else { return }

        let lastIndex = children.indices.last
        for (i, child) in children.enumerated() {
            child.setWeight(orientation, child.getWeight(orientation) + delta)
            let rawGap = context.resolvedGaps.inner.get(orientation).toDouble()
            // Gaps. Consider 4 cases:
            // 1. Multiple children. Layout first child
            // 2. Multiple children. Layout last child
            // 3. Multiple children. Layout child in the middle
            // 4. Single child   let rawGap = gaps.inner.get(orientation).toDouble()
            let gap = rawGap - (i == 0 ? rawGap / 2 : 0) - (i == lastIndex ? rawGap / 2 : 0)
            try await child.layoutRecursive(
                i == 0 ? point : point.addingOffset(orientation, rawGap / 2),
                width: orientation == .h ? child.hWeight - gap : width,
                height: orientation == .v ? child.vWeight - gap : height,
                virtual: Rect(
                    topLeftX: virtualPoint.x,
                    topLeftY: virtualPoint.y,
                    width: orientation == .h ? child.hWeight : width,
                    height: orientation == .v ? child.vWeight : height,
                ),
                context,
            )
            virtualPoint = orientation == .h ? virtualPoint.addingXOffset(child.hWeight) : virtualPoint.addingYOffset(child.vWeight)
            point = orientation == .h ? point.addingXOffset(child.hWeight) : point.addingYOffset(child.vWeight)
        }
    }

    @MainActor
    fileprivate func layoutTabGroup(_ point: CGPoint, width: CGFloat, height: CGFloat, virtual: Rect, _ context: LayoutContext) async throws {
        if usesWindowTabBehavior {
            let tabBarHeight = showsWindowTabs ? windowTabBarHeight : 0
            let shellHorizontalInset = showsWindowTabs ? windowTabGroupShellHorizontalInset() : 0
            let shellTopInset = showsWindowTabs ? windowTabGroupShellTopInset() : 0
            let shellBottomInset = showsWindowTabs ? windowTabGroupShellBottomInset() : 0
            let contentPoint = point + CGPoint(x: shellHorizontalInset, y: tabBarHeight + shellTopInset)
            let contentWidth = max(width - shellHorizontalInset * 2, 0)
            let contentHeight = max(height - tabBarHeight - shellTopInset - shellBottomInset, 0)
            let contentVirtual = Rect(
                topLeftX: virtual.topLeftX + shellHorizontalInset,
                topLeftY: virtual.topLeftY + tabBarHeight + shellTopInset,
                width: max(virtual.width - shellHorizontalInset * 2, 0),
                height: max(virtual.height - tabBarHeight - shellTopInset - shellBottomInset, 0),
            )
            guard let activeChild = mostRecentChild else { return }
            var tabContext = context
            tabContext.isCurrent = { context.isCurrent() && self.mostRecentChild === activeChild }

            // Switch tabs by placing the newly active child first, then parking the old visible tabs.
            try await activeChild.layoutRecursive(
                contentPoint,
                width: contentWidth,
                height: contentHeight,
                virtual: contentVirtual,
                tabContext,
            )
            var retainedTab: TreeNode?
            if showsWindowTabs, let owner = activeChild as? MacWindow, let windows = windowTabChromeWindows() {
                let frames = windowTabChromeWindowFrames(windows)
                let order = windowTabChromeWindowOrder(windows).values.first { $0.contains(Int(owner.windowId)) } ?? []
                let content = Rect(topLeftX: contentPoint.x, topLeftY: contentPoint.y, width: contentWidth, height: contentHeight)
                let ownerIndex = order.firstIndex(of: Int(owner.windowId))
                // An AX layout request can return before the compositor presents the new member.
                // Retain a still-covering outgoing member until the new owner covers it.
                let ownerIsOpaque = windows.first { ($0[kCGWindowNumber as String] as? UInt32) == owner.windowId }
                    .flatMap { $0[kCGWindowAlpha as String] as? Double }.map { $0 >= 0.999 } == true
                let ownerHasFrame = ownerIsOpaque && frames[owner.windowId].map { tabContentFramesMatch($0, content) } == true
                retainedTab = childrenByMostRecentUse.first { child in
                    guard let peer = child as? MacWindow, peer !== owner, !peer.isHiddenInCorner,
                          let peerFrame = frames[peer.windowId], tabContentFramesMatch(peerFrame, content) else { return false }
                    if !ownerHasFrame { return true }
                    guard let ownerIndex, let peerIndex = order.firstIndex(of: Int(peer.windowId)) else { return false }
                    return peerIndex < ownerIndex
                }
                // A native title-bar drag can move a free group before AX or layout runs.
                // Keep inactive native windows parked in that mode; only the host-owned close
                // backdrop can be withdrawn without waiting on another application's AX queue.
                if config.forceTiling, retainedTab == nil, ownerHasFrame, !isLeftMouseButtonDown,
                   getCurrentMouseManipulationKind() == .none,
                   let preferred = tabClosureSuccessor(of: owner, snapshot: captureRefreshSessionFocusSnapshot()) as? MacWindow,
                   preferred.parent === self, !isPreparingWindowTabSwitch(preferred),
                   let ownerIndex, let peerIndex = order.firstIndex(of: Int(preferred.windowId)), ownerIndex < peerIndex,
                   let peerFrame = frames[preferred.windowId],
                   !DoubleSidedWindowController.shared.isAnimating(in: self) || tabContentFramesMatch(peerFrame, content),
                   !tabStandbyHasInterposer(order[(ownerIndex + 1) ..< peerIndex], windows: windows,
                                           standby: preferred, standbyFrame: peerFrame,
                                           region: CGRect(origin: content.topLeftCorner, size: content.size),
                                           ignoring: Set([WindowTabHandoffBackdropController.shared.windowNumber(for: self)].compactMap { $0 })),
                   try await preferred.placeTabStandby(at: content, from: peerFrame, while: tabContext.isCurrent) {
                    preferred.lastAppliedLayoutPhysicalRect = nil
                    preferred.lastAppliedLayoutVirtualRect = nil
                    retainedTab = preferred
                }
            }
            for child in children where child != activeChild {
                if child === retainedTab || isPreparingWindowTabSwitch(child) { continue }
                try await child.hideTabbedWindows(tabContext)
            }
            return
        }

        guard let mruIndex: Int = mostRecentChild?.ownIndex else { return }
        for (index, child) in children.enumerated() {
            let padding = CGFloat(config.tabGroupPadding)
            let (lPadding, rPadding): (CGFloat, CGFloat) = switch index {
                case 0 where children.count == 1: (0, 0)
                case 0:                           (0, padding)
                case children.indices.last:       (padding, 0)
                case mruIndex - 1:                (0, 2 * padding)
                case mruIndex + 1:                (2 * padding, 0)
                default:                          (padding, padding)
            }
            switch orientation {
                case .h:
                    try await child.layoutRecursive(
                        point + CGPoint(x: lPadding, y: 0),
                        width: width - rPadding - lPadding,
                        height: height,
                        virtual: virtual,
                        context,
                    )
                case .v:
                    try await child.layoutRecursive(
                        point + CGPoint(x: 0, y: lPadding),
                        width: width,
                        height: height - lPadding - rPadding,
                        virtual: virtual,
                        context,
                    )
            }
        }
    }
}

func tabContentFramesMatch(_ first: Rect, _ second: Rect) -> Bool {
    abs(first.minX - second.minX) <= 1 && abs(first.minY - second.minY) <= 1 &&
        abs(first.width - second.width) <= 1 && abs(first.height - second.height) <= 1
}

extension TreeNode {
    @MainActor
    fileprivate func hideTabbedWindows(_ context: LayoutContext) async throws {
        guard context.isCurrent(), nodeWorkspace === context.workspace else { return }
        switch nodeCases {
            case .window(let window):
                window.lastAppliedLayoutPhysicalRect = nil
                window.lastAppliedLayoutVirtualRect = nil
                if let macWindow = window as? MacWindow {
                    try await macWindow.hideInCorner(.bottomRightCorner) {
                        context.isCurrent() && macWindow.nodeWorkspace === context.workspace
                    }
                }
            case .tilingContainer(let container):
                for child in container.children {
                    try await child.hideTabbedWindows(context)
                }
            case .workspace, .macosMinimizedWindowsContainer, .macosFullscreenWindowsContainer,
                 .macosPopupWindowsContainer, .macosHiddenAppsWindowsContainer:
                return
        }
    }

    @MainActor
    fileprivate func hideAllWindowsExcept(_ targetWindow: Window, _ context: LayoutContext) async throws {
        guard context.isCurrent(), nodeWorkspace === context.workspace else { return }
        switch nodeCases {
            case .window(let window):
                guard window != targetWindow else { return }
                window.lastAppliedLayoutPhysicalRect = nil
                window.lastAppliedLayoutVirtualRect = nil
                if let macWindow = window as? MacWindow {
                    try await macWindow.hideInCorner(.bottomRightCorner) {
                        context.isCurrent() && macWindow.nodeWorkspace === context.workspace
                    }
                }
            case .tilingContainer(let container):
                for child in container.children {
                    try await child.hideAllWindowsExcept(targetWindow, context)
                }
            case .workspace(let workspace):
                for child in workspace.children {
                    try await child.hideAllWindowsExcept(targetWindow, context)
                }
            case .macosMinimizedWindowsContainer, .macosFullscreenWindowsContainer,
                 .macosPopupWindowsContainer, .macosHiddenAppsWindowsContainer:
                return
        }
    }

    @MainActor
    fileprivate func hideAllWindowsExcept(_ targetNode: TreeNode, _ context: LayoutContext) async throws {
        guard context.isCurrent(), nodeWorkspace === context.workspace else { return }
        if self === targetNode { return }
        switch nodeCases {
            case .window(let window):
                window.lastAppliedLayoutPhysicalRect = nil
                window.lastAppliedLayoutVirtualRect = nil
                if let macWindow = window as? MacWindow {
                    try await macWindow.hideInCorner(.bottomRightCorner) {
                        context.isCurrent() && macWindow.nodeWorkspace === context.workspace
                    }
                }
            case .tilingContainer(let container):
                for child in container.children {
                    try await child.hideAllWindowsExcept(targetNode, context)
                }
            case .workspace(let workspace):
                for child in workspace.children {
                    try await child.hideAllWindowsExcept(targetNode, context)
                }
            case .macosMinimizedWindowsContainer, .macosFullscreenWindowsContainer,
                 .macosPopupWindowsContainer, .macosHiddenAppsWindowsContainer:
                return
        }
    }
}

// Capture visible tab geometry before visibility clears the previous parking state.
extension Workspace {
    @MainActor
    func captureFreeTabFrames() async throws -> [ObjectIdentifier: Rect] {
        guard !config.forceTiling, !explicitTilingRequested else { return [:] }
        var result: [ObjectIdentifier: Rect] = [:]
        for group in rootTilingContainer.allTabbedContainersRecursive {
            guard let visible = group.allLeafWindowsRecursive.first(where: { !$0.isHiddenInCorner }),
                  let rect = try await visible.getAxRect() else { continue }
            result[ObjectIdentifier(group)] = group.showsWindowTabs
                ? windowTabGroupFrameRect(forActiveWindowContentRect: rect) : rect
        }
        return result
    }
}
