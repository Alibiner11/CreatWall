import AppKit
import Common

struct JoinWithCommand: Command {
    let args: JoinWithCmdArgs
    /*conforms*/ let shouldResetClosedWindowsCache = true

    func run(_ env: CmdEnv, _ io: CmdIo) async throws -> Bool {
        guard let target = args.resolveTargetOrReportError(env, io) else { return false }
        guard let currentWindow = target.windowOrNil else {
            return io.err(noWindowIsFocused)
        }
        guard let direction = args.direction.val else {
            return try await joinAutomatically(currentWindow, in: target.workspace, io)
        }
        guard let (parent, ownIndex) = currentWindow.closestParent(hasChildrenInDirection: direction, withLayout: nil) else {
            return io.err("No windows in the specified direction")
        }
        let joinWithTarget = parent.children[ownIndex + direction.focusOffset]
        joinNodes(currentWindow, with: joinWithTarget, in: parent, sourceFirst: direction.isPositive)
        return true
    }
}

@MainActor
private func joinNodes(_ source: TreeNode, with target: TreeNode, in parent: TilingContainer, sourceFirst: Bool) {
    let prevBinding = target.unbindFromParent()
    let newParent = TilingContainer(
        parent: parent,
        adaptiveWeight: prevBinding.adaptiveWeight,
        parent.orientation.opposite,
        .tiles,
        index: prevBinding.index,
    )
    source.unbindFromParent()

    target.bind(to: newParent, adaptiveWeight: WEIGHT_AUTO, index: 0)
    source.bind(to: newParent, adaptiveWeight: WEIGHT_AUTO, index: sourceFirst ? 0 : INDEX_BIND_LAST)
}

@MainActor
private func joinAutomatically(_ current: Window, in workspace: Workspace, _ io: CmdIo) async throws -> Bool {
    let positions = try await WindowShortcutPosition.ordered(in: workspace)
    guard let sourceIndex = positions.firstIndex(where: { $0.contains(current) }), positions.count > 1 else {
        return io.err("No other visible window in the workspace")
    }
    let source = positions[sourceIndex]
    // Equal neighbors prefer the first one ahead of the source in the same cycle used to focus and move.
    let candidates = positions[(sourceIndex + 1)...] + positions[..<sourceIndex]
    guard let destination = candidates.min(by: { source.distanceTo($0) < source.distanceTo($1) }) else { return false }

    let direction = source.direction(to: destination)
    let parent = destination.node.parent as? TilingContainer
    let root = workspace.rootTilingContainer
    let targetOrientation = parent?.orientation ?? (root.isEffectivelyEmpty || root.isWindowTabGroup
        ? direction.orientation : root.orientation)

    var frames: (Rect, Rect)?
    if !config.forceTiling {
        let first: WindowStackSplitPosition = targetOrientation == .h ? .above : .left
        let second: WindowStackSplitPosition = targetOrientation == .h ? .below : .right
        guard let sourceFrame = source.contentFrame(in: destination.frame.stackSplitPlacementRect(position: direction.isPositive ? first : second)),
              let destinationFrame = destination.contentFrame(in: destination.frame.stackSplitPlacementRect(position: direction.isPositive ? second : first))
        else { return io.err("The destination position is too small for the shared split") }
        frames = (sourceFrame, destinationFrame)
    }

    let splitParent: TilingContainer
    if let parent {
        splitParent = parent
    } else if root.isWindowTabGroup {
        // Keep the existing root group as a single child before making a shared split.
        let binding = root.unbindFromParent()
        splitParent = TilingContainer(parent: workspace, adaptiveWeight: binding.adaptiveWeight,
                                      targetOrientation, .tiles, index: binding.index)
        root.bind(to: splitParent, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        if destination.node !== root {
            destination.node.bind(to: splitParent, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        }
    } else {
        splitParent = root
        if root.isEffectivelyEmpty { root.changeOrientation(targetOrientation) }
        destination.node.bind(to: root, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
    }

    joinNodes(source.node, with: destination.node, in: splitParent, sourceFirst: direction.isPositive)
    if let (sourceFrame, destinationFrame) = frames {
        source.applyFrame(sourceFrame)
        destination.applyFrame(destinationFrame)
    }
    current.markAsMostRecentChild()
    return true
}
