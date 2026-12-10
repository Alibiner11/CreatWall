@testable import AppBundle
import AppKit
import Common
import XCTest

final class AxRefreshFastPathTest: XCTestCase {
    @MainActor
    func testFocusedWindowChangedSkipsFullRefreshBarrier() async throws {
        let (first, second) = setUpFocusScenario()
        var refreshCount = 0
        var normalizeCount = 0
        setBlockingRefreshOverridesForTests(
            refresh: { refreshCount += 1 },
            normalizeLayoutReason: { normalizeCount += 1 }
        )

        _ = first.focusWindow()
        TestApp.shared.focusedWindow = second

        try await runRefreshSessionBlocking(.ax(kAXFocusedWindowChangedNotification as String))

        XCTAssertEqual(focus.windowOrNil?.windowId, second.windowId)
        XCTAssertEqual(refreshCount, 0)
        XCTAssertEqual(normalizeCount, 0)
    }

    @MainActor
    func testAppActivationSkipsFullRefreshBarrier() async throws {
        let (first, second) = setUpFocusScenario()
        var refreshCount = 0
        var normalizeCount = 0
        setBlockingRefreshOverridesForTests(
            refresh: { refreshCount += 1 },
            normalizeLayoutReason: { normalizeCount += 1 }
        )

        _ = first.focusWindow()
        TestApp.shared.focusedWindow = second

        try await runRefreshSessionBlocking(.globalObserver(NSWorkspace.didActivateApplicationNotification.rawValue))

        XCTAssertEqual(focus.windowOrNil?.windowId, second.windowId)
        XCTAssertEqual(refreshCount, 0)
        XCTAssertEqual(normalizeCount, 0)
    }

    func testFocusOnlyEventsCanReuseLastAppliedWindowFrames() {
        XCTAssertTrue(RefreshSessionEvent.ax(kAXFocusedWindowChangedNotification as String).canReuseLastAppliedWindowFrames)
        XCTAssertTrue(RefreshSessionEvent.globalObserver(NSWorkspace.didActivateApplicationNotification.rawValue).canReuseLastAppliedWindowFrames)
        XCTAssertFalse(RefreshSessionEvent.ax(kAXMovedNotification as String).canReuseLastAppliedWindowFrames)
    }

    @MainActor
    func testWindowCreatedStillRunsFullRefreshBarrier() async throws {
        _ = setUpFocusScenario()
        var refreshCount = 0
        var normalizeCount = 0
        setBlockingRefreshOverridesForTests(
            refresh: { refreshCount += 1 },
            normalizeLayoutReason: { normalizeCount += 1 }
        )

        try await runRefreshSessionBlocking(.ax(kAXWindowCreatedNotification as String))

        XCTAssertEqual(refreshCount, 1)
        XCTAssertEqual(normalizeCount, 1)
    }

    @MainActor
    func testNewNativeFocusedWindowIsAdoptedAfterRegistration() async throws {
        let (first, _) = setUpFocusScenario()
        XCTAssertTrue(first.focusWindow())
        TestApp.shared.focusedWindow = first
        let workspace = focus.workspace
        var created: TestWindow?
        setBlockingRefreshOverridesForTests(refresh: {
            let window = TestWindow.new(id: 3, parent: workspace)
            created = window
            TestApp.shared.focusedWindow = window
        })

        try await runRefreshSessionBlocking(.ax(kAXWindowCreatedNotification as String))

        let window = try XCTUnwrap(created)
        XCTAssertTrue(focus.windowOrNil === window)
        XCTAssertTrue(TestApp.shared.focusedWindow === window)
    }

    @MainActor
    func testBackgroundWindowCreationKeepsForegroundWindow() async throws {
        let (first, _) = setUpFocusScenario()
        XCTAssertTrue(first.focusWindow())
        TestApp.shared.focusedWindow = first
        let workspace = focus.workspace
        var created: TestWindow?
        setBlockingRefreshOverridesForTests(refresh: {
            created = TestWindow.new(id: 3, parent: workspace)
        })

        try await runRefreshSessionBlocking(.ax(kAXWindowCreatedNotification as String))

        XCTAssertNotNil(created)
        XCTAssertTrue(focus.windowOrNil === first)
        XCTAssertTrue(TestApp.shared.focusedWindow === first)
    }

    @MainActor
    func testDeminiaturizedWindowIsAdoptedAfterRebinding() async throws {
        let (first, restored) = setUpFocusScenario()
        XCTAssertTrue(restored.focusWindow())
        updateFocusCache(restored)
        restored.rememberMacOsLayoutOrigin(detachFromWorkspace: true)
        restored.bind(to: macosMinimizedWindowsContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        XCTAssertTrue(first.focusWindow())
        TestApp.shared.focusedWindow = restored
        setBlockingRefreshOverridesForTests(refresh: {})

        try await runRefreshSessionBlocking(.ax(kAXWindowDeminiaturizedNotification as String))

        XCTAssertTrue(restored.participatesInWorkspaceFocus)
        XCTAssertTrue(focus.windowOrNil === restored)
        XCTAssertTrue(TestApp.shared.focusedWindow === restored)
    }

    @MainActor
    func testBlockingRefreshDoesNotOverwriteNewerNativeFocus() async throws {
        let (first, logicalTarget) = setUpFocusScenario()
        let newNativeTarget = TestWindow.new(id: 3, parent: focus.workspace)
        XCTAssertTrue(first.focusWindow())
        TestApp.shared.focusedWindow = first
        setBlockingRefreshOverridesForTests(refresh: {}, normalizeLayoutReason: {
            XCTAssertTrue(logicalTarget.focusWindow())
            TestApp.shared.focusedWindow = newNativeTarget
        })

        try await runRefreshSessionBlocking(.ax(kAXResizedNotification as String))

        XCTAssertTrue(TestApp.shared.focusedWindow === newNativeTarget)
    }

    @MainActor
    func testNativeMinimizeRefreshKeepsActiveAdjacentEmptyWorkspaceForReuse() async throws {
        setUpWorkspacesForTests()
        TrayMenuModel.shared.isEnabled = true
        config.automaticallyUnhideMacosHiddenApps = true
        appForTests = TestApp.shared
        setBlockingRefreshOverridesForTests(refresh: {})

        let survivingWorkspace = Workspace.get(byName: "1")
        survivingWorkspace.markAsAutomaticallyNamed()
        _ = TestWindow.new(id: 1, parent: survivingWorkspace.rootTilingContainer)

        let minimizedWorkspace = Workspace.get(byName: "2")
        minimizedWorkspace.markAsAutomaticallyNamed()
        let minimizedWindow = TestWindow.new(id: 2, parent: minimizedWorkspace.rootTilingContainer)
        _ = minimizedWorkspace.focusWorkspace()
        TestApp.shared.focusedWindow = minimizedWindow
        minimizedWindow.nativeIsMacosMinimized = true

        try await runRefreshSessionBlocking(.ax("native-minimize"), layoutWorkspaces: false)

        XCTAssertNotNil(Workspace.existing(byName: minimizedWorkspace.name))
        XCTAssertEqual(workspaceDefaultDisplayName(minimizedWorkspace.name), "Desktop Space 2")
        XCTAssertTrue(
            getOrCreateAdjacentBlankWorkspace(
                projectId: minimizedWorkspace.projectId,
                monitor: minimizedWorkspace.workspaceMonitor,
            ) === minimizedWorkspace
        )
        XCTAssertTrue(minimizedWindow.parent === macosMinimizedWindowsContainer)
        XCTAssertEqual(minimizedWindow.layoutReason, .macos(prevParentKind: .tilingContainer, prevWorkspaceName: nil))
    }

    @MainActor
    private func setUpFocusScenario() -> (TestWindow, TestWindow) {
        setUpWorkspacesForTests()
        TrayMenuModel.shared.isEnabled = true
        appForTests = TestApp.shared
        let workspace = focus.workspace
        let first = TestWindow.new(
            id: 1,
            parent: workspace.rootTilingContainer,
            rect: Rect(topLeftX: 0, topLeftY: 0, width: 800, height: 600)
        )
        let second = TestWindow.new(
            id: 2,
            parent: workspace.rootTilingContainer,
            rect: Rect(topLeftX: 800, topLeftY: 0, width: 800, height: 600)
        )
        return (first, second)
    }
}
