import AppKit

extension TilingContainer {
    @MainActor
    var usesWindowTabBehavior: Bool {
        isWindowTabGroup && config.windowTabs.enabled
    }

    @MainActor
    var showsWindowTabs: Bool {
        usesWindowTabBehavior && !hasFullscreenTab
    }

    @MainActor
    var usesDoubleSidedWindows: Bool {
        usesWindowTabBehavior && ExperimentalUISettings().doubleSidedWindows &&
            children.count == 2 && children.allSatisfy { $0 is Window } && !hasFullscreenTab
    }

    @MainActor
    var windowTabBarHeight: CGFloat {
        showsWindowTabs ? min(resolvedWindowTabBarHeight(), windowTabBarReferenceRect?.height ?? 0) : 0
    }

    @MainActor
    var windowTabBarRect: Rect? {
        guard showsWindowTabs, let rect = windowTabBarReferenceRect else { return nil }
        return Rect(topLeftX: rect.topLeftX, topLeftY: rect.topLeftY, width: rect.width, height: windowTabBarHeight)
    }

    @MainActor
    var windowTabGroupFrameRect: Rect? {
        guard showsWindowTabs else { return nil }
        return windowTabBarReferenceRect
    }

    @MainActor
    var tabActiveWindow: Window? {
        mostRecentChild?.tabRepresentativeWindow ?? mostRecentWindowRecursive
    }

    @MainActor
    func tabClosureSuccessor(of owner: Window, snapshot: RefreshSessionFocusSnapshot) -> Window? {
        guard let workspace = nodeWorkspace else { return nil }
        if snapshot.focus.windowId != owner.windowId {
            return mostRecentWorkspaceFocusableWindowRecursive(excluding: owner)
        }
        let previous = snapshot.prevFocus?.liveOrNil
        let previousPrevious = snapshot.prevPrevFocus?.liveOrNil
        let candidate = focusAfterWindowClosure(
            closingWindow: owner,
            focusedWindowIdBeforeClosure: snapshot.focus.windowId,
            deadWindowWorkspace: workspace,
            currentFocus: workspace.toLiveFocus(excluding: owner),
            previousFocus: previous,
            previousPreviousFocus: previousPrevious,
            refreshSnapshotCloseFallback: snapshot.fallbackWhenFocusedWindowCloses?.liveOrNil,
            refreshSnapshotPreviousFocus: previous,
            refreshSnapshotPreviousPreviousFocus: previousPrevious,
            previousFocusedWorkspace: prevFocusedWorkspace,
            previousFocusedWorkspaceDate: prevFocusedWorkspaceDate,
        )?.windowOrNil
        return candidate?.parent === self ? candidate : nil
    }

    @MainActor
    var hasFullscreenTab: Bool {
        usesWindowTabBehavior && allLeafWindowsRecursive.contains(where: \.isFullscreen)
    }
}
