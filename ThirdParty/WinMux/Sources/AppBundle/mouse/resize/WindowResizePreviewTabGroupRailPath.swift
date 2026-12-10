import SwiftUI

func windowResizePreviewTabGroupRailPath(in bounds: CGRect, headerHeight: CGFloat) -> CGPath {
    let railBounds = CGRect(
        x: bounds.minX,
        y: bounds.minY,
        width: bounds.width,
        height: min(max(headerHeight, 0), bounds.height),
    )
    return RoundedRectangle(cornerRadius: windowTabStripCornerRadius, style: .continuous)
        .path(in: railBounds).cgPath
}
