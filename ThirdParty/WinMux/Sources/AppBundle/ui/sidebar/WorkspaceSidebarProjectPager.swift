import AppKit
import Common
import SwiftUI

struct WorkspaceSidebarProjectPager: View {
    let projects: [WorkspaceSidebarProjectViewModel]
    let selectedProjectId: WorkspaceProjectId
    let expansionProgress: CGFloat
    let layout: WorkspaceSidebarConfiguration
    var expandedSectionWidth: CGFloat? = nil
    var menuOwnerID = UUID()
    @Binding var isProjectMenuOpen: Bool
    @Binding var renamingProjectId: WorkspaceProjectId?
    @Binding var renamingProjectText: String
    let onSelectProject: (WorkspaceProjectId) -> Void
    let onCreateProject: () -> Void
    let onBeginRenameProject: (WorkspaceSidebarProjectViewModel) -> Void
    let onCommitRenameProject: @MainActor @Sendable () -> Void
    let onCancelRenameProject: @MainActor @Sendable () -> Void
    let onSetProjectColor: (WorkspaceSidebarProjectViewModel, String?) -> Void
    let onDeleteProject: (WorkspaceSidebarProjectViewModel) -> Void

    @State var isHovered = false
    @State var hoveredProjectDotId: WorkspaceProjectId? = nil
    @State var projectTrackScrollTargetId: WorkspaceProjectId? = nil
    @State var projectTrackContentMinX: CGFloat = 0
    @State var projectTrackContentWidth: CGFloat = 0
    @State var projectTrackViewportWidth: CGFloat = 0

    var sectionWidth: CGFloat {
        isCompact ? workspaceSidebarSectionWidth(expansionProgress, layout: layout)
            : expandedSectionWidth ?? workspaceSidebarSectionWidth(expansionProgress, layout: layout)
    }
    var isCompact: Bool { expansionProgress < workspaceSidebarRowsRevealProgress }
    var currentIndex: Int? {
        projects.firstIndex { $0.id == selectedProjectId }
            ?? projects.indices.first
    }
    var selectedProject: WorkspaceSidebarProjectViewModel? {
        if let renamingProjectId,
           let renamingProject = projects.first(where: { $0.id == renamingProjectId })
        {
            return renamingProject
        }
        return projects.first { $0.id == selectedProjectId }
            ?? projects.first
    }
    var showsProjectIndicator: Bool { projects.count > 1 }
    var expandedProjectControlsHeight: CGFloat {
        workspaceSidebarPagerHeight
    }
    var pagerHeight: CGFloat {
        if isCompact, !showsProjectIndicator {
            return 0
        }
        return isCompact ? compactProjectControlsHeight : expandedProjectControlsHeight
    }
    var footerSpacing: CGFloat { isCompact ? 2 : 8 }
    var projectCreateButtonWidth: CGFloat {
        let width = (WM("New Project") as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11.5)]).width
        return max(96, min(ceil(width) + 44, workspaceSidebarSectionWidth(expansionProgress, layout: layout) * 0.65))
    }
    var projectPopupWidth: CGFloat {
        let names = projects.map(\.displayName) + [WM("Project")]
        let maxTextWidth = names.map {
            ($0 as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium)]).width
        }.max() ?? 0
        return min(sectionWidth, max(ceil(maxTextWidth) + 50, projectMenuWidth))
    }
    var projectMenuWidth: CGFloat {
        max(workspaceSidebarSectionWidth(expansionProgress, layout: layout) - projectCreateButtonWidth - 8, 44)
    }
    var projectTrackWidth: CGFloat {
        if isCompact {
            return max(sectionWidth - 4, 12)
        }
        return max(sectionWidth - 64, 24)
    }
    var compactProjectControlsHeight: CGFloat {
        let contentHeight = CGFloat(projects.count) * workspaceSidebarProjectDotFrameHeight
        let maxVisibleHeight = workspaceSidebarProjectDotFrameHeight * 5
        return min(max(contentHeight, workspaceSidebarPagerHeight), maxVisibleHeight)
    }

    var body: some View {
        if !projects.isEmpty, !isCompact || showsProjectIndicator {
            pagerContent
                .frame(width: sectionWidth, height: pagerHeight, alignment: .bottom)
                .onHover { hovering in
                    isHovered = hovering
                }
                .animation(.interactiveSpring(response: 0.24, dampingFraction: 0.86), value: isHovered)
                .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .bottom)))
                .zIndex(isProjectMenuOpen ? 20 : 0)
        }
    }

    var pagerContent: some View {
        Group {
            if isCompact {
                compactProjectIndicator
            } else {
                projectControls
                .overlay(alignment: .bottomLeading) { projectPopup }
                .frame(width: sectionWidth, height: pagerHeight, alignment: .bottomTrailing)
                .transaction { $0.animation = nil }
            }
        }
        .padding(.horizontal, isCompact ? 2 : 0)
        .frame(width: sectionWidth, height: pagerHeight, alignment: .bottom)
        .contextMenu {
            Button(WM("New Project")) {
                onCreateProject()
            }
        }
        .transaction { $0.animation = nil }
    }
}
