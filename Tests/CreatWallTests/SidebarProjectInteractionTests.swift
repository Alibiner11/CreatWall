import AppKit
import SwiftUI
import Testing
@testable import AppBundle

@MainActor private final class SidebarMenuFixtureModel: ObservableObject {
    @Published var snapshot: WorkspaceSidebarSnapshot
    var actions: [WorkspaceSidebarAction] = []
    init() {
        var value = WorkspaceSidebarSnapshot.empty
        value.projects = [
            .init(id: "default", displayName: "Default", colorHex: nil),
            .init(id: "second", displayName: "Second", colorHex: nil),
            .init(id: "third", displayName: "Third", colorHex: nil),
        ]
        value.targetMonitorScopeId = "project-menu-fixture"
        value.configuration.collapsedWidth = 48
        value.configuration.expandedWidth = 240
        value.visibleWidth = 240
        snapshot = value
    }
    func send(_ action: WorkspaceSidebarAction) {
        actions.append(action)
        switch action {
        case .selectProject(let id): snapshot.activeProjectId = id
        case .createProject:
            snapshot.projects.append(.init(id: "created", displayName: "Created", colorHex: nil))
            snapshot.activeProjectId = "created"
        default: break
        }
    }
}

private struct SidebarMenuFixtureView: View {
    @ObservedObject var model: SidebarMenuFixtureModel
    var body: some View {
        WorkspaceSidebarView(snapshot: model.snapshot, actions: .init(send: { model.send($0) }))
            .environment(\.colorScheme, .dark)
    }
}

@MainActor private final class SidebarMenuHarness {
    let model: SidebarMenuFixtureModel
    let host: NSHostingView<SidebarMenuFixtureView>
    let window: NSWindow
    init(singleProject: Bool = false) {
        _ = NSApplication.shared
        model = SidebarMenuFixtureModel()
        if singleProject { model.snapshot.projects = [model.snapshot.projects[0]] }
        host = NSHostingView(rootView: SidebarMenuFixtureView(model: model))
        window = NSWindow(contentRect: NSRect(x: 180, y: 100, width: 240, height: 600),
            styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
    }
    func close() { window.contentView = nil; window.close() }
    func settle() async throws { try await Task.sleep(for: .milliseconds(180)); host.layoutSubtreeIfNeeded() }
    // These centers were observed in the full 240x600 sidebar render. Use
    // AppKit mouse events, not direct callbacks, so overlays and hit testing run.
    func click(_ x: CGFloat, _ y: CGFloat) throws {
        let location = host.convert(NSPoint(x: x, y: y), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
            NSApp.sendEvent(event)
        }
    }
    func capture(_ name: String) throws {
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: "/tmp/creatwall-project-menu-\(name).png"))
    }
    var workspaceFrames: [CGRect] {
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        return descendants(host).compactMap { view in
            guard let scroll = view as? NSScrollView, scroll.bounds.height > 100,
                  scroll.identifier != workspaceSidebarProjectPopupScrollIdentifier else { return nil }
            return view.convert(view.bounds, to: host)
        }
    }
    var selections: [WorkspaceProjectId] {
        model.actions.compactMap { if case .selectProject(let id) = $0 { return id }; return nil }
    }
}

@Suite(.serialized) @MainActor
struct SidebarProjectInteractionTests {
    @Test func footerSelectsAndClosesOnSameOrDifferentProjectWithoutLayoutShift() async throws {
        let ui = SidebarMenuHarness(); defer { ui.close() }
        try await ui.settle()
        let before = ui.workspaceFrames
        #expect(before.count == 1)
        try ui.capture("before")
        try ui.click(55, 572); try await ui.settle()
        #expect(ui.workspaceFrames == before)
        try ui.capture("footer-open")
        try ui.click(55, 499); try await ui.settle()
        #expect(ui.model.snapshot.activeProjectId == "second")
        #expect(ui.selections == ["second"])
        // The menu must close even if selecting the already-current item.
        try ui.click(55, 524); try await ui.settle()
        #expect(ui.selections == ["second"])
        try ui.click(55, 572); try await ui.settle()
        try ui.click(55, 499); try await ui.settle()
        try ui.click(55, 524); try await ui.settle()
        #expect(ui.selections == ["second", "second"])
        #expect(ui.workspaceFrames == before)
    }

    @Test func headerAndFooterMenusAreExclusiveAndParallelBrowsingSurvivesSwitch() async throws {
        let ui = SidebarMenuHarness(); defer { ui.close() }
        try await ui.settle()
        try ui.click(155, 26); try await ui.settle()
        try ui.capture("header-open")
        try ui.click(55, 572); try await ui.settle()
        // Opening the footer closes the header's menu, including its hit area.
        try ui.click(155, 100); try await ui.settle()
        #expect(ui.workspaceFrames.count == 1)
        try ui.click(55, 572); try await ui.settle()
        try ui.click(155, 26); try await ui.settle()
        try ui.click(55, 499); try await ui.settle()
        #expect(ui.selections.isEmpty)
        // Header browse creates two actual workspace scroll views, without
        // dispatching the footer's active-project action.
        try ui.click(155, 26); try await ui.settle()
        try ui.click(155, 100); try await ui.settle()
        #expect(ui.workspaceFrames.count == 2)
        #expect(ui.model.snapshot.activeProjectId == "default")
        #expect(ui.selections.isEmpty)
        try ui.click(55, 572); try await ui.settle()
        try ui.click(55, 524); try await ui.settle()
        #expect(ui.model.snapshot.activeProjectId == "third")
        #expect(ui.workspaceFrames.count == 2)
        // A backend removal of the browsed project leaves a usable single pane.
        ui.model.snapshot.projects.removeAll { $0.id == "second" }
        try await ui.settle()
        #expect(ui.workspaceFrames.count == 1)
    }

    @Test func backgroundAndRepeatedButtonClicksDismissOnlyMenus() async throws {
        let ui = SidebarMenuHarness(); defer { ui.close() }
        try await ui.settle()
        try ui.click(55, 572); try await ui.settle()
        try ui.click(55, 572); try await ui.settle()
        try ui.click(55, 499); try await ui.settle()
        #expect(ui.selections.isEmpty)
        try ui.click(55, 572); try await ui.settle()
        try ui.click(70, 300); try await ui.settle()
        try ui.click(55, 499); try await ui.settle()
        #expect(ui.selections.isEmpty)
        try ui.click(155, 26); try await ui.settle()
        try ui.click(70, 300); try await ui.settle()
        try ui.click(155, 100); try await ui.settle()
        #expect(ui.workspaceFrames.count == 1)
    }

    @Test func createRenameAndDeleteUpdatesLeaveMenusUsable() async throws {
        let ui = SidebarMenuHarness(singleProject: true); defer { ui.close() }
        try await ui.settle()
        try ui.click(175, 572); try await ui.settle()
        #expect(ui.model.actions.contains(.createProject))
        #expect(ui.model.snapshot.activeProjectId == "created")
        #expect(ui.model.snapshot.projects.count == 2)
        try ui.click(155, 26); try await ui.settle()
        try ui.click(155, 69); try await ui.settle()
        #expect(ui.workspaceFrames.count == 2)
        // Rename keeps project identity. Removing the browsed project closes
        // its pane; neither update may leave invisible menu hit regions.
        ui.model.snapshot.projects[0] = .init(id: "default", displayName: String(repeating: "Long Project ", count: 8), colorHex: nil)
        try await ui.settle()
        #expect(ui.workspaceFrames.count == 2)
        ui.model.snapshot.projects.removeAll { $0.id == "default" }
        try await ui.settle()
        try ui.capture("removed-project")
        #expect(ui.workspaceFrames.count == 1)
        try ui.click(55, 572); try await ui.settle()
        // One-row popup is anchored above the same stationary footer button.
        try ui.click(55, 524); try await ui.settle()
        #expect(ui.selections == ["created"])
    }

    @Test func workspaceActionsStillWorkAndDisabledMenuRowDoesNotClickThrough() async throws {
        let ui = SidebarMenuHarness(); defer { ui.close() }
        try await ui.settle()
        try ui.click(80, 69); try await ui.settle()
        func creations() -> Int {
            ui.model.actions.filter { if case .createWorkspace = $0 { return true }; return false }.count
        }
        #expect(creations() == 1)
        try ui.click(55, 572); try await ui.settle()
        try ui.click(80, 69); try await ui.settle()
        #expect(creations() == 2)
        try ui.click(155, 26); try await ui.settle()
        // The current-project row is disabled and sits over the workspace
        // button. It must neither activate that button nor dismiss the menu.
        try ui.click(155, 69); try await ui.settle()
        #expect(creations() == 2)
        try ui.click(155, 100); try await ui.settle()
        #expect(ui.workspaceFrames.count == 2)
        #expect(ui.model.snapshot.activeProjectId == "default")
    }

    @Test func parallelHeaderKeepsBrowseOnLeftAndCloseOnFarRight() async throws {
        let ui = SidebarMenuHarness(); defer { ui.close() }
        try await ui.settle()
        try ui.click(155, 26); try await ui.settle()
        try ui.click(155, 100); try await ui.settle()
        #expect(ui.workspaceFrames.count == 2)
        ui.model.snapshot.visibleWidth = 480
        ui.window.setContentSize(NSSize(width: 480, height: 600))
        try await ui.settle()
        let before = ui.workspaceFrames
        // The browser stays in the original column after expansion. Its
        // overlay must not shift either workspace or switch the active project.
        try ui.click(155, 26); try await ui.settle()
        #expect(ui.workspaceFrames == before)
        try ui.capture("parallel-header-open")
        try ui.click(155, 126); try await ui.settle()
        #expect(ui.workspaceFrames.count == 2)
        #expect(ui.selections.isEmpty)
        #expect(ui.model.snapshot.activeProjectId == "default")
        // Close belongs to the outer edge of the browsed column.
        try ui.click(455, 26); try await ui.settle()
        #expect(ui.workspaceFrames.count == 1)
        #expect(ui.selections.isEmpty)
    }

    @Test func popupKeepsFooterHeightFixedAndLongNamesInsideSidebar() {
        let model = SidebarMenuFixtureModel()
        model.snapshot.projects[1] = .init(id: "second", displayName: String(repeating: "长项目名称", count: 30), colorHex: nil)
        func pager(_ open: Bool) -> WorkspaceSidebarProjectPager {
            WorkspaceSidebarProjectPager(projects: model.snapshot.projects, selectedProjectId: "default",
                expansionProgress: 1, layout: model.snapshot.configuration,
                isProjectMenuOpen: .constant(open), renamingProjectId: .constant(nil), renamingProjectText: .constant(""),
                onSelectProject: { _ in }, onCreateProject: {}, onBeginRenameProject: { _ in },
                onCommitRenameProject: {}, onCancelRenameProject: {}, onSetProjectColor: { _, _ in }, onDeleteProject: { _ in })
        }
        #expect(pager(true).pagerHeight == pager(false).pagerHeight)
        #expect(pager(true).projectPopupWidth <= pager(true).sectionWidth)
    }
    @Test func manyProjectMenusRemainScrollableInsideSidebar() async throws {
        let ui = SidebarMenuHarness(); defer { ui.close() }
        ui.model.snapshot.projects = (0..<30).map { i in
            .init(id: WorkspaceProjectId(rawValue: "project-\(i)"), displayName: "Project \(i)", colorHex: nil)
        }
        ui.model.snapshot.activeProjectId = "project-0"
        try await ui.settle()
        try ui.click(155, 26); try await ui.settle()
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let scroll = try #require(descendants(ui.host).compactMap { $0 as? NSScrollView }.first {
            ($0.documentView?.bounds.height ?? 0) > $0.contentView.bounds.height + 300
        })
        #expect(scroll.frame.height <= 300)
        let before = scroll.contentView.bounds.origin.y
        let wheel = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
            wheel1: -1500, wheel2: 0, wheel3: 0))
        scroll.scrollWheel(with: try #require(NSEvent(cgEvent: wheel)))
        try await ui.settle()
        try ui.capture("many-projects-scrolled")
        #expect(scroll.contentView.bounds.origin.y > before)
        #expect(scroll.identifier == workspaceSidebarProjectPopupScrollIdentifier)
        // Click the final previously clipped row through the normal mouse monitor.
        let lastRow = scroll.convert(NSPoint(x: 55, y: scroll.bounds.maxY - 18), to: ui.host)
        try ui.click(lastRow.x, lastRow.y); try await ui.settle()
        #expect(ui.workspaceFrames.count == 2)
        #expect(ui.selections.isEmpty)
        // Footer uses the same scrollable popup; select its last project.
        try ui.click(55, 572); try await ui.settle()
        let footer = try #require(descendants(ui.host).compactMap { $0 as? NSScrollView }.first {
            $0.identifier == workspaceSidebarProjectPopupScrollIdentifier
        })
        footer.scrollWheel(with: try #require(NSEvent(cgEvent: wheel)))
        try await ui.settle()
        let finalRow = footer.convert(NSPoint(x: 55, y: footer.bounds.maxY - 18), to: ui.host)
        try ui.click(finalRow.x, finalRow.y); try await ui.settle()
        #expect(ui.selections.last == "project-29")
        #expect(ui.model.snapshot.activeProjectId == "project-29")
    }

    @Test func wideProjectMenuStaysInsideColumnWithShortActiveTitle() async throws {
        for width: CGFloat in [240, 480] {
            let ui = SidebarMenuHarness(); defer { ui.close() }
            ui.model.snapshot.projects[0] = .init(id: "default", displayName: "A", colorHex: nil)
            ui.model.snapshot.projects[1] = .init(id: "second", displayName: "SECOND-" + String(repeating: "LongProject", count: 8), colorHex: nil)
            ui.model.snapshot.configuration.expandedWidth = width
            ui.model.snapshot.visibleWidth = width
            ui.window.setContentSize(NSSize(width: width, height: 600))
            try await ui.settle()
            try ui.click(width - 60, 26); try await ui.settle()
            try ui.capture("long-header-\(Int(width))")
            // Leading edge belongs to the popup even with a one-letter title.
            try ui.click(35, 100); try await ui.settle()
            #expect(ui.workspaceFrames.count == 2)
            #expect(ui.selections.isEmpty)
            #expect(ui.model.snapshot.activeProjectId == "default")
        }
    }

}
