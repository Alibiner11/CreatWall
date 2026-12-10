import AppKit

@MainActor
final class WindowTabStripPanelController {
    static let shared = WindowTabStripPanelController()

    enum MouseInteractionChromeMode: Equatable {
        case frameOnly
        case hidden
    }

    var visualPanels: [ObjectIdentifier: WindowTabGroupVisualPanel] = [:]
    var stripPanels: [ObjectIdentifier: WindowTabStripPanel] = [:]
    var transientResizeTabGroupId: ObjectIdentifier? = nil
    var transientResizeTabGroupStrip: WindowTabStripViewModel? = nil
    private var movingTabGroupStrip: WindowTabStripViewModel?
    var mouseInteractionChromeMode: MouseInteractionChromeMode? = nil
    var hiddenPassiveTabGroupChromeIds: Set<ObjectIdentifier> = []
    private var presentedStrips: [ObjectIdentifier: WindowTabStripViewModel] = [:]

    private init() {}
}

extension WindowTabStripPanelController {
    func visualPanel(for id: ObjectIdentifier) -> WindowTabGroupVisualPanel {
        let panel = visualPanels[id] ?? WindowTabGroupVisualPanel(id: id)
        visualPanels[id] = panel
        return panel
    }

    func stripPanel(for id: ObjectIdentifier) -> WindowTabStripPanel {
        let panel = stripPanels[id] ?? WindowTabStripPanel(id: id)
        stripPanels[id] = panel
        return panel
    }

    func orderOutPanels(id: ObjectIdentifier) {
        orderOutIfVisible(visualPanels[id])
        orderOutIfVisible(stripPanels[id])
    }

    func removeStalePanels(activeIds: Set<ObjectIdentifier>) {
        removeStaleVisualPanels(activeIds: activeIds)
        removeStaleStripPanels(activeIds: activeIds)
        presentedStrips = presentedStrips.filter { activeIds.contains($0.key) }
    }

    func removeStaleVisualPanels(activeIds: Set<ObjectIdentifier>) {
        for staleId in visualPanels.keys where !activeIds.contains(staleId) {
            orderOutIfVisible(visualPanels[staleId])
            visualPanels.removeValue(forKey: staleId)
        }
    }

    func removeStaleStripPanels(activeIds: Set<ObjectIdentifier>) {
        for staleId in stripPanels.keys where !activeIds.contains(staleId) {
            orderOutIfVisible(stripPanels[staleId])
            stripPanels.removeValue(forKey: staleId)
        }
    }

    func orderOutIfVisible(_ panel: NSPanelHud?) {
        guard panel?.isVisible == true else { return }
        panel?.orderOut(nil)
    }

    private func traceChrome(_ strip: WindowTabStripViewModel, _ message: @autoclosure () -> String) {
        #if DEBUG
            guard let windowId = strip.activeWindowId, let window = Window.get(byId: windowId) else { return }
            debugTabHandoff(pid: window.app.pid, "rail owner=\(windowId) group=\(strip.id) \(message())")
        #endif
    }
}

extension WindowTabStripPanelController {
    func refresh() {
        let driver = WindowMouseInteractionDriver.shared
        if driver.tabGroupMove != nil {
            driver.validateTabGroupMove(generation: driver.interactionGeneration)
        }
        DoubleSidedWindowGesture.shared.sync()
        guard TrayMenuModel.shared.isEnabled, config.windowTabs.enabled else {
            hideAll()
            return
        }

        let strips = currentStrips
        let activeIds = Set(strips.map(\.id))
        let backdrops = WindowTabHandoffBackdropController.shared
        guard !strips.isEmpty || backdrops.hasEntries else {
            removeStalePanels(activeIds: activeIds)
            return
        }
        guard mouseInteractionChromeMode != .hidden, let windows = windowTabChromeWindows() else {
            refreshHiddenChrome(activeIds: activeIds)
            backdrops.discardAll()
            return
        }
        guard !nativeDesktopPresentationBlocksRefresh(windows: windows) else { return }
        let frames = windowTabChromeWindowFrames(windows)
        let usableStrips = fittedPresentations(strips, windows: windows, frames: frames)
        if mouseInteractionChromeMode == .frameOnly {
            refreshFrameOnlyChrome(strips: usableStrips, activeIds: activeIds)
        } else {
            refreshInteractiveChrome(strips: usableStrips, activeIds: activeIds)
        }
        refreshStacking(strips: usableStrips, windows: windows, ownerFrames: frames)
        if mouseInteractionChromeMode == nil {
            backdrops.refresh(logicalStrips: strips, presented: usableStrips, windows: windows)
        } else {
            backdrops.discardAll()
        }
    }

    private var currentStrips: [WindowTabStripViewModel] {
        windowTabStripsWithTransientResizeApplied(TrayMenuModel.shared.windowTabStrips).map { strip in
            if let movingTabGroupStrip, movingTabGroupStrip.id == strip.id,
               movingTabGroupStrip.activeWindowId == strip.activeWindowId {
                return strip.withFrames(frame: movingTabGroupStrip.frame, groupFrame: movingTabGroupStrip.groupFrame)
            }
            return strip
        }
    }

    func refreshStacking() {
        let strips = currentStrips
        guard !strips.isEmpty, mouseInteractionChromeMode != .hidden, let windows = windowTabChromeWindows() else { return }
        guard !nativeDesktopPresentationBlocksRefresh(windows: windows) else { return }
        let frames = windowTabChromeWindowFrames(windows)
        let presented = fittedPresentations(strips, windows: windows, frames: frames, shouldCommit: false)
        refreshStacking(strips: presented, windows: windows, ownerFrames: frames)
    }

    private func fittedPresentations(
        _ strips: [WindowTabStripViewModel], windows: [[String: Any]], frames: [UInt32: Rect], shouldCommit: Bool = true,
    ) -> [WindowTabStripViewModel] {
        let orders = windowTabChromeWindowOrder(windows)
        return strips.compactMap { strip in
            let previous = presentedStrips[strip.id]
            let previousOwner = previous?.activeWindowId
            if let owner = strip.activeWindowId, let ownerFrame = frames[owner],
               let order = orders.values.first(where: { $0.contains(Int(owner)) }),
               let fitted = fittedStrip(strip, above: ownerFrame) {
                let previousStillAbove = previousOwner.map { previousOwner in
                    order.prefix(while: { $0 != Int(owner) }).contains(Int(previousOwner))
                } == true
                if !previousStillAbove {
                    if shouldCommit { presentedStrips[strip.id] = fitted }
                    return fitted
                }
            }
            // The previous owner can still cover the slot after logical selection has changed.
            // Only re-anchor the already-visible rail when the replacement's native frame and
            // stacking are both available. A visibility/geometry notification will reconcile it.
            if let previous, let previousOwner, let frame = frames[previousOwner],
               let fitted = fittedStrip(previous, above: frame) {
                return fitted
            }
            traceChrome(strip, "orderOut invalidFit ownerFrame=\(String(describing: strip.activeWindowId.flatMap { frames[$0] })) railFrame=\(strip.frame)")
            orderOutPanels(id: strip.id)
            return nil
        }
    }

    private func refreshStacking(strips: [WindowTabStripViewModel], windows: [[String: Any]], ownerFrames: [UInt32: Rect]) {
        let backdrops = WindowTabHandoffBackdropController.shared.windowNumbers
        let windowsByLevel = windowTabChromeWindowOrder(windows).mapValues { $0.filter { !backdrops.contains($0) } }
        for strip in strips where !hiddenPassiveTabGroupChromeIds.contains(strip.id) {
            guard let activeId = strip.activeWindowId, let ownerFrame = ownerFrames[activeId],
                  let (level, windows) = windowsByLevel.first(where: { $0.value.contains(Int(activeId)) })
            else {
                traceChrome(strip, "orderOut missingLayer ownerFrame=\(String(describing: strip.activeWindowId.flatMap { ownerFrames[$0] }))")
                orderOutPanels(id: strip.id)
                continue
            }
            let ownerLevel = NSWindow.Level(rawValue: level)
            var visualAnchor = Int(activeId)
            var orderAfterInteractive = windows
            if mouseInteractionChromeMode == nil, let interactive = stripPanels[strip.id] {
                if hasUsableFrame(interactive, strip: strip, owner: ownerFrame) {
                    // The native window receives clicks during the interval before a cross-process
                    // move reaches us. Outside its bounds the detached strip remains clickable.
                    if orderBelow(interactive, anchor: Int(activeId), level: ownerLevel, windows: windows) {
                        traceChrome(strip, "orderedInteractive panel=\(interactive.windowNumber) ownerFrame=\(ownerFrame)")
                        orderAfterInteractive = []
                    }
                    visualAnchor = interactive.windowNumber
                } else {
                    traceChrome(strip, "orderOut interactiveFrame panel=\(interactive.windowNumber) panelFrame=\(interactive.frame) ownerFrame=\(ownerFrame)")
                    orderOutIfVisible(interactive)
                }
            }
            if let visual = visualPanels[strip.id] {
                if hasUsableFrame(visual, strip: strip, owner: ownerFrame) {
                    orderBelow(visual, anchor: visualAnchor, level: ownerLevel, windows: orderAfterInteractive)
                } else {
                    traceChrome(strip, "orderOut visualFrame panel=\(visual.windowNumber) panelFrame=\(visual.frame) ownerFrame=\(ownerFrame)")
                    orderOutIfVisible(visual)
                }
            }
        }
    }

    private func fittedStrip(_ strip: WindowTabStripViewModel, above owner: Rect) -> WindowTabStripViewModel? {
        let preferred = strip.activeWindowId.flatMap { Window.get(byId: $0)?.nodeWorkspace?.workspaceMonitor }
        guard let frame = usableWindowTabRailFrame(strip.frame, above: owner, preferredMonitor: preferred) else { return nil }
        return strip.withFrames(frame: frame, groupFrame: strip.groupFrame)
    }

    private func hasUsableFrame(_ panel: NSPanelHud, strip: WindowTabStripViewModel, owner: Rect) -> Bool {
        // Check the native result: AppKit may constrain a requested borderless frame too.
        let native = strip.withFrames(frame: panel.frame, groupFrame: strip.groupFrame)
        return fittedStrip(native, above: owner)?.frame == panel.frame
    }

    @discardableResult
    private func orderBelow(
        _ panel: NSPanelHud, anchor: Int, level: NSWindow.Level, windows: [Int],
    ) -> Bool {
        if panel.level != level {
            panel.level = level
        } else if panel.isVisible,
                  windowTabChromeIsAdjacent(panel: panel.windowNumber, owner: anchor, order: .below, windows: windows) {
            return false
        }
        panel.order(.below, relativeTo: anchor)
        return true
    }

    func windowTabStripsWithTransientResizeApplied(_ strips: [WindowTabStripViewModel]) -> [WindowTabStripViewModel] {
        guard let transientResizeTabGroupStrip else { return strips }
        return strips.map { strip in
            strip.id == transientResizeTabGroupStrip.id ? transientResizeTabGroupStrip : strip
        }
    }

    func refreshInteractiveChrome(strips: [WindowTabStripViewModel], activeIds: Set<ObjectIdentifier>) {
        for strip in strips {
            guard !hiddenPassiveTabGroupChromeIds.contains(strip.id) else {
                orderOutPanels(id: strip.id)
                continue
            }
            visualPanel(for: strip.id).update(with: strip)
            stripPanel(for: strip.id).update(with: strip)
        }
        removeStalePanels(activeIds: activeIds)
    }

    func refreshFrameOnlyChrome(strips: [WindowTabStripViewModel], activeIds: Set<ObjectIdentifier>) {
        for strip in strips {
            guard !hiddenPassiveTabGroupChromeIds.contains(strip.id) else {
                orderOutPanels(id: strip.id)
                continue
            }
            visualPanel(for: strip.id).update(with: strip)
            orderOutIfVisible(stripPanels[strip.id])
        }
        removeStalePanels(activeIds: activeIds)
    }
}

extension WindowTabStripPanelController {
    func updateMovingTabGroupChrome(window: Window, activeWindowRect: Rect) {
        guard let moved = resizingTabGroupStrip(window: window, activeWindowRect: activeWindowRect),
              moved != movingTabGroupStrip
        else { return }
        movingTabGroupStrip = moved
        guard mouseInteractionChromeMode == nil, !hiddenPassiveTabGroupChromeIds.contains(moved.id) else { return }
        guard let fitted = fittedStrip(moved, above: activeWindowRect) else {
            orderOutPanels(id: moved.id)
            return
        }
        let visual = visualPanel(for: fitted.id)
        let interactive = stripPanel(for: fitted.id)
        // Native title drags only change position; leave both hosting views and their order alone.
        if fitted.occludingFloatingWindowFrames.isEmpty,
           visual.currentPanelFrame?.size == fitted.frame.size,
           interactive.currentPanelFrame?.size == fitted.frame.size {
            visual.currentPanelFrame = fitted.frame
            interactive.currentPanelFrame = fitted.frame
            visual.setFrameOrigin(fitted.frame.origin)
            interactive.setFrameOrigin(fitted.frame.origin)
        } else {
            visual.update(with: fitted)
            interactive.update(with: fitted)
        }
        if !hasUsableFrame(visual, strip: fitted, owner: activeWindowRect) ||
            !hasUsableFrame(interactive, strip: fitted, owner: activeWindowRect) {
            orderOutPanels(id: fitted.id)
        } else if !visual.isVisible || !interactive.isVisible {
            refreshStacking()
        }
    }

    func clearMovingTabGroupChrome() {
        movingTabGroupStrip = nil
    }

    @discardableResult
    func updateResizingTabGroupChrome(window: Window, activeWindowRect: Rect) -> Bool {
        guard let transientStrip = resizingTabGroupStrip(window: window, activeWindowRect: activeWindowRect) else {
            transientResizeTabGroupId = nil
            transientResizeTabGroupStrip = nil
            return false
        }

        transientResizeTabGroupId = transientStrip.id
        transientResizeTabGroupStrip = transientStrip
        guard !hiddenPassiveTabGroupChromeIds.contains(transientStrip.id),
              let fitted = fittedStrip(transientStrip, above: activeWindowRect)
        else {
            orderOutPanels(id: transientStrip.id)
            return true
        }
        visualPanel(for: fitted.id).update(with: fitted)
        updateInteractivePanelForResizingStrip(fitted)
        refreshStacking()
        return true
    }

    func clearTransientResizeChrome() {
        guard transientResizeTabGroupId != nil || transientResizeTabGroupStrip != nil else { return }
        transientResizeTabGroupId = nil
        transientResizeTabGroupStrip = nil
    }

    func updateInteractivePanelForResizingStrip(_ strip: WindowTabStripViewModel) {
        if mouseInteractionChromeMode != nil {
            orderOutIfVisible(stripPanels[strip.id])
        } else {
            stripPanel(for: strip.id).update(with: strip)
        }
    }

    func resizingTabGroupStrip(window: Window, activeWindowRect: Rect) -> WindowTabStripViewModel? {
        guard TrayMenuModel.shared.isEnabled,
              config.windowTabs.enabled,
              let tabGroup = window.nearestWindowTabGroup,
              tabGroup.showsWindowTabs,
              tabGroup.tabActiveWindow == window
        else { return nil }
        let id = ObjectIdentifier(tabGroup)
        guard let baseStrip = TrayMenuModel.shared.windowTabStrips.first(where: {
            $0.id == id && $0.activeWindowId == window.windowId
        }) else { return nil }
        return resizingTabGroupStrip(baseStrip: baseStrip, activeWindowRect: activeWindowRect)
    }

    func resizingTabGroupStrip(baseStrip: WindowTabStripViewModel, activeWindowRect: Rect) -> WindowTabStripViewModel {
        let groupFrameRect = windowTabGroupFrameRect(forActiveWindowContentRect: activeWindowRect)
        let groupFrame = groupFrameRect.toAppKitScreenRect.alignedToBackingPixels()
        return WindowTabStripViewModel(
            id: baseStrip.id,
            workspaceName: baseStrip.workspaceName,
            frame: windowTabBarFrame(fromGroupFrame: groupFrame),
            groupFrame: groupFrame,
            activeWindowId: baseStrip.activeWindowId,
            activeWindowCornerRadius: baseStrip.activeWindowCornerRadius,
            tabs: baseStrip.tabs,
            occludingFloatingWindowFrames: baseStrip.occludingFloatingWindowFrames,
        )
    }
}

extension WindowTabStripPanelController {
    func hideChromeDuringMouseInteraction(showFrameOnly: Bool = true) {
        guard TrayMenuModel.shared.isEnabled, config.windowTabs.enabled else { return }
        let nextMode: MouseInteractionChromeMode = showFrameOnly ? .frameOnly : .hidden
        guard mouseInteractionChromeMode != nextMode || transientResizeTabGroupId != nil else { return }
        mouseInteractionChromeMode = nextMode
        transientResizeTabGroupId = nil
        transientResizeTabGroupStrip = nil
        refresh()
    }

    func showChromeDuringMouseInteraction() {
        guard mouseInteractionChromeMode != nil || !hiddenPassiveTabGroupChromeIds.isEmpty else { return }
        mouseInteractionChromeMode = nil
        hiddenPassiveTabGroupChromeIds.removeAll()
        refresh()
    }

    func refreshHiddenChrome(activeIds: Set<ObjectIdentifier>) {
        for id in Array(visualPanels.keys) {
            orderOutIfVisible(visualPanels[id])
            if !activeIds.contains(id) {
                visualPanels.removeValue(forKey: id)
            }
        }
        for id in Array(stripPanels.keys) {
            orderOutIfVisible(stripPanels[id])
            if !activeIds.contains(id) {
                stripPanels.removeValue(forKey: id)
            }
        }
    }

    @discardableResult
    func clearMouseInteractionChromeSuppressionIfInactive() -> Bool {
        guard currentlyManipulatedWithMouseWindowId == nil,
              mouseInteractionChromeMode != nil
        else { return false }
        mouseInteractionChromeMode = nil
        return true
    }
}

extension WindowTabStripPanelController {
    func setHiddenPassiveTabGroupChrome(_ ids: Set<ObjectIdentifier>) {
        guard hiddenPassiveTabGroupChromeIds != ids else { return }
        hiddenPassiveTabGroupChromeIds = ids
        refresh()
    }

    func clearHiddenPassiveTabGroupChrome() {
        guard !hiddenPassiveTabGroupChromeIds.isEmpty else { return }
        hiddenPassiveTabGroupChromeIds.removeAll()
        refresh()
    }

    func hideAll() {
        movingTabGroupStrip = nil
        WindowTabHandoffBackdropController.shared.discardAll()
        presentedStrips.removeAll()
        transientResizeTabGroupId = nil
        transientResizeTabGroupStrip = nil
        mouseInteractionChromeMode = nil
        hiddenPassiveTabGroupChromeIds.removeAll()
        for panel in visualPanels.values {
            panel.orderOut(nil)
        }
        for panel in stripPanels.values {
            panel.orderOut(nil)
        }
        visualPanels.removeAll()
        stripPanels.removeAll()
    }

    func setIgnoresMouseEvents(_ ignoresMouseEvents: Bool) {
        for panel in stripPanels.values {
            panel.setExternalIgnoresMouseEvents(ignoresMouseEvents)
        }
    }
}
