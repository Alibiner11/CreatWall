@testable import AppBundle
import Common
import XCTest

@MainActor
final class StackWithCommandTest: XCTestCase {
    override func setUp() async throws { setUpWorkspacesForTests() }

    func testEmbeddedCommandsRejectGroupingAndAllowTiling() async throws {
        let root = focus.workspace.rootTilingContainer
        let left = TestWindow.new(id: 1, parent: root)
        _ = TestWindow.new(id: 2, parent: root)
        XCTAssertTrue(left.focusWindow())
        config = embeddedConfiguration(config)

        for command in ["stack-with right", "layout tab-group", "layout h_tab_group", "layout v_tab_group"] {
            let result = try await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin)
            XCTAssertEqual(result.exitCode, 1, command)
        }
        let result = try await parseCommand("layout tab-group v_tiles").cmdOrDie.run(.defaultEnv, .emptyStdin)

        XCTAssertEqual(result.exitCode, 0)
        XCTAssertEqual(root.layoutDescription, .v_tiles([.window(1), .window(2)]))
    }

    func testStackWithRightCreatesTabGroupContainer() async throws {
        let root = Workspace.get(byName: name).rootTilingContainer.apply {
            TestWindow.new(id: 0, parent: $0)
            assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
            TestWindow.new(id: 2, parent: $0)
        }

        try await StackWithCommand(args: StackWithCmdArgs(rawArgs: [], direction: .right)).run(.defaultEnv, .emptyStdin)
        assertEquals(root.layoutDescription, .h_tiles([
            .window(0),
            .v_tab_group([
                .window(2),
                .window(1),
            ]),
        ]))
    }

    func testStackWithLeftSplitsFocusedWindowOutOfTabGroup() async throws {
        let root = Workspace.get(byName: name).rootTilingContainer.apply {
            TilingContainer(parent: $0, adaptiveWeight: 1, .v, .tabGroup, index: INDEX_BIND_LAST).apply {
                TestWindow.new(id: 0, parent: $0)
                assertEquals(TestWindow.new(id: 1, parent: $0).focusWindow(), true)
            }
        }

        try await StackWithCommand(args: StackWithCmdArgs(rawArgs: [], direction: .left)).run(.defaultEnv, .emptyStdin)

        assertEquals(root.layoutDescription, .h_tiles([
            .window(1),
            .window(0),
        ]))
    }
}
