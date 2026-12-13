import CoreGraphics

struct WindowDropIntentResolution {
    let intent: WindowDropIntent
    let targetFrame: Rect
    let targetCornerRadius: CGFloat?
    let selected: WindowIntentZone
    let zones: [WindowIntentZone]
}

struct WindowDropIntentResolver {
    var includesTabZone = true

    func resolve(
        sourceWindowId: UInt32,
        targetWindowId: UInt32,
        pointer: CGPoint,
        targetFrame: Rect,
        targetCornerRadius: CGFloat? = nil,
    ) -> WindowDropIntentResolution? {
        guard sourceWindowId != targetWindowId, targetFrame.contains(pointer) else { return nil }
        let zones = WindowIntentZoneBuilder.zones(in: targetFrame, includesTabZone: includesTabZone)
        guard let selected = zones.last(where: { $0.frame.contains(pointer) }) else { return nil }
        return WindowDropIntentResolution(
            intent: WindowDropIntent(
                sourceWindowId: sourceWindowId,
                targetWindowId: targetWindowId,
                zone: selected.zone,
            ),
            targetFrame: targetFrame,
            targetCornerRadius: targetCornerRadius,
            selected: selected,
            zones: zones,
        )
    }
}
