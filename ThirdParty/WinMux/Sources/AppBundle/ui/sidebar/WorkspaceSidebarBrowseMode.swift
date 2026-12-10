import Common

enum WorkspaceSidebarBrowseMode: Equatable {
    case activeProject
    case split(otherProjectId: WorkspaceProjectId)

    var otherProjectId: WorkspaceProjectId? {
        switch self {
            case .activeProject:
                nil
            case .split(let projectId):
                projectId
        }
    }

    var isSplit: Bool {
        otherProjectId != nil
    }

    func changingActiveProject(from previous: WorkspaceProjectId, to active: WorkspaceProjectId,
                               available: [WorkspaceProjectId]) -> Self {
        guard let other = otherProjectId else { return .activeProject }
        let candidate = other == active ? previous : other
        guard candidate != active, available.contains(candidate) else { return .activeProject }
        return .split(otherProjectId: candidate)
    }
}
