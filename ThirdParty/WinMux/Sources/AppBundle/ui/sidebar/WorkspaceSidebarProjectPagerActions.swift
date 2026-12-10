import AppKit
import Common
import SwiftUI

extension WorkspaceSidebarProjectPager {
    @ViewBuilder
    var compactProjectIndicator: some View {
        ScrollViewReader { proxy in
            AppScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .center, spacing: 0) {
                    ForEach(Array(projects.enumerated()), id: \.element.id) { index, project in
                        projectDot(project, index: index)
                            .id(project.id)
                    }
                }
                .frame(width: sectionWidth, alignment: .center)
            }
            .frame(width: sectionWidth, height: compactProjectControlsHeight, alignment: .center)
            .clipped()
            .onAppear {
                scrollCompactProjectTrackToCurrent(proxy)
            }
            .onChange(of: selectedProjectId) { _ in
                scrollCompactProjectTrackToCurrent(proxy)
            }
            .onChange(of: compactProjectControlsHeight) { _ in
                scrollCompactProjectTrackToCurrent(proxy)
            }
        }
    }

    var projectDotTrack: some View {
        ScrollViewReader { proxy in
            AppScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .center, spacing: 1) {
                    ForEach(Array(projects.enumerated()), id: \.element.id) { index, project in
                        projectDot(project, index: index)
                            .id(project.id)
                    }
                }
                .padding(.horizontal, 0)
                .frame(minWidth: projectTrackWidth, minHeight: workspaceSidebarProjectDotFrameHeight, alignment: .center)
                .background {
                    GeometryReader { geometry in
                        Color.clear
                            .onAppear {
                                updateProjectTrackMetrics(geometry)
                            }
                            .onChange(of: geometry.frame(in: .named("workspaceSidebarProjectTrack")).minX) { _ in
                                updateProjectTrackMetrics(geometry)
                            }
                            .onChange(of: geometry.size.width) { _ in
                                updateProjectTrackMetrics(geometry)
                            }
                    }
                }
            }
            .frame(width: projectTrackWidth, height: workspaceSidebarProjectDotFrameHeight, alignment: .leading)
            .coordinateSpace(name: "workspaceSidebarProjectTrack")
            .clipped()
            .mask(projectTrackFadeMask)
            .onAppear {
                scrollProjectTrackToCurrent(proxy)
            }
            .onChange(of: selectedProjectId) { _ in
                scrollProjectTrackToCurrent(proxy)
            }
            .onChange(of: projectTrackScrollTargetId) { projectId in
                scrollProjectTrack(to: projectId, proxy: proxy)
            }
            .onChange(of: projectTrackWidth) { _ in
                scrollProjectTrackToCurrent(proxy)
            }
        }
    }

    private var projectTrackFadeMask: some View {
        let showsLeadingFade = projectTrackContentMinX < -2
        let showsTrailingFade = projectTrackContentMinX + projectTrackContentWidth > projectTrackViewportWidth + 2
        return LinearGradient(
            stops: [
                .init(color: showsLeadingFade ? .clear : .black, location: 0),
                .init(color: .black, location: showsLeadingFade ? 0.08 : 0),
                .init(color: .black, location: showsTrailingFade ? 0.92 : 1),
                .init(color: showsTrailingFade ? .clear : .black, location: 1),
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
    }

    private func updateProjectTrackMetrics(_ geometry: GeometryProxy) {
        let frame = geometry.frame(in: .named("workspaceSidebarProjectTrack"))
        projectTrackContentMinX = frame.minX
        projectTrackContentWidth = geometry.size.width
        projectTrackViewportWidth = projectTrackWidth
    }

    private func scrollProjectTrackToCurrent(_ proxy: ScrollViewProxy) {
        guard let selectedProject else { return }
        scrollProjectTrack(to: projectTrackScrollTargetId ?? selectedProject.id, proxy: proxy)
    }

    private func scrollProjectTrack(to projectId: WorkspaceProjectId?, proxy: ScrollViewProxy) {
        guard let projectId else { return }
        DispatchQueue.main.async {
            proxy.scrollTo(projectId, anchor: .center)
        }
    }

    private func scrollCompactProjectTrackToCurrent(_ proxy: ScrollViewProxy) {
        guard let selectedProject else { return }
        scrollProjectTrack(to: selectedProject.id, proxy: proxy)
    }

    @ViewBuilder
    var projectMenu: some View {
        Group {
            if let selectedProject, renamingProjectId == selectedProject.id {
                WorkspaceSidebarProjectRenameField(
                    project: selectedProject,
                    text: $renamingProjectText,
                    onCommit: onCommitRenameProject,
                    onCancel: onCancelRenameProject,
                )
            } else {
                projectMenuButton
            }
        }
            .frame(width: projectMenuWidth, height: workspaceSidebarPagerHeight, alignment: .trailing)
            .contextMenu {
                if let selectedProject {
                    projectContextMenuItems(for: selectedProject)
                }
            }
    }

    var projectControls: some View {
        VStack(alignment: .trailing, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                projectMenu
                    .frame(width: projectMenuWidth, height: workspaceSidebarPagerHeight, alignment: .trailing)
                if expandedSectionWidth != nil { Spacer(minLength: 0) }
                newProjectButton
                    .frame(width: projectCreateButtonWidth, height: workspaceSidebarPagerHeight, alignment: .trailing)
            }
            .frame(width: sectionWidth, height: workspaceSidebarPagerHeight, alignment: .trailing)


        }
        .frame(width: sectionWidth, height: expandedProjectControlsHeight, alignment: .bottomTrailing)
    }

    private func projectNavigationButton(direction: Int) -> some View {
        let targetIndex = (currentIndex ?? 0) + direction
        let available = projects.indices.contains(targetIndex)
        return Button {
            guard available else { return }
            projectTrackScrollTargetId = projects[targetIndex].id
            onSelectProject(projects[targetIndex].id)
        } label: {
            Image(systemName: direction < 0 ? "chevron.left" : "chevron.right")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.white.opacity(available ? 0.65 : 0.18))
                .frame(width: 24, height: 24).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!available)
        .accessibilityLabel(WM(direction < 0 ? "Previous Project" : "Next Project"))
        .help(WM(direction < 0 ? "Previous Project" : "Next Project"))
    }

    private var projectMenuButton: some View {
        Button {
            let opening = !isProjectMenuOpen
            NotificationCenter.default.post(name: workspaceSidebarDismissProjectMenusNotification, object: menuOwnerID)
            isProjectMenuOpen = opening
        } label: {
            HStack(spacing: 4) {
                Text(selectedProject?.displayName ?? WM("Default"))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Color.white.opacity(isHovered || isProjectMenuOpen ? 0.86 : 0.72))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(isHovered || isProjectMenuOpen ? 0.86 : 0.72))
                    .rotationEffect(.degrees(isProjectMenuOpen ? 180 : 0))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(WorkspaceSidebarDropdownControlStyle(isActive: isProjectMenuOpen))
        }
        .buttonStyle(.plain)
        .frame(height: workspaceSidebarPagerHeight, alignment: .center)
    }

    private var newProjectButton: some View {
        Button {
            onCreateProject()
            isProjectMenuOpen = false
        } label: {
            Label(WM("New Project"), systemImage: "plus")
                .font(.system(size: 11.5, weight: .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity)
                .foregroundStyle(Color.white.opacity(isHovered ? 0.86 : 0.72))
                .modifier(WorkspaceSidebarDropdownControlStyle(isActive: false))
        }
        .buttonStyle(.plain)
        .help(WM("New Project"))
        .accessibilityLabel(WM("New Project"))
        .frame(height: workspaceSidebarPagerHeight, alignment: .center)
    }

    @ViewBuilder
    var projectPopup: some View {
        if isProjectMenuOpen {
            WorkspaceSidebarProjectPopup(
                projects: projects,
                selectedProjectId: selectedProjectId,
                onSelect: { projectId in
                    isProjectMenuOpen = false
                    var transaction = Transaction()
                    transaction.disablesAnimations = true
                    withTransaction(transaction) {
                        onSelectProject(projectId)
                    }
                },
                onCreate: {
                    onCreateProject()
                    isProjectMenuOpen = false
                },
                onRename: { project in
                    onBeginRenameProject(project)
                    isProjectMenuOpen = false
                },
                onSetColor: onSetProjectColor,
                onDelete: { project in
                    onDeleteProject(project)
                    isProjectMenuOpen = false
                },
                showsCreateAction: false,
                menuWidth: projectPopupWidth,
            )
            .frame(width: projectPopupWidth)
            .offset(
                y: -(expandedProjectControlsHeight + workspaceSidebarSectionGap)
            )
            .transition(.opacity)
            .animation(.easeOut(duration: 0.10), value: isProjectMenuOpen)
            .zIndex(100)
        }
    }

    @ViewBuilder
    func projectContextMenuItems(for project: WorkspaceSidebarProjectViewModel) -> some View {
        Button(WM("Rename Project")) {
            onBeginRenameProject(project)
        }
        Menu(WM("Color")) {
            let selectedColorHex = project.colorHex.flatMap(normalizedWorkspaceSidebarColorHex)
            Button {
                onSetProjectColor(project, nil)
            } label: {
                Label {
                    Text(WM("Auto"))
                } icon: {
                    Image(nsImage: workspaceSidebarAutomaticColorSwatchImage(isSelected: selectedColorHex == nil))
                }
            }
            Divider()
            ForEach(workspaceSidebarProjectColorPresets) { preset in
                Button {
                    onSetProjectColor(project, preset.hex)
                } label: {
                    Label {
                        Text(preset.name)
                    } icon: {
                        Image(nsImage: workspaceSidebarProjectColorSwatchImage(
                            hex: preset.hex,
                            isSelected: selectedColorHex == preset.hex,
                        ))
                    }
                }
            }
        }
        Button(role: .destructive) {
            onDeleteProject(project)
        } label: {
            Text(WM("Delete Project"))
        }
        .disabled(!canDeleteWorkspaceProject(project.id))
    }
}
