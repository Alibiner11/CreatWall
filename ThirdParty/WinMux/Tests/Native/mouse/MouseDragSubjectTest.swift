@testable import AppBundle
import CoreGraphics
import XCTest

final class MouseDragSubjectTest: XCTestCase {
    func testShouldPromoteWindowDragToTabGroupDrag() {
        XCTAssertTrue(shouldPromoteWindowDragToTabGroupDrag(isOptionPressed: true, isTabbedWindow: true))
        XCTAssertFalse(shouldPromoteWindowDragToTabGroupDrag(isOptionPressed: false, isTabbedWindow: true))
        XCTAssertFalse(shouldPromoteWindowDragToTabGroupDrag(isOptionPressed: true, isTabbedWindow: false))
    }

    func testLayoutTriggerMatchesTheSelectedModifier() {
        let cases: [(WindowDragLayoutTrigger, CGEventFlags)] = [
            (.option, .maskAlternate), (.control, .maskControl), (.shift, .maskShift), (.command, .maskCommand),
        ]
        for (trigger, expectedFlag) in cases {
            XCTAssertFalse(trigger.allowsLayout(with: []))
            for (_, flag) in cases {
                XCTAssertEqual(trigger.allowsLayout(with: flag), flag == expectedFlag)
            }
            XCTAssertTrue(trigger.allowsLayout(with: [expectedFlag, .maskAlphaShift]))
        }
        XCTAssertFalse(WindowDragLayoutTrigger.option.allowsLayout(with: [.maskAlternate, .maskCommand]))
        XCTAssertTrue(WindowDragLayoutTrigger.direct.allowsLayout(with: []))
    }

    @MainActor
    func testLayoutTriggerGatesSurfacePreviewAndRejectsStaleDropAfterKeyRelease() throws {
        setUpWorkspacesForTests()
        config = embeddedConfiguration(config)
        config.windowDragLayoutTrigger = .option
        let root = focus.workspace.rootTilingContainer
        let firstFrame = Rect(topLeftX: 0, topLeftY: 0, width: 200, height: 220)
        let targetFrame = Rect(topLeftX: 220, topLeftY: 0, width: 200, height: 220)
        let source = TestWindow.new(id: 1, parent: root, rect: firstFrame)
        let target = TestWindow.new(id: 2, parent: root, rect: targetFrame)
        let point = targetFrame.center

        func destination(_ modifiers: CGEventFlags) -> WindowDragIntentDestination? {
            currentWindowDragIntentDestination(
                sourceWindow: source, mouseLocation: point, subject: .window, detachOrigin: .window, modifiers: modifiers
            )
        }
        XCTAssertNil(destination([]))
        XCTAssertTrue(isWindowDragIntentKindEnabled(.moveToWorkspace(workspaceName: "other"), modifiers: []))
        XCTAssertFalse(isWindowDragIntentKindEnabled(.moveToWorkspaceZone(workspaceName: "other", zone: .left), modifiers: []))
        let preview = try XCTUnwrap(destination(.maskAlternate))
        XCTAssertEqual(preview.kind, .swap(targetWindowId: target.windowId))
        XCTAssertEqual(preview.dropIntentOverlay?.activeZone, .middle)

        var pending = preview
        pending.dropIntentOverlay = nil
        XCTAssertTrue(setPendingWindowDragIntent(sourceWindowId: source.windowId, sourceSubject: .window,
                                                 detachOrigin: .window, destination: pending))
        XCTAssertNil(destination([]))
        XCTAssertFalse(applyPendingWindowDragIntentIfPossible(mouseLocation: point, modifiers: []))
        XCTAssertNil(pendingWindowDragIntent)
        XCTAssertEqual(root.children, [source, target])

        XCTAssertTrue(setPendingWindowDragIntent(sourceWindowId: source.windowId, sourceSubject: .window,
                                                 detachOrigin: .window, destination: pending))
        XCTAssertTrue(applyPendingWindowDragIntentIfPossible(mouseLocation: point, modifiers: .maskAlternate))
        XCTAssertEqual(root.children, [target, source])
    }

    func testWindowDragFrameGateCoalescesFastSamples() {
        var gate = WindowDragFrameGateCore(minimumInterval: 0.01, settledVelocityThreshold: 100)

        XCTAssertTrue(gate.shouldProcess(point: CGPoint(x: 0, y: 0), timestamp: 10))
        XCTAssertFalse(gate.shouldProcess(point: CGPoint(x: 100, y: 0), timestamp: 10.005))

        XCTAssertEqual(gate.state?.point, CGPoint(x: 0, y: 0))
    }

    func testWindowDragFrameGateTracksVelocityAndSettledState() {
        var gate = WindowDragFrameGateCore(minimumInterval: 0.01, settledVelocityThreshold: 100)

        XCTAssertTrue(gate.shouldProcess(point: CGPoint(x: 0, y: 0), timestamp: 10))
        XCTAssertTrue(gate.shouldProcess(point: CGPoint(x: 30, y: 0), timestamp: 10.02))
        XCTAssertEqual(gate.state?.velocity ?? 0, 1_500, accuracy: 0.001)
        XCTAssertEqual(gate.state?.isSettled, false)

        XCTAssertTrue(gate.shouldProcess(point: CGPoint(x: 31, y: 0), timestamp: 10.04))
        XCTAssertEqual(gate.state?.velocity ?? 0, 50, accuracy: 0.001)
        XCTAssertEqual(gate.state?.isSettled, true)
    }

    func testWindowDragFrameGateForceProcessesSample() {
        var gate = WindowDragFrameGateCore(minimumInterval: 1, settledVelocityThreshold: 100)

        XCTAssertTrue(gate.shouldProcess(point: CGPoint(x: 0, y: 0), timestamp: 10))
        XCTAssertTrue(gate.shouldProcess(point: CGPoint(x: 10, y: 0), timestamp: 10.1, force: true))

        XCTAssertEqual(gate.state?.point, CGPoint(x: 10, y: 0))
    }

    func testResizeGestureCandidateEdgesStayTightToActualFrameEdges() {
        let rect = Rect(topLeftX: 100, topLeftY: 100, width: 500, height: 300)

        XCTAssertEqual(
            resizeGestureCandidateEdges(mouse: CGPoint(x: 592, y: 164), rect: rect),
            ResizeGestureEdges(left: false, right: true, up: false, down: false)
        )
    }

    func testResizeGestureCalibrationCorrectsPendingCornerGuessFromObservedDelta() {
        let baseRect = Rect(topLeftX: 0, topLeftY: 0, width: 400, height: 300)
        var gesture = makeResizeGestureSession(
            windowId: 1,
            baseRect: baseRect,
            observedRect: baseRect,
            mouse: CGPoint(x: 400, y: 20),
            edges: ResizeGestureEdges(left: false, right: true, up: true, down: false),
            timestamp: 10,
        ).orDie()

        gesture.calibrate(
            observedRect: Rect(topLeftX: 0, topLeftY: 0, width: 450, height: 300),
            mouse: CGPoint(x: 450, y: 20),
            timestamp: 10.1,
        )

        XCTAssertEqual(gesture.edges, ResizeGestureEdges(left: false, right: true, up: false, down: false))
        let predicted = gesture.predictedRect(mouse: CGPoint(x: 460, y: 60))
        XCTAssertEqual(predicted.width, 460)
        XCTAssertEqual(predicted.height, 300)
    }

    func testMouseInteractionHiddenIdsStayHiddenUntilSessionRestore() {
        XCTAssertEqual(
            nextMouseInteractionHiddenWindowIds(activeWindowId: 1, currentlyHidden: [], discovered: [2, 3]),
            [2, 3]
        )
        XCTAssertEqual(
            nextMouseInteractionHiddenWindowIds(activeWindowId: 1, currentlyHidden: [2, 3], discovered: []),
            [2, 3]
        )
        XCTAssertEqual(
            nextMouseInteractionHiddenWindowIds(activeWindowId: 2, currentlyHidden: [2, 3], discovered: [4]),
            [3, 4]
        )
    }
}
