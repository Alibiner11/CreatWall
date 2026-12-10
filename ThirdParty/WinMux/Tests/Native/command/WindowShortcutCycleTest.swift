@testable import AppBundle
import Common
import XCTest

@MainActor
final class WindowShortcutCycleTest: XCTestCase {
    override func setUp() async throws {
        setUpWorkspacesForTests()
        config.forceTiling = false
    }

    func testFocusFollowsClockwiseGridAndWraps() async throws {
        let workspace = focus.workspace
        let topLeft = window(32, workspace, 0, 0)
        _ = window(24, workspace, 420, 350)
        _ = window(13, workspace, 420, 0)
        _ = window(41, workspace, 0, 350)
        XCTAssertTrue(topLeft.focusWindow())
        for id: UInt32 in [13, 24, 41, 32] {
            try await run("focus next")
            XCTAssertEqual(focus.windowOrNil?.windowId, id)
        }
    }

    func testFreeMoveExchangesPositionsAndRetainsCurrentFocus() async throws {
        let workspace = focus.workspace
        let first = window(10, workspace, 0, 0)
        let second = window(20, workspace, 420, 0)
        XCTAssertTrue(first.focusWindow())
        for (firstX, secondX): (CGFloat, CGFloat) in [(420, 0), (0, 420)] {
            try await run("move next")
            let firstFrame = try await first.getAxRect()
            let secondFrame = try await second.getAxRect()
            XCTAssertEqual(firstFrame?.minX, firstX)
            XCTAssertEqual(secondFrame?.minX, secondX)
            XCTAssertTrue(focus.windowOrNil === first)
        }
    }

    func testAutoJoinCreatesSharedSplitWithNearestVisibleWindow() async throws {
        let workspace = focus.workspace
        let current = window(30, workspace, 0, 0)
        let nearest = window(20, workspace, 420, 0)
        let farther = window(10, workspace, 0, 520)
        XCTAssertTrue(current.focusWindow())
        try await run("join-with auto")
        let split = try XCTUnwrap(current.parent as? TilingContainer)
        XCTAssertTrue(nearest.parent === split)
        XCTAssertEqual(split.layout, .tiles)
        XCTAssertEqual(split.orientation, .v)
        XCTAssertTrue(farther.parent === workspace)
        let joinedSourceFrame = try await current.getAxRect()
        let joinedTargetFrame = try await nearest.getAxRect()
        let unaffectedFrame = try await farther.getAxRect()
        XCTAssertEqual(joinedSourceFrame, Rect(topLeftX: 420, topLeftY: 0, width: 360, height: 150))
        XCTAssertEqual(joinedTargetFrame, Rect(topLeftX: 420, topLeftY: 150, width: 360, height: 150))
        XCTAssertEqual(unaffectedFrame, Rect(topLeftX: 0, topLeftY: 520, width: 360, height: 300))
        XCTAssertTrue(focus.windowOrNil === current)
    }

    func testSingleRowSkipsNativeMinimizedHiddenAndOtherWorkspaces() async throws {
        let workspace = focus.workspace
        let left = window(30, workspace, 0, 0)
        let middle = window(20, workspace, 400, 10)
        let right = window(10, workspace, 780, 0)
        let minimized = window(40, workspace, 40, 0)
        minimized.nativeIsMacosMinimized = true
        let hidden = window(50, workspace, 60, 0)
        hidden.bind(to: workspace.macOsNativeHiddenAppsWindowsContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        _ = window(60, Workspace.get(byName: "off-workspace"), 90, 0)
        XCTAssertTrue(left.focusWindow())
        for expected in [middle, right, left] {
            try await run("focus next")
            XCTAssertTrue(focus.windowOrNil === expected)
        }
    }

    func testSingleColumnFollowsTopToBottomAndWraps() async throws {
        let workspace = focus.workspace
        let bottom = window(11, workspace, 0, 680)
        let top = window(33, workspace, 10, 0)
        let middle = window(22, workspace, 0, 340)
        XCTAssertTrue(top.focusWindow())
        for expected in [middle, bottom, top] {
            try await run("focus next")
            XCTAssertTrue(focus.windowOrNil === expected)
        }
    }

    func testForcedMoveSwapsNestedSlotsAndKeepsActiveTab() async throws {
        config.forceTiling = true
        config.windowTabs.enabled = true
        let workspace = focus.workspace
        let root = workspace.rootTilingContainer
        let left = TilingContainer.newVTiles(parent: root, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        let right = TilingContainer.newVTiles(parent: root, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        let group = TilingContainer(parent: left, adaptiveWeight: 1, .h, .tabGroup, index: INDEX_BIND_LAST)
        let inactive = TestWindow.new(id: 90, parent: group)
        let active = TestWindow.new(id: 70, parent: group)
        _ = TestWindow.new(id: 100, parent: left)
        let topRight = TestWindow.new(id: 10, parent: right)
        _ = TestWindow.new(id: 20, parent: right)
        XCTAssertTrue(active.focusWindow())
        try await workspace.layoutWorkspace()

        try await run("move next")
        XCTAssertTrue(group.parent === right)
        XCTAssertTrue(topRight.parent === left)
        XCTAssertEqual(group.children, [inactive, active])
        XCTAssertTrue(group.tabActiveWindow === active)
        XCTAssertTrue(focus.windowOrNil === active)

        try await workspace.layoutWorkspace()
        try await run("focus next")
        XCTAssertEqual(focus.windowOrNil?.windowId, 20)
    }

    func testFreeMoveExchangesGroupShellAndPlainWindowSlots() async throws {
        config.windowTabs.enabled = true
        let workspace = focus.workspace
        let group = TilingContainer(parent: workspace.rootTilingContainer, adaptiveWeight: 1, .v, .tabGroup, index: INDEX_BIND_LAST)
        let shell = Rect(topLeftX: 10, topLeftY: 30, width: 420, height: 340)
        let tabFrame = shell.insetBy(left: windowTabGroupShellHorizontalInset(), right: windowTabGroupShellHorizontalInset(),
                                    top: resolvedWindowTabBarHeight() + windowTabGroupShellTopInset(), bottom: windowTabGroupShellBottomInset())
        let inactive = TestWindow.new(id: 1, parent: group, rect: tabFrame)
        let active = TestWindow.new(id: 2, parent: group, rect: tabFrame)
        let plain = window(3, workspace, 500, 30)
        let plainFrame = try await plain.getAxRect()
        XCTAssertTrue(active.focusWindow())
        try await run("move next")

        let newPlainFrame = try await plain.getAxRect()
        let newActiveFrame = try await active.getAxRect()
        let newInactiveFrame = try await inactive.getAxRect()
        XCTAssertEqual(newPlainFrame, shell)
        XCTAssertEqual(newActiveFrame.map(windowTabGroupFrameRect), plainFrame)
        XCTAssertEqual(newInactiveFrame, tabFrame)
        XCTAssertEqual(group.children, [inactive, active])
        XCTAssertTrue(focus.windowOrNil === active)
    }

    private func window(_ id: UInt32, _ workspace: Workspace, _ x: CGFloat, _ y: CGFloat) -> TestWindow {
        TestWindow.new(id: id, parent: workspace, rect: Rect(topLeftX: x, topLeftY: y, width: 360, height: 300))
    }

    private func run(_ script: String, file: StaticString = #filePath, line: UInt = #line) async throws {
        guard case .cmd(let command) = parseCommand(script) else {
            XCTFail("Could not parse \(script)", file: file, line: line)
            throw CocoaError(.featureUnsupported)
        }
        let result = try await command.run(.defaultEnv, .emptyStdin)
        XCTAssertEqual(result.exitCode, 0, result.stderr.joined(separator: "\n"), file: file, line: line)
    }
}
