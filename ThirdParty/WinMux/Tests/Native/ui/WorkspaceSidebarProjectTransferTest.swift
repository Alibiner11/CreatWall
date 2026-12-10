import AppKit
@testable import AppBundle
import SwiftUI
import XCTest

extension TreeNodeTest {
    func testSidebarPassiveExpansionDoesNotStartKeyboardEditing() async throws {
        _ = NSApplication.shared
        config.workspaceSidebar.enabled = true
        config.workspaceSidebar.autoHide = true
        config.workspaceSidebar.alwaysExpanded = false
        config.workspaceSidebar.width = 240
        setScheduledRefreshOverrideForTests { _, _ in }
        defer {
            setScheduledRefreshOverrideForTests(nil)
            WorkspaceSidebarPanel.stopEmbeddedPanels()
        }
        TestWindow.new(id: 12400, parent: focus.workspace.rootTilingContainer)
        await updateWorkspaceSidebarModel()
        WorkspaceSidebarPanel.refreshAll()
        let panel = try XCTUnwrap(WorkspaceSidebarPanel.panel(for: workspaceSidebarMonitorScopeId(for: mainMonitor)))
        // Isolate expansion from the desktop's current pointer coordinates.
        panel.splitBrowseCollapseSuppressedUntil = .distantFuture
        panel.displayIfNeeded()
        panel.hostingView.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(80))

        panel.expandSidebar(to: 240)
        try await Task.sleep(for: .milliseconds(180))

        XCTAssertTrue(panel.viewModel.isWorkspaceSidebarExpanded)
        XCTAssertEqual(panel.viewModel.workspaceSidebarVisibleWidth, 240)
        XCTAssertFalse(panel.inlineTextEditingActive)
        XCTAssertFalse(WorkspaceSidebarPanel.activeInlineTextEditingPanel === panel)
    }

    func testSidebarCommandSearchAdoptsFirstKeyAndReleasesOnAppDeactivation() async throws {
        _ = NSApplication.shared
        config.workspaceSidebar.enabled = true
        config.workspaceSidebar.autoHide = true
        config.workspaceSidebar.alwaysExpanded = false
        setScheduledRefreshOverrideForTests { _, _ in }
        defer {
            setScheduledRefreshOverrideForTests(nil)
            WorkspaceSidebarPanel.stopEmbeddedPanels()
        }
        TestWindow.new(id: 12404, parent: focus.workspace.rootTilingContainer)
        await updateWorkspaceSidebarModel()
        WorkspaceSidebarPanel.refreshAll()
        let panel = try XCTUnwrap(WorkspaceSidebarPanel.panel(for: workspaceSidebarMonitorScopeId(for: mainMonitor)))
        panel.splitBrowseCollapseSuppressedUntil = .distantFuture
        panel.displayIfNeeded()
        panel.hostingView.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(80))

        panel.expandSidebar(to: CGFloat(config.workspaceSidebar.width))
        openWorkspaceSidebarFromCommand()
        XCTAssertTrue(panel.inlineTextEditingActive)
        XCTAssertTrue(panel.shouldLockNextSidebarSearchExpansion)
        XCTAssertTrue(panel.handleInlineTextEditingKey(.text("q")))
        XCTAssertFalse(panel.shouldLockNextSidebarSearchExpansion)
        XCTAssertTrue(panel.bufferedCommandSidebarSearchKeys.isEmpty)

        // Exercise AppKit's deactivation boundary without moving the pointer.
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
        XCTAssertFalse(panel.inlineTextEditingActive)
        XCTAssertFalse(panel.commandExpansionLocksCollapse)
        XCTAssertNil(panel.inlineTextEditingKeyEventTap)
        XCTAssertFalse(panel.handleInlineTextEditingKey(.text("z")))
    }

    func testSidebarNativeSplitClickAndDragTransfersWorkspaceInBothDirections() async throws {
        let left = focus.workspace
        let leftWindow = TestWindow.new(id: 12401, parent: left.rootTilingContainer)
        let rightProject = createWorkspaceProject()
        let right = try XCTUnwrap(projectWorkspaces(projectId: rightProject.id).first)
        let rightWindow = TestWindow.new(id: 12402, parent: right.rootTilingContainer)
        XCTAssertTrue(leftWindow.focusWindow())
        setScheduledRefreshOverrideForTests { _, _ in }
        defer { setScheduledRefreshOverrideForTests(nil) }

        let fixture = SidebarTransferFixture()
        await fixture.refresh()
        let host = NSHostingView(rootView: SidebarTransferFixtureView(fixture: fixture))
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 180, y: 100, width: 480, height: 600),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.contentView = nil; window.close() }

        func settle() async throws {
            try await Task.sleep(for: .milliseconds(180))
            host.layoutSubtreeIfNeeded()
        }
        func send(_ type: NSEvent.EventType, _ point: CGPoint) throws {
            let event = try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: host.convert(point, to: nil), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
            ))
            NSApp.sendEvent(event)
        }
        func click(_ point: CGPoint) throws {
            try send(.leftMouseDown, point)
            try send(.leftMouseUp, point)
        }
        func capture(_ name: String) throws {
            guard let directory = ProcessInfo.processInfo.environment["CREATWALL_WORKSPACE_DRAG_EVIDENCE_DIR"] else { return }
            window.displayIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
        }
        func drag(from start: CGPoint, to finish: CGPoint, inspect: (() async throws -> Void)? = nil) async throws {
            try send(.leftMouseDown, start)
            for step in 1...5 {
                let fraction = CGFloat(step) / 5
                try send(.leftMouseDragged, CGPoint(x: start.x + (finish.x - start.x) * fraction,
                                                  y: start.y + (finish.y - start.y) * fraction))
                try await Task.sleep(for: .milliseconds(18))
            }
            try await inspect?()
            try send(.leftMouseUp, finish)
            try await settle()
        }

        try await settle()
        try click(CGPoint(x: 155, y: 26))
        try await settle()
        try click(CGPoint(x: 155, y: 100))
        try await settle()
        let leftFrame = try fixture.frame(for: left)
        let rightFrame = try fixture.frame(for: right)
        XCTAssertLessThan(leftFrame.midX, rightFrame.midX)

        try click(CGPoint(x: rightFrame.midX, y: rightFrame.maxY - 20))
        try await settle()
        XCTAssertTrue(fixture.actions.contains(.selectWindow(rightWindow.windowId)))
        XCTAssertEqual(focus.windowOrNil, rightWindow)
        XCTAssertEqual(TestApp.shared.focusedWindow, rightWindow)
        await fixture.refresh()
        try await settle()
        let switchedLeft = try fixture.frame(for: right)
        let switchedRight = try fixture.frame(for: left)
        XCTAssertLessThan(switchedLeft.midX, switchedRight.midX)

        try click(CGPoint(x: switchedRight.midX, y: switchedRight.maxY - 20))
        try await settle()
        XCTAssertTrue(fixture.actions.contains(.selectWindow(leftWindow.windowId)))
        XCTAssertEqual(focus.windowOrNil, leftWindow)
        await fixture.refresh()
        try await settle()

        let source = try fixture.frame(for: left)
        let destination = try fixture.frame(for: right)
        let header = CGPoint(x: source.maxX - 13, y: source.minY + 35)
        let moveToRight = WorkspaceSidebarAction.moveWorkspace(left.name, from: workspaceProjectDefaultId, to: rightProject.id)
        let clickActionCount = fixture.actions.count
        try click(header)
        try await settle()
        XCTAssertTrue(fixture.actions.dropFirst(clickActionCount).contains(.selectWorkspace(left.name)))
        try capture("before-drag")

        let dragActionCount = fixture.actions.count
        let seam = (source.maxX + destination.minX) / 2
        try await drag(from: header, to: CGPoint(x: seam, y: source.midY)) {
            try await settle()
            try capture("drag-invalid-seam")
            XCTAssertEqual(left.projectId, workspaceProjectDefaultId)
        }
        try capture("after-cancel")
        try await drag(from: header, to: CGPoint(x: source.midX - 40, y: source.midY + 60))
        try await drag(from: header, to: CGPoint(x: host.bounds.maxX + 30, y: source.midY))
        XCTAssertFalse(fixture.actions.dropFirst(dragActionCount).contains { action in
            action == moveToRight || action == .selectWorkspace(left.name)
        })
        XCTAssertEqual(left.projectId, workspaceProjectDefaultId)

        let target = CGPoint(x: destination.midX, y: destination.midY + 40)
        try await drag(from: header, to: target) {
            try await settle()
            XCTAssertFalse(fixture.actions.contains(moveToRight))
            XCTAssertEqual(left.projectId, workspaceProjectDefaultId)
            try capture("drag-valid-opposite")
            try send(.leftMouseDragged, CGPoint(x: target.x, y: target.y + 90))
            try await settle()
            try capture("drag-valid-following")
        }
        XCTAssertTrue(fixture.actions.contains(.moveWorkspace(left.name, from: workspaceProjectDefaultId, to: rightProject.id)))
        XCTAssertEqual(left.projectId, rightProject.id)
        XCTAssertEqual(mainMonitor.activeWorkspace.projectId, workspaceProjectDefaultId)
        XCTAssertTrue(leftWindow.parent === left.rootTilingContainer)
        await fixture.refresh()
        try await settle()

        let transferred = try fixture.frame(for: left)
        try await drag(from: CGPoint(x: transferred.minX + 24, y: transferred.minY + 24),
                       to: CGPoint(x: source.midX, y: source.midY))
        XCTAssertTrue(fixture.actions.contains(.moveWorkspace(left.name, from: rightProject.id, to: workspaceProjectDefaultId)))
        XCTAssertEqual(left.projectId, workspaceProjectDefaultId)
        XCTAssertTrue(leftWindow.parent === left.rootTilingContainer)
    }

    func testWorkspaceProjectTransferPreservesTreeAndNameThroughRestart() async throws {
        let fixtureRoot = try XCTUnwrap(ProcessInfo.processInfo.environment["CREATWALL_WINDOW_MANAGEMENT_TEST_ROOT"])
        XCTAssertEqual(embeddedStateDirectory().path, fixtureRoot)
        let workspace = Workspace.get(byName: "project-transfer-research")
        XCTAssertTrue(workspace.focusWorkspace())
        let tiled = workspace.rootTilingContainer
        let tabs = TilingContainer(parent: tiled, adaptiveWeight: 2, .h, .tabGroup, index: 0)
        let first = TestWindow.new(id: 12411, parent: tabs)
        let second = TestWindow.new(id: 12412, parent: tabs)
        let floating = TestWindow.new(id: 12413, parent: workspace)
        let previousName = workspace.name
        try renameWorkspaceForSidebar(workspaceName: previousName, displayName: "Research draft")
        let destination = createWorkspaceProject()

        moveWorkspaceBetweenProjects(previousName, from: workspaceProjectDefaultId, to: destination.id)
        XCTAssertTrue(Workspace.existing(byName: previousName) === workspace)
        XCTAssertTrue(workspace.rootTilingContainer === tiled)
        XCTAssertEqual(tabs.children.map { ($0 as? TestWindow)?.windowId }, [first.windowId, second.windowId])
        XCTAssertTrue(floating.parent === workspace)
        XCTAssertEqual(workspaceDisplayName(previousName), "Research draft")
        XCTAssertEqual(mainMonitor.activeWorkspace.projectId, workspaceProjectDefaultId)
        XCTAssertFalse(projectWorkspaces(projectId: workspaceProjectDefaultId).contains(workspace))
        XCTAssertTrue(projectWorkspaces(projectId: destination.id).contains(workspace))
        let savedLabels = config.workspaceSidebar.workspaceLabels
        let savedProjectLabels = config.workspaceSidebar.projectLabels
        persistFrozenWorldForRestartIfPossible()

        setUpWorkspacesForTests()
        XCTAssertNil(Workspace.existing(byName: previousName))
        config.workspaceSidebar.workspaceLabels = savedLabels
        config.workspaceSidebar.projectLabels = savedProjectLabels
        XCTAssertTrue(loadPersistedFrozenWorldForStartupIfPresent())
        Workspace.reconcileWorkspaceState()
        let restored = try XCTUnwrap(Workspace.existing(byName: previousName))
        XCTAssertEqual(restored.projectId, destination.id)
        XCTAssertEqual(workspaceDisplayName(previousName), "Research draft")
        let detected = TestWindow.new(id: 12411, parent: focus.workspace.rootTilingContainer)
        let other = TestWindow.new(id: 12412, parent: focus.workspace.rootTilingContainer)
        let restoredFloating = TestWindow.new(id: 12413, parent: focus.workspace.rootTilingContainer)
        let restoredWorld = try await restorePersistedFrozenWorldIfNeeded(newlyDetectedWindow: detected)
        XCTAssertTrue(restoredWorld)
        XCTAssertEqual(restored.projectId, destination.id)
        let restoredTabs = try XCTUnwrap(detected.parent as? TilingContainer)
        XCTAssertEqual(restoredTabs.layout, .tabGroup)
        XCTAssertTrue(other.parent === restoredTabs)
        XCTAssertTrue(restoredFloating.parent === restored)
    }

    func testSidebarNativeWindowDragCommitsReleasePointInOtherProject() async throws {
        _ = NSApplication.shared
        config.workspaceSidebar.enabled = true
        config.workspaceSidebar.alwaysExpanded = true
        config.workspaceSidebar.width = 240
        setScheduledRefreshOverrideForTests { _, _ in }
        defer {
            setScheduledRefreshOverrideForTests(nil)
            cancelManipulatedWithMouseState()
            clearActiveWorkspaceSidebarDrag()
            resetWorkspaceSidebarItemDrag()
            MousePointerTracker.shared.reset()
            WorkspaceSidebarPanel.stopEmbeddedPanels()
        }
        let source = focus.workspace
        let movedWindow = TestWindow.new(id: 12421, parent: source)
        TestWindow.new(id: 12422, parent: source)
        let destinationProject = createWorkspaceProject()
        let destination = try XCTUnwrap(projectWorkspaces(projectId: destinationProject.id).first)
        TestWindow.new(id: 12423, parent: destination.rootTilingContainer)
        await updateWorkspaceSidebarModel()
        WorkspaceSidebarPanel.refreshAll()
        let panel = try XCTUnwrap(WorkspaceSidebarPanel.panel(for: workspaceSidebarMonitorScopeId(for: mainMonitor)))
        let host = panel.hostingView
        panel.ignoresMouseEvents = false
        panel.makeKeyAndOrderFront(nil)

        func settle() async throws {
            try await Task.sleep(for: .milliseconds(200))
            host.layoutSubtreeIfNeeded()
        }
        func send(_ type: NSEvent.EventType, at point: CGPoint) throws {
            let event = try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
            ))
            NSApp.sendEvent(event)
        }
        func click(_ point: CGPoint) throws {
            let location = host.convert(point, to: nil)
            try send(.leftMouseDown, at: location)
            try send(.leftMouseUp, at: location)
        }

        try await settle()
        try click(CGPoint(x: 155, y: 26))
        try await settle()
        try click(CGPoint(x: 155, y: 100))
        try await settle()
        let sourceFrame = try XCTUnwrap(panel.dropTargetFrames.first { $0.kind == .workspace(source.name) }?.frame)
        let destinationFrame = try XCTUnwrap(panel.dropTargetFrames.first { $0.kind == .workspace(destination.name) }?.frame)
        XCTAssertLessThan(sourceFrame.midX, destinationFrame.midX)
        let from = panel.normalizedScreenPoint(fromContent: CGPoint(x: sourceFrame.midX, y: sourceFrame.minY + 43))
        let to = panel.normalizedScreenPoint(fromContent: CGPoint(x: destinationFrame.midX, y: destinationFrame.minY + 15))
        XCTAssertEqual(workspaceSidebarDropTarget(at: to)?.kind, .workspace(destination.name))
        XCTAssertNotEqual(mouseLocation, to)
        let start = panel.convertPoint(fromScreen: CGPoint(x: from.x, y: mainMonitor.height - from.y))
        let finish = panel.convertPoint(fromScreen: CGPoint(x: to.x, y: mainMonitor.height - to.y))
        try send(.leftMouseDown, at: start)
        for step in 1...5 {
            let fraction = CGFloat(step) / 5
            try send(.leftMouseDragged, at: CGPoint(x: start.x + (finish.x - start.x) * fraction,
                                                    y: start.y + (finish.y - start.y) * fraction))
        }
        XCTAssertEqual(currentActiveWorkspaceSidebarDrag()?.windowId, movedWindow.windowId)
        XCTAssertTrue(movedWindow.nodeWorkspace === source)
        try send(.leftMouseUp, at: finish)
        try await settle()
        XCTAssertEqual(MousePointerTracker.shared.currentSample.point.x, to.x, accuracy: 1)
        XCTAssertEqual(MousePointerTracker.shared.currentSample.point.y, to.y, accuracy: 1)
        XCTAssertTrue(movedWindow.nodeWorkspace === destination)
        XCTAssertTrue(source.projectId == workspaceProjectDefaultId && destination.projectId == destinationProject.id)
    }

    func testMovedEmptyWorkspaceSurvivesRestartAndCanBeDeleted() throws {
        let fixtureRoot = try XCTUnwrap(ProcessInfo.processInfo.environment["CREATWALL_WINDOW_MANAGEMENT_TEST_ROOT"])
        XCTAssertEqual(embeddedStateDirectory().path, fixtureRoot)
        let source = Workspace.get(byName: "project-transfer-empty")
        XCTAssertTrue(source.focusWorkspace())
        let sourceName = source.name
        let destination = createWorkspaceProject()
        moveWorkspaceBetweenProjects(sourceName, from: workspaceProjectDefaultId, to: destination.id)
        Workspace.reconcileWorkspaceState()
        XCTAssertEqual(source.projectId, destination.id)
        XCTAssertTrue(isUserFacingWorkspace(source))
        persistFrozenWorldForRestartIfPossible()

        setUpWorkspacesForTests()
        XCTAssertNil(Workspace.existing(byName: sourceName))
        XCTAssertTrue(loadPersistedFrozenWorldForStartupIfPresent())
        Workspace.reconcileWorkspaceState()
        let restored = try XCTUnwrap(Workspace.existing(byName: sourceName))
        XCTAssertEqual(restored.projectId, destination.id)
        XCTAssertTrue(restored.isEffectivelyEmpty)
        try deleteWorkspace(restored)
        Workspace.reconcileWorkspaceState()
        XCTAssertNil(Workspace.existing(byName: sourceName))
        persistFrozenWorldForRestartIfPossible()
        XCTAssertFalse(loadPersistedFrozenWorldForStartupIfPresent())
    }

    func testSeparateSidebarPanelsKeepTheirOwnProjectDropTargets() throws {
        _ = NSApplication.shared
        let screen = mainMonitor
        let width = screen.width / 2
        let mainRect = Rect(topLeftX: 0, topLeftY: 0, width: width, height: screen.height)
        let secondRect = Rect(topLeftX: width, topLeftY: 0, width: width, height: screen.height)
        let main = TestMonitor(monitorAppKitNsScreenScreensId: 1, name: "First panel",
                               rect: mainRect, visibleRect: mainRect, isMain: true)
        let second = TestMonitor(monitorAppKitNsScreenScreensId: 2, name: "Second panel",
                                 rect: secondRect, visibleRect: secondRect, isMain: false)
        setMonitorsForTests([main, second])
        config.workspaceSidebar.enabled = true
        config.workspaceSidebar.alwaysExpanded = true
        config.workspaceSidebar.width = 240
        WorkspaceSidebarPanel.refreshAll()
        defer { WorkspaceSidebarPanel.stopEmbeddedPanels(); setMonitorsForTests(nil) }
        let firstPanel = try XCTUnwrap(WorkspaceSidebarPanel.panel(for: workspaceSidebarMonitorScopeId(for: main)))
        let secondPanel = try XCTUnwrap(WorkspaceSidebarPanel.panel(for: workspaceSidebarMonitorScopeId(for: second)))
        // The fake second monitor resolves to the same physical NSScreen in this test.
        secondPanel.setFrameOrigin(CGPoint(x: secondRect.minX, y: secondPanel.frame.minY))
        firstPanel.viewModel.workspaceSidebarVisibleWidth = 480
        secondPanel.viewModel.workspaceSidebarVisibleWidth = 480
        let firstActions = makeWorkspaceSidebarActionsAdapter(viewModel: firstPanel.viewModel, targetMonitorScopeId: firstPanel.monitorScopeId)
        let secondActions = makeWorkspaceSidebarActionsAdapter(viewModel: secondPanel.viewModel, targetMonitorScopeId: secondPanel.monitorScopeId)

        let firstShortRow = WorkspaceSidebarDropTargetFrame(kind: .workspace("first-project-short"), frame: CGRect(x: 245, y: 53, width: 215, height: 36))
        let firstTallRow = WorkspaceSidebarDropTargetFrame(kind: .workspace("first-project-tall"), frame: CGRect(x: 245, y: 140, width: 215, height: 100))
        let secondTallRow = WorkspaceSidebarDropTargetFrame(kind: .workspace("second-project"), frame: CGRect(x: 245, y: 53, width: 215, height: 100))
        let firstPoint = firstPanel.normalizedScreenPoint(fromContent: CGPoint(x: 355, y: 70))
        let secondPoint = secondPanel.normalizedScreenPoint(fromContent: CGPoint(x: 355, y: 70))
        XCTAssertTrue(WorkspaceSidebarPanel.panel(containing: firstPoint) === firstPanel)
        XCTAssertTrue(WorkspaceSidebarPanel.panel(containing: secondPoint) === secondPanel)

        firstActions.setDropTargets([firstShortRow, firstTallRow])
        XCTAssertEqual(workspaceSidebarDropTarget(at: firstPoint)?.kind, firstShortRow.kind)
        secondActions.setDropTargets([secondTallRow])
        XCTAssertEqual(workspaceSidebarDropTarget(at: firstPoint)?.kind, firstShortRow.kind)
        XCTAssertEqual(workspaceSidebarDropTarget(at: secondPoint)?.kind, secondTallRow.kind)
        firstActions.setDropTargets([firstTallRow])
        XCTAssertNil(workspaceSidebarDropTarget(at: firstPoint))
        XCTAssertEqual(workspaceSidebarDropTarget(at: secondPoint)?.kind, secondTallRow.kind)
        firstActions.setDropTargets([firstShortRow])
        secondPanel.resetHiddenSidebarState()
        XCTAssertEqual(workspaceSidebarDropTarget(at: firstPoint)?.kind, firstShortRow.kind)
        XCTAssertNil(workspaceSidebarDropTarget(at: secondPoint))
    }

    func testFrozenWorkspaceWithoutProjectRetentionFieldDecodes() throws {
        let data = try JSONEncoder().encode(FrozenWorkspace(focus.workspace))
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNotNil(legacy.removeValue(forKey: "retainsProjectMembership"))
        let legacyData = try JSONSerialization.data(withJSONObject: legacy)
        let decoded = try JSONDecoder().decode(FrozenWorkspace.self, from: legacyData)
        XCTAssertEqual(decoded.name, focus.workspace.name)
        XCTAssertFalse(decoded.retainsProjectMembership)
    }
}

@MainActor
private final class SidebarTransferFixture: ObservableObject {
    @Published var snapshot = WorkspaceSidebarSnapshot.empty
    var actions: [WorkspaceSidebarAction] = []
    var frames: [WorkspaceSidebarDropTargetFrame] = []

    func refresh() async {
        let state = await buildWorkspaceSidebarModelState()
        var updated = snapshot
        updated.configuration.collapsedWidth = 48
        updated.configuration.expandedWidth = 240
        updated.visibleWidth = 480
        updated.targetMonitorScopeId = workspaceSidebarMonitorScopeId(for: mainMonitor)
        updated.projects = state.projects
        updated.activeProjectId = state.activeProjectId
        updated.workspaces = state.workspaces
        snapshot = updated
    }

    func send(_ action: WorkspaceSidebarAction) {
        actions.append(action)
        if case .selectMonitorScope = action { return }
        handleWorkspaceSidebarAction(action, targetMonitorScopeId: snapshot.targetMonitorScopeId)
    }

    func frame(for workspace: Workspace) throws -> CGRect {
        try XCTUnwrap(frames.first(where: { $0.kind == .workspace(workspace.name) })?.frame)
    }
}

private struct SidebarTransferFixtureView: View {
    @ObservedObject var fixture: SidebarTransferFixture

    var body: some View {
        WorkspaceSidebarView(
            snapshot: fixture.snapshot,
            actions: .init(send: { fixture.send($0) }, setDropTargets: { fixture.frames = $0 })
        )
    }
}
