@testable import AppBundle
import AppKit
import Common
import XCTest

@MainActor final class FreeWindowLayoutTest: XCTestCase {
    override func setUp() async throws { setUpWorkspacesForTests() }

    func testForceTilingDefaultsOffEvenWithLegacyAutomaticTilingConfig() {
        let parsed = parseConfig("automatically-tile-new-windows = true")
        XCTAssertTrue(parsed.errors.isEmpty)
        XCTAssertTrue(parsed.config.automaticallyTileNewWindows)
        XCTAssertFalse(parsed.config.forceTiling)
    }

    func testFreeModeRetainsNativeFramesForWindowsAlreadyInTilingTree() async throws {
        config.forceTiling = false
        let workspace = focus.workspace
        let firstRect = Rect(topLeftX: 80, topLeftY: 90, width: 420, height: 310)
        let secondRect = Rect(topLeftX: 510, topLeftY: 150, width: 360, height: 290)
        let first = TestWindow.new(id: 801, parent: workspace.rootTilingContainer, rect: firstRect)
        let second = TestWindow.new(id: 802, parent: workspace.rootTilingContainer, rect: secondRect)
        try await workspace.layoutWorkspace()
        let firstActual = try await first.getAxRect(), secondActual = try await second.getAxRect()
        XCTAssertEqual(firstActual, firstRect)
        XCTAssertEqual(secondActual, secondRect)
        let resized = Rect(topLeftX: 130, topLeftY: 180, width: 630, height: 420)
        first.setAxFrame(resized.topLeftCorner, resized.size)
        try await workspace.layoutWorkspace()
        let afterResize = try await first.getAxRect()
        XCTAssertEqual(afterResize, resized)
        XCTAssertTrue(first.parent === workspace.rootTilingContainer)
    }

    func testOneShotTilingDoesNotReenableEnforcementOnNextRefresh() async throws {
        config.forceTiling = false
        let workspace = focus.workspace
        let original = Rect(topLeftX: 80, topLeftY: 90, width: 420, height: 310)
        let first = TestWindow.new(id: 803, parent: workspace, rect: original)
        let second = TestWindow.new(id: 804, parent: workspace, rect: original)
        XCTAssertEqual(tileExistingWorkspaceWindows([first, second], in: workspace, floatingSizes: [:]), 2)
        try await workspace.layoutWorkspace()
        let arranged = try await first.getAxRect()
        XCTAssertNotEqual(arranged, original)
        XCTAssertFalse(workspace.explicitTilingRequested)
        let userFrame = Rect(topLeftX: 130, topLeftY: 180, width: 630, height: 420)
        first.setAxFrame(userFrame.topLeftCorner, userFrame.size)
        try await workspace.layoutWorkspace()
        let actual = try await first.getAxRect()
        XCTAssertEqual(actual, userFrame)
        XCTAssertFalse(config.forceTiling)
    }

    func testEnforcementCanBeTurnedOffWithoutDestroyingTilingTree() async throws {
        config.forceTiling = true
        let workspace = focus.workspace
        let window = TestWindow.new(id: 805, parent: workspace.rootTilingContainer,
            rect: Rect(topLeftX: 80, topLeftY: 90, width: 420, height: 310))
        try await workspace.layoutWorkspace()
        let tiled = try await window.getAxRect()
        config.forceTiling = false
        let userFrame = Rect(topLeftX: 160, topLeftY: 110, width: 470, height: 350)
        window.setAxFrame(userFrame.topLeftCorner, userFrame.size)
        try await workspace.layoutWorkspace()
        let free = try await window.getAxRect()
        XCTAssertNotEqual(tiled, userFrame)
        XCTAssertEqual(free, userFrame)
        XCTAssertTrue(window.parent === workspace.rootTilingContainer)
    }
    func testForceTilingIncludesNewWindowsEvenWithAutomaticPolicyOff() {
        config.forceTiling = true
        config.automaticallyTileNewWindows = false
        let workspace = focus.workspace
        let window = TestWindow.new(id: 806, parent: workspace)
        XCTAssertTrue(bindingDataForNewRegularWindow(workspace, window: window).parent === workspace.rootTilingContainer)
    }

    func testAuthoritativeEmptyTabCaptureDoesNotReuseParkedNativeFrame() async throws {
        config.forceTiling = false
        config.windowTabs.enabled = true
        let workspace = focus.workspace
        let group = workspace.rootTilingContainer
        group.layout = .tabGroup
        let visibleFrame = Rect(topLeftX: 200, topLeftY: 140, width: 500, height: 360)
        group.lastAppliedLayoutPhysicalRect = visibleFrame
        let parked = TestWindow.new(id: 807, parent: group,
            rect: Rect(topLeftX: 4000, topLeftY: 4000, width: 500, height: 330))
        _ = TestWindow.new(id: 808, parent: group,
            rect: Rect(topLeftX: 4000, topLeftY: 4000, width: 500, height: 330))
        parked.markAsMostRecentChild()
        XCTAssertTrue(group.usesWindowTabBehavior)
        try await workspace.layoutWorkspace(freeTabFrames: [:])
        XCTAssertEqual(group.lastAppliedLayoutPhysicalRect, visibleFrame)
        let restored = try await parked.getAxRect()
        XCTAssertLessThan(try XCTUnwrap(restored).topLeftX, 1000)
        XCTAssertLessThan(try XCTUnwrap(restored).topLeftY, 1000)
    }

}
