import AppKit
import Common

/// One position in the visible workspace. A tab group occupies one position.
@MainActor
struct WindowShortcutPosition {
    let node: TreeNode
    let window: Window
    let frame: Rect
    private let stableID: UInt32

    private init(node: TreeNode, window: Window, frame: Rect) {
        self.node = node
        self.window = window
        self.frame = frame
        stableID = node.allLeafWindowsRecursive.map(\.windowId).min() ?? window.windowId
    }

    func contains(_ candidate: Window?) -> Bool {
        guard let candidate else { return false }
        return candidate === window || candidate.parents.contains { $0 === node }
    }

    func isAvailable(in workspace: Workspace) -> Bool {
        workspace.isVisible && node.nodeWorkspace === workspace && window.nodeWorkspace === workspace &&
            window.isAvailableForWindowShortcuts && ((node as? TilingContainer)?.tabActiveWindow ?? window) === window
    }

    static func ordered(in workspace: Workspace, includeFloating: Bool = true) async throws -> [Self] {
        guard workspace.isVisible else { return [] }
        let root = workspace.rootTilingContainer
        var nodes = cycleNodes(root)
        if includeFloating { nodes.append(contentsOf: workspace.floatingWindows) }

        var positions: [Self] = []
        for node in nodes {
            let tabGroup = node as? TilingContainer
            guard let window = node as? Window ?? tabGroup?.tabActiveWindow,
                  window.isAvailableForWindowShortcuts,
                  try await window.confirmNativeWindowShortcutAvailability() else { continue }
            let frame: Rect?
            if config.forceTiling, !window.isFloating, let applied = node.lastAppliedLayoutPhysicalRect {
                frame = applied
            } else if let content = try await window.getAxRect() {
                frame = tabGroup?.showsWindowTabs == true
                    ? windowTabGroupFrameRect(forActiveWindowContentRect: content) : content
            } else {
                frame = nil
            }
            if let frame, frame.width > 0, frame.height > 0 {
                positions.append(Self(node: node, window: window, frame: frame))
            }
        }
        try Task.checkCancellation()
        return orderedByPosition(positions.filter { $0.isAvailable(in: workspace) })
    }

    private static func cycleNodes(_ node: TreeNode) -> [TreeNode] {
        if node is Window || (node as? TilingContainer)?.isWindowTabGroup == true { return [node] }
        return node.children.flatMap { cycleNodes($0) }
    }

    /// Traverse successive rows from top to bottom, reversing each second row.
    /// A row uses its first member as its vertical anchor to avoid chaining staggered windows together.
    private static func orderedByPosition(_ positions: [Self]) -> [Self] {
        let topToBottom = positions.sorted {
            ($0.frame.center.y, $0.frame.center.x, $0.stableID) < ($1.frame.center.y, $1.frame.center.x, $1.stableID)
        }
        var rows: [[Self]] = []
        for position in topToBottom {
            if let anchor = rows.last?.first,
               position.frame.center.y - anchor.frame.center.y < min(position.frame.height, anchor.frame.height) / 2 {
                rows[rows.count - 1].append(position)
            } else {
                rows.append([position])
            }
        }
        return rows.enumerated().flatMap { index, row in
            row.sorted {
                let x0 = index.isMultiple(of: 2) ? $0.frame.center.x : -$0.frame.center.x
                let x1 = index.isMultiple(of: 2) ? $1.frame.center.x : -$1.frame.center.x
                return (x0, $0.frame.center.y, $0.stableID) < (x1, $1.frame.center.y, $1.stableID)
            }
        }
    }

    static func successor(of window: Window?, in positions: [Self]) -> Self? {
        guard let index = positions.firstIndex(where: { $0.contains(window) }) else { return positions.first }
        return positions[(index + 1) % positions.count]
    }

    func distanceTo(_ other: Self) -> (gap: CGFloat, center: CGFloat) {
        let horizontalGap = max(0, other.frame.minX - frame.maxX, frame.minX - other.frame.maxX)
        let verticalGap = max(0, other.frame.minY - frame.maxY, frame.minY - other.frame.maxY)
        return (hypot(horizontalGap, verticalGap),
                hypot(other.frame.center.x - frame.center.x, other.frame.center.y - frame.center.y))
    }

    func direction(to other: Self) -> CardinalDirection {
        let delta = other.frame.center - frame.center
        return abs(delta.x) >= abs(delta.y)
            ? (delta.x >= 0 ? .right : .left)
            : (delta.y >= 0 ? .down : .up)
    }

    func contentFrame(in slot: Rect) -> Rect? {
        guard (node as? TilingContainer)?.showsWindowTabs == true else { return slot }
        let horizontal = windowTabGroupShellHorizontalInset()
        let top = resolvedWindowTabBarHeight() + windowTabGroupShellTopInset()
        let bottom = windowTabGroupShellBottomInset()
        let content = slot.insetBy(left: horizontal, right: horizontal, top: top, bottom: bottom)
        return content.width > 0 && content.height > 0 ? content : nil
    }

    func applyFrame(_ content: Rect) {
        // The native writer enqueues a journaled mutation and cancels older writes for this window.
        // Only move the active tab. The normal layout pass follows it and keeps inactive tabs parked.
        window.setAxFrame(content.topLeftCorner, content.size)
    }
}

private extension Window {
    @MainActor
    func confirmNativeWindowShortcutAvailability() async throws -> Bool {
        if let fullscreen = lastKnownNativeFullscreen, let minimized = lastKnownNativeMinimized {
            return !fullscreen && !minimized
        }
        let observation = nativeStateObservationToken()
        let fullscreen = try await isMacosFullscreen
        let minimized = fullscreen ? false : try await isMacosMinimized
        guard nativeStateObservationToken() == observation else { return false }
        recordObservedNativeState(fullscreen: fullscreen, minimized: minimized, token: observation)
        return !fullscreen && !minimized
    }

    @MainActor
    var isAvailableForWindowShortcuts: Bool {
        participatesInWorkspaceFocus && !isHiddenInCorner &&
            lastKnownNativeMinimized != true && lastKnownNativeFullscreen != true &&
            (self as? MacWindow)?.macApp.nsApp.isHidden != true
    }
}
