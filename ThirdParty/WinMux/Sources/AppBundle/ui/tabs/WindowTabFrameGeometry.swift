import AppKit
import Common

@MainActor
func windowTabGroupFrameRect(forActiveWindowContentRect contentRect: Rect) -> Rect {
    let horizontalInset = windowTabGroupShellHorizontalInset()
    let topInset = resolvedWindowTabBarHeight() + windowTabGroupShellTopInset()
    let bottomInset = windowTabGroupShellBottomInset()
    return Rect(
        topLeftX: contentRect.topLeftX - horizontalInset,
        topLeftY: contentRect.topLeftY - topInset,
        width: max(contentRect.width + horizontalInset * 2, 0),
        height: max(contentRect.height + topInset + bottomInset, 0),
    )
}

@MainActor
func windowTabBarRect(forGroupFrameRect groupFrameRect: Rect) -> Rect {
    Rect(
        topLeftX: groupFrameRect.topLeftX,
        topLeftY: groupFrameRect.topLeftY,
        width: groupFrameRect.width,
        height: min(resolvedWindowTabBarHeight(), groupFrameRect.height),
    )
}

@MainActor
func windowTabContentRect(forGroupFrameRect groupFrameRect: Rect) -> Rect {
    let horizontalInset = windowTabGroupShellHorizontalInset()
    let topInset = windowTabBarRect(forGroupFrameRect: groupFrameRect).height + windowTabGroupShellTopInset()
    return Rect(
        topLeftX: groupFrameRect.minX + horizontalInset,
        topLeftY: groupFrameRect.minY + topInset,
        width: max(groupFrameRect.width - horizontalInset * 2, 0),
        height: max(groupFrameRect.height - topInset - windowTabGroupShellBottomInset(), 0),
    )
}

@MainActor
func windowTabContentMonitor(for content: Rect, preferred: Monitor?) -> Monitor? {
    var best: Monitor?
    var bestArea: CGFloat = 0
    for monitor in monitors {
        let overlap = monitor.rect.intersection(content)
        // Parking can leave a one-point sliver onscreen, including in the WindowServer list.
        guard overlap.width > 1, overlap.height > 1 else { continue }
        let area = overlap.area
        if area > bestArea || (area == bestArea &&
            monitor.monitorAppKitNsScreenScreensId == preferred?.monitorAppKitNsScreenScreensId) {
            best = monitor
            bestArea = area
        }
    }
    return best
}

@MainActor
func reservingWindowTabRailSpace(in content: Rect, visibleRect: Rect) -> Rect {
    let top = visibleRect.minY + resolvedWindowTabBarHeight() + windowTabGroupShellTopInset()
    guard content.minY <= top, visibleRect.maxY > top else { return content }
    return Rect(
        topLeftX: content.minX,
        topLeftY: top,
        width: content.width,
        height: min(content.height, visibleRect.maxY - top),
    )
}

@MainActor
func usableWindowTabRailFrame(_ rail: CGRect, above content: Rect, preferredMonitor: Monitor?) -> CGRect? {
    guard let monitor = windowTabContentMonitor(for: content, preferred: preferredMonitor) else { return nil }
    let usable = monitor.visibleRect.toAppKitScreenRect
    let face = content.toAppKitScreenRect
    let gap = rail.minY - face.maxY
    // The composited bounds of a native window can be slightly inset from its AX frame.
    // Require a positive gap even at that inset and reject a stale rail at a different height.
    let desiredGap = windowTabGroupShellTopInset()
    guard gap >= desiredGap - 1, gap <= desiredGap + 3,
          rail.minY >= usable.minY, rail.maxY <= usable.maxY,
          rail.maxX > face.minX, face.maxX > rail.minX
    else { return nil }
    let fitted = rail.intersection(usable)
    return fitted.width > 1 ? fitted : nil
}

extension Rect {
    var toAppKitScreenRect: CGRect {
        CGRect(
            x: minX,
            y: mainMonitor.height - topLeftY - height,
            width: width,
            height: height,
        )
    }
}
