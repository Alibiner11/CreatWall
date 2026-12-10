@MainActor
func buildWorkspaceSidebarProjectViewModels() -> [WorkspaceSidebarProjectViewModel] {
    workspaceProjects().map { project in
        let label = config.workspaceSidebar.projectLabels[project.id.rawValue]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let usesDefaultName = project.id == workspaceProjectDefaultId && project.name == "Default"
            && (label == nil || label?.isEmpty == true || label == project.id.rawValue)
        return WorkspaceSidebarProjectViewModel(
            id: project.id,
            displayName: usesDefaultName ? WM("Default") : project.name,
            colorHex: config.workspaceSidebar.projectColors[project.id.rawValue].flatMap(normalizedWorkspaceSidebarColorHex),
        )
    }
}
