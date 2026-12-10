import AppKit
import Common

extension WindowTabStripViewModel {
    func alignedForWindowTabChrome() -> WindowTabStripViewModel {
        WindowTabStripViewModel(
            id: id,
            workspaceName: workspaceName,
            frame: frame.alignedToBackingPixels(),
            groupFrame: groupFrame.alignedToBackingPixels(),
            activeWindowId: activeWindowId,
            activeWindowCornerRadius: activeWindowCornerRadius,
            tabs: tabs,
            occludingFloatingWindowFrames: occludingFloatingWindowFrames,
        )
    }
}

@MainActor
func setWindowTabChromePanelFrame(_ frame: CGRect, on panel: NSPanelHud) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    panel.setFrame(frame, display: true, animate: false)
    panel.contentView?.layoutSubtreeIfNeeded()
    CATransaction.commit()
}

func windowTabChromeWindows() -> [[String: Any]]? {
    CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
}

func windowTabChromeWindowFrames(_ windows: [[String: Any]]) -> [UInt32: Rect] {
    var frames: [UInt32: Rect] = [:]
    for info in windows {
        guard let id = info[kCGWindowNumber as String] as? UInt32,
              let bounds = info[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds)
        else { continue }
        frames[id] = Rect(topLeftX: frame.minX, topLeftY: frame.minY, width: frame.width, height: frame.height)
    }
    return frames
}

func windowTabChromeWindowOrder(_ windows: [[String: Any]]) -> [Int: [Int]] {
    var orderedWindowIdsByLevel: [Int: [Int]] = [:]
    for info in windows {
        guard let level = info[kCGWindowLayer as String] as? Int,
              let windowId = info[kCGWindowNumber as String] as? Int,
              (info[kCGWindowAlpha as String] as? Double ?? 1) > 0
        else { continue }
        orderedWindowIdsByLevel[level, default: []].append(windowId)
    }
    return orderedWindowIdsByLevel
}

@MainActor
func tabStandbyHasInterposer(
    _ intervening: ArraySlice<Int>, windows: [[String: Any]], standby: Window, standbyFrame: Rect,
    region: CGRect, ignoring ignoredWindowIds: Set<Int> = [],
) -> Bool {
    let backdrop = CGRect(origin: standbyFrame.topLeftCorner, size: standbyFrame.size)
    return windows.contains { info in
        guard let id = info[kCGWindowNumber as String] as? UInt32, intervening.contains(Int(id)),
              !ignoredWindowIds.contains(Int(id)), let rawFrame = info[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: rawFrame) else { return false }
        let isUnmanagedPeerSurface = (info[kCGWindowOwnerPID as String] as? Int32) == standby.app.pid && Window.get(byId: id) == nil
        return tabStandbyInterposerBlocks(frame: frame, standbyFrame: backdrop, region: region, isUnmanagedPeerSurface: isUnmanagedPeerSurface)
    }
}

func tabStandbyInterposerBlocks(frame: CGRect, standbyFrame: CGRect, region: CGRect, isUnmanagedPeerSurface: Bool) -> Bool {
    // WindowServer can list a native title-bar accessory as a separate surface immediately above
    // its window. A contained, same-process surface travels with the standby when it moves.
    frame.intersects(region) && !(isUnmanagedPeerSurface && standbyFrame.contains(frame))
}

func windowTabChromeIsAdjacent(panel: Int, owner: Int, order: NSWindow.OrderingMode, windows: [Int]) -> Bool {
    guard let ownerIndex = windows.firstIndex(of: owner) else { return false }
    let index = ownerIndex + (order == .above ? -1 : 1)
    return windows.indices.contains(index) && windows[index] == panel
}
