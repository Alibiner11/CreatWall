import AppKit
import ObjectiveC
import SwiftUI

/// Shared scroll chrome for the host and embedded window-management views.
public struct AppScrollView<Content: View>: View {
    private let axes: Axis.Set
    private let showsIndicators: Bool
    private let content: Content
    public init(_ axes: Axis.Set = .vertical, showsIndicators: Bool = true,
                @ViewBuilder content: () -> Content) {
        self.axes = axes
        self.showsIndicators = showsIndicators
        self.content = content()
    }
    public var body: some View {
        // SwiftUI's legacy indicator layout reserves content width independently
        // of NSScrollView.scrollerStyle. Native overlay chrome owns visibility.
        ScrollView(axes, showsIndicators: false) {
            content.background(ScrollChrome(indicatorAxes: showsIndicators ? axes : []).frame(width: 0, height: 0))
        }
    }
}

public struct AppTextEditor: View {
    @Binding private var text: String
    public init(text: Binding<String>) { _text = text }
    public var body: some View {
        TextEditor(text: $text).background(ScrollChrome().frame(width: 0, height: 0))
    }
}

public struct ScrollChrome: NSViewRepresentable {
    @MainActor private static var overlayObservationKey: UInt8 = 0
    private let indicatorAxes: Axis.Set?
    public init(indicatorAxes: Axis.Set? = nil) { self.indicatorAxes = indicatorAxes }
    @MainActor private final class OverlayPolicy {
        weak var scroll: NSScrollView?
        var axes: Axis.Set?
        var enforcing = false
        var observations: [NSKeyValueObservation] = []
        init(_ scroll: NSScrollView) {
            self.scroll = scroll
            observations = [
                scroll.observe(\.scrollerStyle) { [weak self] _, _ in MainActor.assumeIsolated { self?.enforce() } },
                scroll.observe(\.hasVerticalScroller) { [weak self] _, _ in MainActor.assumeIsolated { self?.enforce() } },
                scroll.observe(\.hasHorizontalScroller) { [weak self] _, _ in MainActor.assumeIsolated { self?.enforce() } }
            ]
        }
        func enforce() {
            guard !enforcing, let scroll else { return }
            enforcing = true
            defer { enforcing = false }
            if scroll.scrollerStyle != .overlay { scroll.scrollerStyle = .overlay }
            if let axes {
                if scroll.hasVerticalScroller != axes.contains(.vertical) { scroll.hasVerticalScroller = axes.contains(.vertical) }
                if scroll.hasHorizontalScroller != axes.contains(.horizontal) { scroll.hasHorizontalScroller = axes.contains(.horizontal) }
            }
        }
    }
    public final class Thumb: NSScroller {
        public override class var isCompatibleWithOverlayScrollers: Bool { true }
        public override var isOpaque: Bool { false }
        public override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {}
        public override func draw(_ dirtyRect: NSRect) { drawKnob() }
        public override func drawKnob() {
            let knob = rect(for: .knob)
            guard knob.width > 0, knob.height > 0 else { return }
            let vertical = bounds.height > bounds.width
            let thickness = min(CGFloat(5), vertical ? knob.width : knob.height)
            let onLeft = frame.midX < (enclosingScrollView?.bounds.midX ?? 0)
            let thumb = vertical
                ? NSRect(x: onLeft ? bounds.minX + 2 : bounds.maxX - thickness - 2, y: knob.minY + 1,
                         width: thickness, height: max(0, knob.height - 2))
                : NSRect(x: knob.minX + 1, y: isFlipped ? bounds.maxY - thickness - 2 : bounds.minY + 2,
                         width: max(0, knob.width - 2), height: thickness)
            NSColor(calibratedWhite: 0.5, alpha: 0.35).setFill()
            NSBezierPath(roundedRect: thumb, xRadius: thickness / 2, yRadius: thickness / 2).fill()
        }
    }
    public static func apply(to scroll: NSScrollView, indicatorAxes: Axis.Set? = nil) {
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.contentView.drawsBackground = false
        let policy: OverlayPolicy
        if let existing = objc_getAssociatedObject(scroll, &overlayObservationKey) as? OverlayPolicy { policy = existing }
        else {
            policy = OverlayPolicy(scroll)
            objc_setAssociatedObject(scroll, &overlayObservationKey, policy, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }
        if let indicatorAxes { policy.axes = indicatorAxes }
        policy.enforce()
        scroll.autohidesScrollers = true
        scroll.scrollerInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
        if let editor = scroll.documentView as? NSTextView, !editor.isRichText {
            // Keep text padding inside the document so the scroller stays at the container edge.
            editor.textContainerInset.width = 8
        }
        func thumb(replacing original: NSScroller) -> NSScroller {
            if original is Thumb { return original }
            let result = Thumb(frame: original.frame)
            result.controlSize = original.controlSize
            result.scrollerStyle = .overlay
            result.knobProportion = original.knobProportion
            result.doubleValue = original.doubleValue
            return result
        }
        if let original = scroll.verticalScroller, !(original is Thumb) {
            scroll.verticalScroller = thumb(replacing: original)
        }
        if let original = scroll.horizontalScroller, !(original is Thumb) {
            scroll.horizontalScroller = thumb(replacing: original)
        }
    }
    public final class Surface: NSView {
        var indicatorAxes: Axis.Set?
        private var scheduled = false
        public override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); refresh() }
        public override func viewDidMoveToSuperview() { super.viewDidMoveToSuperview(); refresh() }
        func refresh() {
            guard !scheduled else { return }
            scheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.scheduled = false
                if let scroll = self.enclosingScrollView { ScrollChrome.apply(to: scroll, indicatorAxes: self.indicatorAxes) }
                // TextEditor owns a sibling NSScrollView rather than enclosing this marker.
                @MainActor func scrolls(in view: NSView) -> [NSScrollView] {
                    if let scroll = view as? NSScrollView { return [scroll] }
                    return view.subviews.flatMap { scrolls(in: $0) }
                }
                var ancestor = self.superview
                while let view = ancestor {
                    let found = scrolls(in: view)
                    if !found.isEmpty { found.forEach { ScrollChrome.apply(to: $0) }; break }
                    ancestor = view.superview
                }
            }
        }
    }
    public func makeNSView(context: Context) -> Surface {
        let view = Surface(); view.indicatorAxes = indicatorAxes; return view
    }
    public func updateNSView(_ view: Surface, context: Context) { view.indicatorAxes = indicatorAxes; view.refresh() }
}
