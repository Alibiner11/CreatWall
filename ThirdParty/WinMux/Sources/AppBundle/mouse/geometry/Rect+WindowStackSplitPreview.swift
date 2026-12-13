import AppKit
import Common

extension Rect {
    func stackSplitPreviewRect(position: WindowStackSplitPosition) -> Rect? {
        let rawRect = stackSplitPlacementRect(position: position)
        let previewRect = stackSplitInsetPreviewRect(rawRect, position: position)
        guard previewRect.width > 0, previewRect.height > 0 else { return nil }
        return previewRect
    }

    func stackSplitPlacementRect(position: WindowStackSplitPosition) -> Rect {
        splitFrames(position: position).source
    }

    func splitFrames(position: WindowStackSplitPosition) -> (source: Rect, remaining: Rect) {
        // Use one cut for both windows, including on odd-sized and offset displays.
        let horizontal = position.orientation == .h
        let length = horizontal ? width : height
        let cut = (length / 2).rounded(.down)
        let first: Rect
        let second: Rect
        if horizontal {
            first = Rect(topLeftX: minX, topLeftY: minY, width: cut, height: height)
            second = Rect(topLeftX: minX + cut, topLeftY: minY, width: width - cut, height: height)
        } else {
            first = Rect(topLeftX: minX, topLeftY: minY, width: width, height: cut)
            second = Rect(topLeftX: minX, topLeftY: minY + cut, width: width, height: height - cut)
        }
        return position.isPositive ? (second, first) : (first, second)
    }

    private func stackSplitInsetPreviewRect(_ rawRect: Rect, position: WindowStackSplitPosition) -> Rect {
        switch position {
            case .left:
                rawRect.insetBy(left: windowDropPreviewInset, right: 0, top: windowDropPreviewInset, bottom: windowDropPreviewInset)
            case .right:
                rawRect.insetBy(left: 0, right: windowDropPreviewInset, top: windowDropPreviewInset, bottom: windowDropPreviewInset)
            case .above:
                rawRect.insetBy(left: windowDropPreviewInset, right: windowDropPreviewInset, top: windowDropPreviewInset, bottom: 0)
            case .below:
                rawRect.insetBy(left: windowDropPreviewInset, right: windowDropPreviewInset, top: 0, bottom: windowDropPreviewInset)
        }
    }
}
