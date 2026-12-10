import AppKit
import Common
import SwiftUI

struct WorkspaceSidebarProjectSwipeScrollCapture: NSViewRepresentable {
    let isEnabled: Bool
    let onChanged: (CGFloat, CGFloat) -> Void
    let onEnded: (CGFloat, CGFloat) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.view = view
        context.coordinator.isEnabled = isEnabled
        context.coordinator.onChanged = onChanged
        context.coordinator.onEnded = onEnded
        if isEnabled {
            context.coordinator.installMonitor()
        } else {
            context.coordinator.removeMonitor()
        }
    }

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        coordinator.removeMonitor()
    }

    @MainActor
    final class Coordinator {
        weak var view: NSView?
        var isEnabled = false
        var onChanged: ((CGFloat, CGFloat) -> Void)?
        var onEnded: ((CGFloat, CGFloat) -> Void)?
        var monitor: Any?
        var horizontalTranslation: CGFloat = 0
        var verticalTranslation: CGFloat = 0
        var hasLockedHorizontalIntent = false
        var endWorkItem: DispatchWorkItem?

        func installMonitor() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .leftMouseDown]) { [weak self] event in
                guard let self else { return event }
                if event.type == .leftMouseDown {
                    self.dismissProjectMenusForWorkspaceClick(event)
                    return event
                }
                return self.handle(event)
            }
        }

        func dismissProjectMenusForWorkspaceClick(_ event: NSEvent) {
            guard isEnabled, let view, let window = view.window, event.window === window,
                  view.bounds.contains(view.convert(event.locationInWindow, from: nil)),
                  let content = window.contentView
            else { return }
            let point = content.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
            let hit = content.hitTest(point)
            // Workspace scroll views consume empty-area clicks before SwiftUI tap
            // gestures. A scrollable project menu must keep its row click intact.
            guard let scroll = (hit as? NSScrollView) ?? hit?.enclosingScrollView,
                  scroll.identifier != workspaceSidebarProjectPopupScrollIdentifier else { return }
            NotificationCenter.default.post(name: workspaceSidebarDismissProjectMenusNotification, object: nil)
        }

        func removeMonitor() {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
            resetAccumulatedScroll()
        }

        func resetAccumulatedScroll() {
            endWorkItem?.cancel()
            endWorkItem = nil
            horizontalTranslation = 0
            verticalTranslation = 0
            hasLockedHorizontalIntent = false
        }

        func handle(_ event: NSEvent) -> NSEvent? {
            guard isEnabled,
                  !isWorkspaceSidebarDragInProgress(),
                  event.hasPreciseScrollingDeltas,
                  event.momentumPhase.isEmpty,
                  let view,
                  let window = view.window,
                  event.window === window
            else {
                resetIfNeededForExternalEvent(event)
                return event
            }
            if let content = window.contentView {
                let point = content.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
                let hit = content.hitTest(point)
                let scroll = (hit as? NSScrollView) ?? hit?.enclosingScrollView
                if scroll?.identifier == workspaceSidebarProjectPopupScrollIdentifier {
                    resetAccumulatedScroll()
                    return event
                }
            }
            let point = view.convert(event.locationInWindow, from: nil)
            guard view.bounds.contains(point) else {
                resetIfNeededForExternalEvent(event)
                return event
            }
            if event.phase.contains(.began) || event.phase.contains(.mayBegin) {
                resetAccumulatedScroll()
            }
            horizontalTranslation = workspaceSidebarProjectSwipeTranslationAfterScroll(
                currentTranslation: horizontalTranslation,
                scrollingDeltaX: event.scrollingDeltaX,
            )
            verticalTranslation += event.scrollingDeltaY

            if !hasLockedHorizontalIntent {
                guard workspaceSidebarProjectSwipeDirection(
                    horizontalTranslation: horizontalTranslation,
                    verticalTranslation: verticalTranslation,
                ) != nil else {
                    if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
                        resetAccumulatedScroll()
                    }
                    return event
                }
                hasLockedHorizontalIntent = true
            }

            onChanged?(horizontalTranslation, verticalTranslation)
            if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
                finishLockedSwipe()
            } else {
                scheduleEndTimer()
            }
            return nil
        }

        func resetIfNeededForExternalEvent(_ event: NSEvent) {
            guard hasLockedHorizontalIntent,
                  event.phase.contains(.ended) || event.phase.contains(.cancelled)
            else {
                return
            }
            finishLockedSwipe()
        }

        func scheduleEndTimer() {
            endWorkItem?.cancel()
            let workItem = DispatchWorkItem { [weak self] in
                self?.finishLockedSwipe()
            }
            endWorkItem = workItem
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: workItem)
        }

        func finishLockedSwipe() {
            guard hasLockedHorizontalIntent else {
                resetAccumulatedScroll()
                return
            }
            let finalHorizontalTranslation = horizontalTranslation
            let finalVerticalTranslation = verticalTranslation
            resetAccumulatedScroll()
            onEnded?(finalHorizontalTranslation, finalVerticalTranslation)
        }
    }
}
