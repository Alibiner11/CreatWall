import AppKit
@testable import AppBundle
import Common
import os
import XCTest

@MainActor
final class WorkspaceVisibilityRefreshTest: XCTestCase {
    override func setUp() async throws { setUpWorkspacesForTests() }

    func testDelayedVisibleLayoutCannotWriteFramesOrFocusAfterAnotherWorkspaceBecomesVisible() async throws {
        config.forceTiling = false
        config.windowTabs.enabled = true
        let source = focus.workspace
        source.rootTilingContainer.layout = .tabGroup
        let window = DelayedFrameWindow(parent: source.rootTilingContainer)
        TestWindow.new(id: 12732, parent: source.rootTilingContainer)
        window.markAsMostRecentChild()
        XCTAssertTrue(source.rootTilingContainer.usesWindowTabBehavior)

        let start = Workspace.get(byName: "visibility-start")
        let startWindow = TestWindow.new(id: 12734, parent: start)
        XCTAssertTrue(startWindow.focusWindow())
        let destination = Workspace.get(byName: "visibility-destination")
        let destinationWindow = TestWindow.new(id: 12733, parent: destination)
        let olderSession = Task {
            try await runLightSession(.menuBarButton, .forceRun, shouldSchedulePostRefresh: false) {
                XCTAssertTrue(window.focusWindow())
            }
        }
        try await window.readStarted.await()
        do {
            try await runLightSession(.menuBarButton, .forceRun, shouldSchedulePostRefresh: false) {
                XCTAssertTrue(destinationWindow.focusWindow())
            }
        } catch {
            await window.finishRead.signalToAll()
            _ = await olderSession.result
            throw error
        }
        XCTAssertTrue(mainMonitor.activeWorkspace === destination)
        XCTAssertFalse(source.isVisible)
        XCTAssertEqual(window.frameWrites, 0)
        XCTAssertEqual(window.nativeFocusRequests, 0)
        await window.finishRead.signalToAll()
        try await olderSession.value
        XCTAssertTrue(mainMonitor.activeWorkspace === destination)
        XCTAssertEqual(window.frameWrites, 0, "The older visible layout wrote to a now-inactive workspace")
        XCTAssertEqual(window.nativeFocusRequests, 0, "The older session raised a window from a now-inactive workspace")
    }

    func testSupersededParkingJobCannotWriteWhenNativeQueueUnblocks() async throws {
        let queueStarted = expectation(description: "AX worker thread started")
        let workerBlocked = expectation(description: "Earlier AX operation is holding the worker")
        let finishEarlierOperation = DispatchSemaphore(value: 0)
        let writes = OSAllocatedUnfairLock(initialState: [String]())
        let thread = Thread {
            let port = Port()
            RunLoop.current.add(port, forMode: .default)
            queueStarted.fulfill()
            CFRunLoopRun()
            RunLoop.current.remove(port, forMode: .default)
        }
        thread.start()
        defer { thread.runInLoopAsync { _ in CFRunLoopStop(CFRunLoopGetCurrent()) } }
        await fulfillment(of: [queueStarted], timeout: 2)
        thread.runInLoopAsync { _ in
            workerBlocked.fulfill()
            _ = finishEarlierOperation.wait(timeout: .now() + 3)
        }
        await fulfillment(of: [workerBlocked], timeout: 2)

        let parkingJob = RunLoopJob()
        let park = Task {
            try await thread.runInLoop(job: parkingJob) { _ in writes.withLock { $0.append("park") } }
        }
        await Task.yield()
        // Once the workspace becomes visible, unhide cancels the very job enqueued by parking.
        parkingJob.cancel()
        finishEarlierOperation.signal()
        try await thread.runInLoop { _ in writes.withLock { $0.append("unhide") } }

        switch await park.result {
            case .failure(let error): XCTAssertTrue(error is CancellationError)
            case .success: XCTFail("A superseded parking request should be cancelled")
        }
        XCTAssertEqual(writes.withLock { $0 }, ["unhide"])
    }

    func testHiddenWorkspaceGeometryEventInvalidatesObservedFrameAndRequestsRefresh() async throws {
        let current = focus.workspace
        let workspace = Workspace.get(byName: "hidden-geometry")
        let rect = Rect(topLeftX: 140, topLeftY: 180, width: 380, height: 300)
        let hidden = TestWindow.new(id: 12735, parent: workspace, rect: rect)
        let visible = TestWindow.new(id: 12736, parent: current, rect: rect)
        var events: [String] = []
        setScheduledRefreshOverrideForTests { event, _ in events.append(event.description) }
        defer { setScheduledRefreshOverrideForTests(nil) }
        let moved = kAXMovedNotification as String

        XCTAssertFalse(scheduleHiddenWorkspaceGeometryRefreshIfNeeded(window: visible, notif: moved))
        XCTAssertEqual(visible.lastKnownActualRect, rect)
        XCTAssertTrue(scheduleHiddenWorkspaceGeometryRefreshIfNeeded(window: hidden, notif: moved))
        XCTAssertNil(hidden.lastKnownActualRect)
        try await waitForScheduledRefreshForTests()
        XCTAssertEqual(events, [RefreshSessionEvent.ax(moved).description])
    }
}

@MainActor
private final class DelayedFrameWindow: Window {
    let readStarted = AwaitableOneTimeBroadcastLatch()
    let finishRead = AwaitableOneTimeBroadcastLatch()
    private nonisolated let writeCounter = OSAllocatedUnfairLock(initialState: 0)
    var frameWrites: Int { writeCounter.withLock { $0 } }
    private(set) var nativeFocusRequests = 0
    private var hasRead = false
    private let rect = Rect(topLeftX: 180, topLeftY: 140, width: 480, height: 320)

    init(parent: NonLeafTreeNodeObject) {
        super.init(id: 12731, TestApp.shared, lastFloatingSize: rect.size, parent: parent, adaptiveWeight: 1, index: INDEX_BIND_LAST)
    }

    override var isHiddenInCorner: Bool { false }
    override var title: String { get async { "Delayed layout fixture" } }

    override func getAxRect() async throws -> Rect? {
        if !hasRead {
            hasRead = true
            await readStarted.signalToAll()
            try await finishRead.await()
        }
        return rect
    }

    override func setAxFrame(_ topLeft: CGPoint?, _ size: CGSize?) {
        writeCounter.withLock { $0 += 1 }
    }

    override func nativeFocus() {
        nativeFocusRequests += 1
    }
}
