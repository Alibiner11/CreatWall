import AppKit
@testable import AppBundle
import XCTest
import Combine

extension TreeNodeTest {
    func testSidebarNativeEditingAndPinnedHoverPreserveParallelWidth() async throws {
        _ = NSApplication.shared
        config.workspaceSidebar.enabled = true
        config.workspaceSidebar.width = 240
        config.workspaceSidebar.alwaysExpanded = false
        TrayMenuModel.shared.isEnabled = true
        WorkspaceSidebarPanel.refreshAll()
        let panel = try XCTUnwrap(WorkspaceSidebarPanel.visiblePanels.first)
        defer { WorkspaceSidebarPanel.stopEmbeddedPanels(); TrayMenuModel.shared.isEnabled = false }
        panel.viewModel.isWorkspaceSidebarExpanded = true
        panel.viewModel.workspaceSidebarVisibleWidth = 480
        panel.prepareForInlineTextEditing()
        XCTAssertEqual(panel.viewModel.workspaceSidebarVisibleWidth, 480,
                       "Search focus after the split-width update must not reset the native panel to one column")
        config.workspaceSidebar.alwaysExpanded = true
        panel.viewModel.workspaceSidebarVisibleWidth = 480
        panel.handleHoverExit(collapsedWidth: 240)
        XCTAssertEqual(panel.viewModel.workspaceSidebarVisibleWidth, 480)
        panel.viewModel.workspaceSidebarVisibleWidth = 480
        panel.refresh()
        XCTAssertEqual(panel.viewModel.workspaceSidebarVisibleWidth, 480)
        try await Task.sleep(for: .milliseconds(180))
    }
}


extension TreeNodeTest {
    func testSidebarMenuTrackingIsSynchronousOwnedAndProtectsSubmenus() async throws {
        _ = NSApplication.shared
        config.workspaceSidebar.enabled = true
        config.workspaceSidebar.width = 240
        config.workspaceSidebar.alwaysExpanded = false
        TrayMenuModel.shared.isEnabled = true
        WorkspaceSidebarPanel.refreshAll()
        let panel = try XCTUnwrap(WorkspaceSidebarPanel.visiblePanels.first)
        defer { WorkspaceSidebarPanel.stopEmbeddedPanels(); TrayMenuModel.shared.isEnabled = false }
        panel.setFrameOrigin(NSPoint(x: NSEvent.mouseLocation.x - 4, y: 0))
        panel.viewModel.workspaceSidebarVisibleWidth = 480
        panel.viewModel.isWorkspaceSidebarExpanded = true
        XCTAssertTrue(panel.isMouseInsideVisibleRegion())
        let root = NSMenu(), submenu = NSMenu(), unrelated = NSMenu()
        let center = NotificationCenter.default
        panel.pendingCollapse = DispatchWorkItem {}
        center.post(name: NSMenu.didBeginTrackingNotification, object: root)
        XCTAssertEqual(panel.menuTrackingDepth, 1, "The native notification must acquire the lock before returning")
        XCTAssertNil(panel.pendingCollapse)
        XCTAssertEqual(panel.viewModel.workspaceSidebarVisibleWidth, 480)
        // Let the old asynchronous implementation catch up so the remaining assertions
        // distinguish menu ownership, rather than only measuring task scheduling.
        await Task.yield()
        center.post(name: NSMenu.didEndTrackingNotification, object: unrelated)
        await Task.yield()
        XCTAssertEqual(panel.menuTrackingDepth, 1, "An unrelated menu must not release this panel's lock")
        panel.setFrameOrigin(NSPoint(x: NSEvent.mouseLocation.x + 600, y: 0))
        XCTAssertFalse(panel.isMouseInsideVisibleRegion())
        center.post(name: NSMenu.didBeginTrackingNotification, object: submenu)
        await Task.yield()
        XCTAssertEqual(panel.menuTrackingDepth, 2, "A child menu belongs to the open interaction outside the sidebar")
        panel.updateMousePassthrough()
        XCTAssertFalse(panel.ignoresMouseEvents)
        panel.handleHoverExit(collapsedWidth: 0)
        XCTAssertNil(panel.pendingCollapse)
        center.post(name: NSMenu.didEndTrackingNotification, object: submenu)
        await Task.yield()
        XCTAssertEqual(panel.menuTrackingDepth, 1)
        center.post(name: NSMenu.didEndTrackingNotification, object: root)
        await Task.yield()
        XCTAssertEqual(panel.menuTrackingDepth, 0)
        XCTAssertTrue(panel.isMenuTrackingOrInGracePeriod())
        panel.menuTrackingGraceUntil = .distantPast
        panel.updateMousePassthrough()
        XCTAssertTrue(panel.ignoresMouseEvents, "Normal outside-pointer passthrough must return after the menu ends")

    }

    func testSidebarPassiveHoverRequiresDwellAndExitCancelsIt() async throws {
        _ = NSApplication.shared
        config.workspaceSidebar.enabled = true
        config.workspaceSidebar.width = 240
        config.workspaceSidebar.autoHide = true
        config.workspaceSidebar.alwaysExpanded = false
        TrayMenuModel.shared.isEnabled = true
        WorkspaceSidebarPanel.refreshAll()
        let panel = try XCTUnwrap(WorkspaceSidebarPanel.visiblePanels.first)
        defer { WorkspaceSidebarPanel.stopEmbeddedPanels(); TrayMenuModel.shared.isEnabled = false }
        panel.setFrameOrigin(NSPoint(x: NSEvent.mouseLocation.x - 4, y: 0))
        panel.cancelExpansionWork()
        panel.viewModel.workspaceSidebarVisibleWidth = 0
        panel.viewModel.isWorkspaceSidebarExpanded = false
        XCTAssertTrue(panel.isMouseDeepEnoughToExpand())
        panel.handleHoverEnter(expandedWidth: 240, collapsedWidth: 0)
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertFalse(panel.viewModel.isWorkspaceSidebarExpanded, "A brief edge pass must not open the sidebar")
        panel.handleHoverExit(collapsedWidth: 0)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertFalse(panel.viewModel.isWorkspaceSidebarExpanded, "Leaving must cancel pending expansion")
        panel.handleHoverEnter(expandedWidth: 240, collapsedWidth: 0)
        try await Task.sleep(for: .milliseconds(460))
        XCTAssertTrue(panel.viewModel.isWorkspaceSidebarExpanded, "A continuous dwell must still open it")
    }
}


extension TreeNodeTest {
    func testSidebarPointerActivityDoesNotRepublishMenuSource() async throws {
        _ = NSApplication.shared
        config.workspaceSidebar.enabled = true
        config.workspaceSidebar.width = 240
        TrayMenuModel.shared.isEnabled = true
        WorkspaceSidebarPanel.refreshAll()
        let panel = try XCTUnwrap(WorkspaceSidebarPanel.visiblePanels.first)
        defer { WorkspaceSidebarPanel.stopEmbeddedPanels(); TrayMenuModel.shared.isEnabled = false }
        for alwaysExpanded in [false, true] {
            config.workspaceSidebar.alwaysExpanded = alwaysExpanded
            for width: CGFloat in [240, 480] {
                panel.cancelExpansionWork()
                panel.viewModel.workspaceSidebarVisibleWidth = width
                panel.viewModel.isWorkspaceSidebarExpanded = true
                panel.setFrameOrigin(NSPoint(x: NSEvent.mouseLocation.x - 4, y: 0))
                let menu = NSMenu()
                NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: menu)
                XCTAssertEqual(panel.menuTrackingDepth, 1)
                var writes = 0
                var expansionNotifications = 0
                let observation = panel.viewModel.objectWillChange.sink { writes += 1 }
                let token = NotificationCenter.default.addObserver(forName: workspaceSidebarWillExpandNotification, object: panel, queue: nil) { _ in expansionNotifications += 1 }
                for _ in 0..<5 { panel.updateHoverStateFromMousePosition() }
                panel.setFrameOrigin(NSPoint(x: NSEvent.mouseLocation.x + 600, y: 0))
                for _ in 0..<5 { panel.updateHoverStateFromMousePosition() }
                XCTAssertEqual(writes, 0, "Pointer movement must not republish the SwiftUI context-menu source while native tracking is active")
                XCTAssertEqual(expansionNotifications, 0)
                XCTAssertEqual(panel.viewModel.workspaceSidebarVisibleWidth, width)
                XCTAssertFalse(panel.ignoresMouseEvents)
                observation.cancel()
                NotificationCenter.default.removeObserver(token)
                NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: menu)
                panel.menuTrackingGraceUntil = .distantPast
            }
        }
    }
}
