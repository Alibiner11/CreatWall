@testable import AppBundle
import AppKit
import Common
import XCTest

@MainActor
final class ExistingWorkspaceTilingTest: XCTestCase {
    override func setUp() async throws { setUpWorkspacesForTests() }

    func testTileShortcutPromotesFloatingWindow() async throws {
        let workspace = Workspace.get(byName: "1")
        let window = TestWindow.new(id: 1, parent: workspace, rect: Rect(topLeftX: 30, topLeftY: 40, width: 350, height: 250))
        let editor = WinMuxHostPreferences(url: defaultConfigUrl, reload: { _ in true })
        let action = try XCTUnwrap(editor.shortcuts.first { $0.id == "tiles" })
        let result = try await parseCommand(action.command).cmdOrDie.run(CmdEnv(windowId: window.windowId), .emptyStdin)
        XCTAssertEqual(result.exitCode, 0)
        XCTAssertTrue(window.parent is TilingContainer)
        XCTAssertEqual(window.lastFloatingSize, CGSize(width: 350, height: 250))
    }

    func testTilesSelectedExistingWindowsWithoutChangingNewWindowPolicyOrOtherWindows() {
        config.automaticallyTileNewWindows = false
        let workspace = Workspace.get(byName: "1")
        let floating = TestWindow.new(id: 1, parent: workspace)
        let tiled = TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        let excluded = TestWindow.new(id: 3, parent: workspace)
        let otherWorkspace = Workspace.get(byName: "2")
        let other = TestWindow.new(id: 4, parent: otherWorkspace)
        let closed = TestWindow.new(id: 5, parent: workspace)
        closed.unbindFromParent()
        let size = CGSize(width: 350, height: 250)

        let count = tileExistingWorkspaceWindows([floating, tiled, other, closed], in: workspace, floatingSizes: [1: size])

        XCTAssertEqual(count, 2)
        XCTAssertTrue(floating.parent === workspace.rootTilingContainer)
        XCTAssertTrue(tiled.parent === workspace.rootTilingContainer)
        XCTAssertEqual(floating.lastFloatingSize, size)
        XCTAssertTrue(excluded.isFloating)
        XCTAssertTrue(other.parent === otherWorkspace)
        XCTAssertFalse(closed.isBound)
        XCTAssertFalse(config.automaticallyTileNewWindows)
    }

    func testExistingTabGroupBecomesVisibleTilesAndNativeFullscreenFlagIsNotRequired() {
        let workspace = Workspace.get(byName: "1")
        workspace.rootTilingContainer.layout = .tabGroup
        let first = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let second = TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        first.isFullscreen = true

        XCTAssertEqual(tileExistingWorkspaceWindows([first, second], in: workspace, floatingSizes: [:]), 2)

        XCTAssertEqual(workspace.rootTilingContainer.layout, .tiles)
        XCTAssertFalse(first.isFullscreen)
        XCTAssertTrue(first.parent === workspace.rootTilingContainer)
        XCTAssertTrue(second.parent === workspace.rootTilingContainer)
    }

    func testEmptySelectionDoesNotChangeExistingLayout() {
        let workspace = Workspace.get(byName: "1")
        workspace.rootTilingContainer.layout = .tabGroup
        _ = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)

        XCTAssertEqual(tileExistingWorkspaceWindows([], in: workspace, floatingSizes: [:]), 0)
        XCTAssertEqual(workspace.rootTilingContainer.layout, .tabGroup)
    }
}
