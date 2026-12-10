import SwiftUI

/// Display filtering is independent of selecting or browsing a project.
struct WorkspaceSidebarMonitorSelector: View {
    let scopes: [WorkspaceSidebarMonitorScopeViewModel]
    let selectedScopeId: String
    let sectionWidth: CGFloat
    let onSelect: (String) -> Void

    private var selectedScope: WorkspaceSidebarMonitorScopeViewModel? {
        scopes.first { $0.id == selectedScopeId }
    }

    var body: some View {
        Menu {
            ForEach(scopes) { scope in
                Button { onSelect(scope.id) } label: {
                    if scope.id == selectedScopeId {
                        Label(scope.displayName, systemImage: "checkmark")
                    } else {
                        Text(scope.displayName)
                    }
                }
                .help(scope.subtitle ?? scope.displayName)
            }
        } label: {
            Label("\(WM("显示范围")) · \(selectedScope?.displayName ?? WM("Default"))",
                  systemImage: selectedScope?.systemImageName ?? "display")
            .lineLimit(1).truncationMode(.tail)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Color.white.opacity(GlassToken.textSecondary))
        }
        .menuStyle(.borderlessButton)
        .frame(width: max(0, sectionWidth - workspaceSidebarDropdownPadding * 2))
        .modifier(WorkspaceSidebarDropdownControlStyle(isActive: selectedScopeId != workspaceSidebarDefaultScopeId))
        .frame(width: sectionWidth)
        .accessibilityLabel(WM("显示范围"))
        .accessibilityValue(selectedScope?.displayName ?? WM("Default"))
        .accessibilityIdentifier("sidebar.monitorScope")
        .background {
            if workspaceSidebarMonitorScopePoint(selectedScopeId) != nil {
                GeometryReader { geometry in
                    Color.clear.preference(key: WorkspaceSidebarDropTargetPreferenceKey.self,
                        value: [WorkspaceSidebarDropTargetFrame(kind: .monitor(selectedScopeId),
                            frame: geometry.frame(in: .named("workspaceSidebarContent")))])
                }
            }
        }
    }
}
