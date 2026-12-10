import SwiftUI

enum WorkspaceSidebarDropTargetKind: Equatable {
    case workspace(String)
    case newWorkspace(projectId: WorkspaceProjectId, monitorScopeId: String)
    case monitor(String)
}

struct WorkspaceSidebarDropTarget {
    let kind: WorkspaceSidebarDropTargetKind
    let rect: Rect
}

struct WorkspaceSidebarDropTargetFrame: Equatable {
    let kind: WorkspaceSidebarDropTargetKind
    let frame: CGRect
}

struct WorkspaceSidebarDropTargetPreferenceKey: PreferenceKey {
    static let defaultValue: [WorkspaceSidebarDropTargetFrame] = []

    static func reduce(value: inout [WorkspaceSidebarDropTargetFrame], nextValue: () -> [WorkspaceSidebarDropTargetFrame]) {
        value.append(contentsOf: nextValue())
    }
}

@MainActor
func workspaceSidebarDropTarget(at mouseLocation: CGPoint, hitSlop: NSEdgeInsets = NSEdgeInsets()) -> WorkspaceSidebarDropTarget? {
    WorkspaceSidebarPanel.panel(containing: mouseLocation)
        .flatMap { $0.dropTarget(at: mouseLocation, hitSlop: hitSlop) }
}

extension WorkspaceSidebarPanel {
    func dropTarget(at mouseLocation: CGPoint, hitSlop: NSEdgeInsets) -> WorkspaceSidebarDropTarget? {
        guard let visibleScreenRect = visibleScreenRectNormalized() else { return nil }
        let screenPoint = CGPoint(x: mouseLocation.x, y: mainMonitor.height - mouseLocation.y)
        let contentPoint = hostingView.convert(convertPoint(fromScreen: screenPoint), from: nil)
        let visibleContentRect = hostingView.convert(convertFromScreen(visibleScreenRect.toAppKitScreenRect), from: nil)

        let target = dropTargetFrames.last { target in
            let frame = target.frame
            let contentRect = Rect(topLeftX: frame.minX, topLeftY: frame.minY, width: frame.width, height: frame.height)
            return visibleContentRect.contains(contentRect.center) && contentRect.expanded(
                left: hitSlop.left,
                right: hitSlop.right,
                top: hitSlop.top,
                bottom: hitSlop.bottom
            ).contains(contentPoint)
        }
        guard let target else { return nil }
        let windowRect = hostingView.convert(target.frame, to: nil)
        return WorkspaceSidebarDropTarget(kind: target.kind, rect: convertToScreen(windowRect).monitorFrameNormalized())
    }
}
