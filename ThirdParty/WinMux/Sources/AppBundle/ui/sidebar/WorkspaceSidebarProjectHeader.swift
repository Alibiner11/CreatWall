import AppKit
import Common
import SwiftUI

/// The footer selects the active project; this header only controls parallel browsing.
struct WorkspaceSidebarProjectHeader: View {
    let projects: [WorkspaceSidebarProjectViewModel]
    let activeProjectId: WorkspaceProjectId
    let expansionProgress: CGFloat
    let sectionWidth: CGFloat
    var browsedProjectId: WorkspaceProjectId? = nil
    var onBrowseProject: (WorkspaceProjectId?) -> Void = { _ in }
    @State private var isBrowseMenuOpen = false
    @State private var menuOwnerID = UUID()

    private var columnWidth: CGFloat {
        browsedProjectId == nil ? sectionWidth : (sectionWidth - workspaceSidebarSplitPaneGap) / 2
    }
    private var browseMenuWidth: CGFloat { min(142, columnWidth * 0.58) }
    private var popupWidth: CGFloat {
        let width = projects.map {
            ($0.displayName as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium)]).width
        }.max() ?? 0
        return min(columnWidth, max(browseMenuWidth, ceil(width) + 50))
    }

    var body: some View {
        HStack(spacing: workspaceSidebarSplitPaneGap) {
            HStack(spacing: 8) {
                projectTitle(activeProjectId, identifier: "sidebar.currentProject")
                Spacer(minLength: 0)
                if projects.count > 1 {
                    browseButton
                        .overlay(alignment: .topTrailing) {
                            if isBrowseMenuOpen {
                                WorkspaceSidebarProjectPopup(
                                    projects: projects,
                                    selectedProjectId: browsedProjectId ?? activeProjectId,
                                    onSelect: { projectId in
                                        guard projectId != activeProjectId else { return }
                                        onBrowseProject(projectId)
                                        isBrowseMenuOpen = false
                                    },
                                    onCreate: {}, onRename: { _ in }, onSetColor: { _, _ in }, onDelete: { _ in },
                                    showsCreateAction: false, allowsContextMenu: false,
                                    menuWidth: popupWidth, disabledProjectIds: [activeProjectId]
                                )
                                .offset(y: workspaceSidebarDropdownHeight + workspaceSidebarSectionGap)
                            }
                        }
                }
            }
            .frame(width: columnWidth, alignment: .leading)
            if let browsedProjectId {
                HStack(spacing: 8) {
                    projectTitle(browsedProjectId, identifier: "sidebar.browsedProject")
                    Spacer(minLength: 0)
                    Button { onBrowseProject(nil) } label: {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.8))
                            .frame(width: 24, height: workspaceSidebarDropdownHeight)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).help(WM("收起"))
                        .accessibilityLabel(WM("收起"))
                        .accessibilityIdentifier("sidebar.closeParallelBrowse")
                }
                .frame(width: columnWidth, alignment: .leading)
            }
        }
        .frame(width: sectionWidth, height: workspaceSidebarDropdownHeight, alignment: .leading)
        .opacity(expansionProgress)
        .zIndex(isBrowseMenuOpen ? 30 : 0)
        .onChange(of: activeProjectId) { _ in isBrowseMenuOpen = false }
        .onChange(of: browsedProjectId) { _ in isBrowseMenuOpen = false }
        .onChange(of: projects) { _ in isBrowseMenuOpen = false }
        .onReceive(NotificationCenter.default.publisher(for: workspaceSidebarDismissProjectMenusNotification)) { notification in
            guard notification.object as? UUID != menuOwnerID else { return }
            isBrowseMenuOpen = false
        }
    }

    private func projectTitle(_ projectId: WorkspaceProjectId, identifier: String) -> some View {
        Text(projects.first { $0.id == projectId }?.displayName ?? WM("Default"))
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(Color.white)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, workspaceSidebarDropdownPadding)
            .frame(height: workspaceSidebarDropdownHeight)
            .accessibilityIdentifier(identifier)
    }

    private var browseButton: some View {
        Button {
            let opening = !isBrowseMenuOpen
            NotificationCenter.default.post(name: workspaceSidebarDismissProjectMenusNotification, object: menuOwnerID)
            isBrowseMenuOpen = opening
        } label: {
            HStack(spacing: 4) {
                Text(projects.first { $0.id == browsedProjectId }?.displayName ?? WM("Other Projects"))
                    .lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(Color.white.opacity(0.8))
            .modifier(WorkspaceSidebarDropdownControlStyle(isActive: isBrowseMenuOpen))
        }
        .buttonStyle(.plain).frame(width: browseMenuWidth)
        .accessibilityLabel(WM("Other Projects"))
        .accessibilityIdentifier("sidebar.browseProjects")
    }

}
