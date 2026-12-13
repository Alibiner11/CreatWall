import AppKit
@testable import AppBundle
import Common
import XCTest

@MainActor
final class FreeWindowPlacementTest: XCTestCase {
    override func setUp() async throws { setUpWorkspacesForTests() }

    func testNativeSurfaceChoosesFrontmostManagedWindowAndRejectsInactiveWorkspaceWindows() throws {
        let workspace = focus.workspace
        let inactive = Workspace.get(byName: "inactive-placement-window")
        let rect = Rect(topLeftX: 300, topLeftY: 180, width: 460, height: 320)
        let source = TestWindow.new(id: 13301, parent: workspace, rect: rect)
        let tiled = TestWindow.new(id: 13302, parent: workspace.rootTilingContainer, rect: rect)
        let floating = TestWindow.new(id: 13303, parent: workspace, rect: rect)
        let parked = TestWindow.new(id: 13304, parent: inactive, rect: rect)
        let visible = [source, floating, tiled].map { windowInfo($0.windowId, rect: rect) }

        let target = try XCTUnwrap(freeWindowPlacementSurface(at: rect.center, in: workspace, excluding: source, from: visible))
        XCTAssertTrue(target.window === floating)
        XCTAssertEqual(target.frame, rect)
        XCTAssertNil(freeWindowPlacementSurface(at: CGPoint(x: 22, y: 22), in: workspace, excluding: source, from: visible))
        XCTAssertNil(freeWindowPlacementSurface(at: rect.center, in: workspace, excluding: source,
                                                from: [windowInfo(parked.windowId, rect: rect)] + visible))
    }

    func testSystemTilePreviewIsTransparentOnlyDuringDrops() throws {
        guard let manager = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.WindowManager").first
        else { throw XCTSkip("WindowManager is not active") }
        let workspace = focus.workspace
        let rect = Rect(topLeftX: 400, topLeftY: 150, width: 520, height: 390)
        let source = TestWindow.new(id: 13305, parent: workspace, rect: rect)
        let target = TestWindow.new(id: 13306, parent: workspace, rect: rect)
        var preview = windowInfo(13307, rect: rect)
        preview[kCGWindowOwnerPID as String] = manager.processIdentifier
        let frontToBack = [preview, windowInfo(source.windowId, rect: rect), preview, windowInfo(target.windowId, rect: rect)]
        let hit = try XCTUnwrap(freeWindowPlacementSurface(at: rect.center, in: workspace, excluding: source, from: frontToBack))
        XCTAssertTrue(hit.window === target)
        XCTAssertTrue(hit.hasNativeTilingPreview)
        XCTAssertNil(freeWindowPlacementSurface(at: rect.center, in: workspace, excluding: nil, from: frontToBack))
        var blocker = preview
        blocker[kCGWindowOwnerPID as String] = getpid()
        XCTAssertNil(freeWindowPlacementSurface(at: rect.center, in: workspace, excluding: source, from: [blocker] + frontToBack))
    }

    func testFreeEdgesOnlyPlaceTheSelectedPair() async throws {
        let workspace = focus.workspace
        let anchor = Rect(topLeftX: 90, topLeftY: 110, width: 380, height: 300)
        let destination = Rect(topLeftX: 560, topLeftY: 140, width: 580, height: 460)
        let untouched = Rect(topLeftX: 170, topLeftY: 590, width: 390, height: 240)
        let source = TestWindow.new(id: 13311, parent: workspace, rect: anchor)
        let target = TestWindow.new(id: 13312, parent: workspace.rootTilingContainer, rect: destination)
        let other = TestWindow.new(id: 13313, parent: workspace.rootTilingContainer, rect: untouched)

        let orientations: [(WindowStackSplitPosition, WindowStackSplitPosition)] = [
            (.left, .right), (.right, .left), (.above, .below), (.below, .above),
        ]
        for (position, opposite) in orientations {
            XCTAssertTrue(applyFreeWindowPlacement(source: source, target: target, sourceAnchor: nil,
                                                    targetFrame: destination, position: position))
            let sourceFrame = try await source.getAxRect()
            let targetFrame = try await target.getAxRect()
            let otherFrame = try await other.getAxRect()
            XCTAssertEqual(sourceFrame, destination.stackSplitPlacementRect(position: position))
            XCTAssertEqual(targetFrame, destination.stackSplitPlacementRect(position: opposite))
            XCTAssertEqual(otherFrame, untouched)
            XCTAssertTrue(source.parent === workspace)
            XCTAssertTrue(target.parent === workspace.rootTilingContainer)
        }
    }

    func testMinimumWindowSizeDoesNotExpandNextSplitOverAdjacentTiles() {
        let area = Rect(topLeftX: -1200, topLeftY: 32, width: 1200, height: 800)
        let slot = Rect(topLeftX: -600, topLeftY: 32, width: 600, height: 400)
        let live = Rect(topLeftX: -600, topLeftY: 32, width: 640, height: 480)
        XCTAssertEqual(freeSplitBounds(targetFrame: live, assigned: slot, workArea: area), slot)
        let moved = Rect(topLeftX: -1100, topLeftY: 90, width: 640, height: 480)
        XCTAssertEqual(freeSplitBounds(targetFrame: moved, assigned: slot, workArea: area), area)
    }

    func testEmbeddedDirectionalDropsKeepTheLargeTileThenFillFourQuadrants() async throws {
        let original = config
        defer { config = original }
        config = embeddedConfiguration(config)
        config.forceTiling = false
        let workspace = focus.workspace
        let area = workspace.workspaceMonitor.visibleRectPaddedByOuterGaps
        let initial = Rect(topLeftX: 147, topLeftY: 180, width: 461, height: 317)
        func drop(_ source: TestWindow, onto target: TestWindow, _ edge: WindowDropZone) async throws {
            let live = try await target.getAxRect()
            let bounds = try XCTUnwrap(live)
            let zone = try XCTUnwrap(WindowIntentZoneBuilder.zones(in: bounds, includesTabZone: false)
                .first { $0.zone == edge })
            let resolution = try XCTUnwrap(WindowDropIntentResolver(includesTabZone: false)
                .resolve(sourceWindowId: source.windowId, targetWindowId: target.windowId,
                         pointer: zone.frame.center, targetFrame: bounds))
            let destination = try XCTUnwrap(destinationFromWindowDropIntent(
                resolution, sourceWindow: source, targetWindow: target, mouseLocation: zone.frame.center,
                subject: .window, detachOrigin: .window, usesFreePlacement: true, freeSwapAnchor: initial))
            guard case .stackSplit(let id, let position) = destination.kind else { return XCTFail("Expected split") }
            XCTAssertEqual(id, target.windowId)
            XCTAssertEqual(destination.dropIntentOverlay?.activeZone, edge)
            XCTAssertTrue(applyFreeWindowPlacement(source: source, target: target, sourceAnchor: nil,
                                                   targetFrame: bounds, position: position))
        }
        let cases: [(WindowDropZone, WindowDropZone)] = [(.left, .top), (.right, .bottom), (.top, .left), (.bottom, .right)]
        for (index, pair) in cases.enumerated() {
            let id = UInt32(13360 + index * 4)
            let large = TestWindow.new(id: id, parent: workspace, rect: initial)
            let target = TestWindow.new(id: id + 1, parent: workspace, rect: initial)
            let third = TestWindow.new(id: id + 2, parent: workspace, rect: initial)
            let fourth = TestWindow.new(id: id + 3, parent: workspace, rect: initial)
            try await drop(large, onto: target, pair.0)
            try await drop(third, onto: target, pair.1)
            let (kept, other) = area.splitFrames(position: try XCTUnwrap(pair.0.stackSplitPosition))
            let direction = try XCTUnwrap(pair.1.stackSplitPosition)
            let (small, rest) = other.splitFrames(position: direction)
            let before = try await large.getAxRect()
            XCTAssertEqual(before, kept)
            XCTAssertEqual(large.frameWriteCount, 1)
            try await drop(fourth, onto: large, pair.1)
            let frames = [try await large.getAxRect(), try await fourth.getAxRect(),
                          try await third.getAxRect(), try await target.getAxRect()]
            let (last, first) = kept.splitFrames(position: direction)
            XCTAssertEqual(frames, [first, last, small, rest])
            XCTAssertEqual(third.frameWriteCount, 1)
            XCTAssertEqual(target.frameWriteCount, 2)
        }
    }

    func testFreeSwapUsesOriginalSourceFrameAndRejectsInvisibleTarget() async throws {
        let workspace = focus.workspace
        let parkedWorkspace = Workspace.get(byName: "placement-parked-window")
        let original = Rect(topLeftX: 120, topLeftY: 160, width: 340, height: 240)
        let dragged = Rect(topLeftX: 655, topLeftY: 225, width: 340, height: 240)
        let destination = Rect(topLeftX: 600, topLeftY: 190, width: 500, height: 400)
        let source = TestWindow.new(id: 13321, parent: workspace, rect: dragged)
        let target = TestWindow.new(id: 13322, parent: workspace, rect: destination)
        let parked = TestWindow.new(id: 13323, parent: parkedWorkspace, rect: destination)

        XCTAssertFalse(applyFreeWindowPlacement(source: source, target: parked, sourceAnchor: original,
                                                 targetFrame: destination, position: nil))
        XCTAssertFalse(applyFreeWindowPlacement(source: source, target: target, sourceAnchor: nil,
                                                 targetFrame: destination, position: nil))
        XCTAssertTrue(applyFreeWindowPlacement(source: source, target: target, sourceAnchor: original,
                                                targetFrame: destination, position: nil))
        let sourceFrame = try await source.getAxRect()
        let targetFrame = try await target.getAxRect()
        XCTAssertEqual(sourceFrame, destination)
        XCTAssertEqual(targetFrame, original)
        XCTAssertTrue(source.isFloating && target.isFloating)
    }

    func testOverlayForFreeAndForcedWindowDestinationsPreservesNativeTabAction() throws {
        _ = NSApplication.shared
        config.windowTabs.enabled = true
        let workspace = focus.workspace
        let sourceFrame = Rect(topLeftX: 80, topLeftY: 70, width: 400, height: 320)
        let rect = Rect(topLeftX: 500, topLeftY: 85, width: 420, height: 360)
        let source = TestWindow.new(id: 13331, parent: workspace.rootTilingContainer, rect: sourceFrame)
        let target = TestWindow.new(id: 13332, parent: workspace.rootTilingContainer, rect: rect)
        defer { clearPendingWindowDragIntent() }

        for free in [false, true] {
            config.forceTiling = !free
            for zone in WindowIntentZoneBuilder.zones(in: rect) {
                let pointer = zone.frame.center
                let resolution = try XCTUnwrap(WindowDropIntentResolver().resolve(
                    sourceWindowId: source.windowId, targetWindowId: target.windowId, pointer: pointer, targetFrame: rect))
                let destination = try XCTUnwrap(destinationFromWindowDropIntent(
                    resolution, sourceWindow: source, targetWindow: target, mouseLocation: pointer, subject: .window,
                    detachOrigin: .window, usesFreePlacement: free, freeSwapAnchor: sourceFrame))
                XCTAssertEqual(destination.dropIntentOverlay?.activeZone, zone.zone)
                XCTAssertTrue(setPendingWindowDragIntent(sourceWindowId: source.windowId, sourceSubject: .window,
                                                         detachOrigin: .window, destination: destination))
                XCTAssertTrue(WindowDropIntentOverlayPanelController.shared.isVisible)
            }
            clearPendingWindowDragIntent()
            XCTAssertFalse(WindowDropIntentOverlayPanelController.shared.isVisible)
        }
        createOrAppendWindowTabStack(sourceWindow: source, onto: target)
        XCTAssertTrue(source.parent === target.parent)
        XCTAssertEqual((source.parent as? TilingContainer)?.layout, .tabGroup)
    }

    func testFreePlacementDriverUsesWindowServerTargetsAndCommitsRealAppKitFrames() async throws {
        let workspace = try prepareNativePlacement()
        defer { resetNativePlacement() }
        config.windowTabs.enabled = true
        let origin = Rect(topLeftX: 90, topLeftY: 115, width: 270, height: 200)
        let targetFrame = Rect(topLeftX: 420, topLeftY: 130, width: 510, height: 350)
        let dragged = Rect(topLeftX: 560, topLeftY: 210, width: origin.width, height: origin.height)
        let otherFrame = Rect(topLeftX: 90, topLeftY: 550, width: 270, height: 170)
        let source = NativePlacementWindow(parent: workspace, frame: origin)
        let target = NativePlacementWindow(parent: workspace, frame: targetFrame)
        let other = NativePlacementWindow(parent: workspace, frame: otherFrame)
        defer { source.closeNative(); target.closeNative(); other.closeNative() }

        func drive(to point: CGPoint) throws -> WindowDragIntentKind? {
            MousePointerTracker.shared.note(point: point)
            _ = beginWindowMoveWithMouseSessionIfNeeded(
                windowId: source.windowId, subject: .window, detachOrigin: .window, startedInSidebar: false,
                anchorRect: origin, refreshActualRects: false
            )
            WindowMouseInteractionDriver.shared.startMove(
                windowId: source.windowId, subject: .window, detachOrigin: .window, startedInSidebar: false,
                freeSourceWorkspaceId: workspace.id, freeSwapAnchor: origin
            )
            let kind = debugPendingWindowDragIntentSummary()?.kind
            XCTAssertEqual(WindowDropIntentOverlayPanelController.shared.isVisible, kind != nil)
            return kind
        }
        func zone(_ kind: WindowDropZone) throws -> CGPoint {
            try XCTUnwrap(WindowIntentZoneBuilder.zones(in: targetFrame).first { $0.zone == kind }).frame.center
        }
        func resetFixtures() async throws {
            source.setAxFrame(dragged.topLeftCorner, dragged.size)
            target.setAxFrame(targetFrame.topLeftCorner, targetFrame.size)
            try await settleNativeWindows()
        }

        let edges: [(WindowDropZone, WindowStackSplitPosition, WindowStackSplitPosition)] = [
            (.left, .left, .right), (.right, .right, .left), (.top, .above, .below), (.bottom, .below, .above),
        ]
        for (dropZone, position, remainder) in edges {
            try await resetFixtures()
            XCTAssertEqual(try drive(to: zone(dropZone)), .stackSplit(targetWindowId: target.windowId, position: position))
            try await resetManipulatedWithMouseIfPossible()
            try await settleNativeWindows()
            XCTAssertEqual(source.nativeFrame, targetFrame.stackSplitPlacementRect(position: position))
            XCTAssertEqual(target.nativeFrame, targetFrame.stackSplitPlacementRect(position: remainder))
            XCTAssertEqual(other.nativeFrame, otherFrame)
            XCTAssertFalse(WindowDropIntentOverlayPanelController.shared.isVisible)
        }

        try await resetFixtures()
        XCTAssertEqual(try drive(to: zone(.middle)), .swap(targetWindowId: target.windowId))
        try await resetManipulatedWithMouseIfPossible()
        try await settleNativeWindows()
        XCTAssertEqual(source.nativeFrame, targetFrame)
        XCTAssertEqual(target.nativeFrame, origin)

        try await resetFixtures()
        XCTAssertNil(try drive(to: CGPoint(x: 400, y: 520)))
        try await resetManipulatedWithMouseIfPossible()
        XCTAssertEqual(source.nativeFrame, dragged)
        XCTAssertEqual(target.nativeFrame, targetFrame)

        try await resetFixtures()
        XCTAssertEqual(try drive(to: zone(.tab)), .tabStack(targetWindowId: target.windowId))
        try await resetManipulatedWithMouseIfPossible()
        try await settleNativeWindows()
        XCTAssertTrue(source.parent === target.parent)
        XCTAssertEqual((source.parent as? TilingContainer)?.layout, .tabGroup)
        XCTAssertEqual(source.nativeFrame, Rect(topLeftX: targetFrame.minX, topLeftY: targetFrame.minY + resolvedWindowTabBarHeight(),
                                                width: targetFrame.width, height: targetFrame.height - resolvedWindowTabBarHeight()))
        XCTAssertEqual(other.nativeFrame, otherFrame)
    }

    func testCapturedTitleDragStartsWithoutMovedNotificationAndRespectsModifier() async throws {
        let workspace = try prepareNativePlacement()
        let original = config
        defer { config = original; resetNativePlacement() }
        config = embeddedConfiguration(config)
        config.windowDragLayoutTrigger = .option
        let origin = Rect(topLeftX: 110, topLeftY: 140, width: 310, height: 240)
        let targetFrame = Rect(topLeftX: 560, topLeftY: 145, width: 410, height: 340)
        let source = NativePlacementWindow(parent: workspace, frame: origin, titled: true)
        let target = NativePlacementWindow(parent: workspace, frame: targetFrame, titled: true)
        defer { source.closeNative(); target.closeNative() }
        let driver = WindowMouseInteractionDriver.shared
        try await settleNativeWindows()
        driver.captureFreeMoveStart(at: CGPoint(x: origin.center.x, y: origin.minY + 14))
        let point = CGPoint(x: targetFrame.center.x, y: targetFrame.minY + 60)
        MousePointerTracker.shared.note(point: point)
        XCTAssertTrue(driver.trackCapturedFreeWindowDrag(modifiers: .maskAlternate, isLeftButtonDown: true))
        XCTAssertNil(driver.moveSession)
        source.setAxFrame(CGPoint(x: point.x - origin.width / 2, y: point.y - 14), origin.size)
        try await settleNativeWindows()
        XCTAssertFalse(driver.trackCapturedFreeWindowDrag(modifiers: [], isLeftButtonDown: true))
        XCTAssertTrue(driver.trackCapturedFreeWindowDrag(modifiers: .maskAlternate, isLeftButtonDown: true))
        driver.renderMoveFrame(force: true, mouseLocation: point, modifiers: .maskAlternate)
        XCTAssertTrue(WindowDropIntentOverlayPanelController.shared.isVisible)
        XCTAssertEqual(debugPendingWindowDragIntentSummary()?.kind, .stackSplit(targetWindowId: target.windowId, position: .above))
        driver.noteNativeTilingPreview()
        XCTAssertTrue(driver.needsNativeTileHandoff)
        func filtered(_ type: CGEventType, _ location: CGPoint, _ flags: CGEventFlags) throws -> CGEventFlags {
            let event = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: location, mouseButton: .left))
            event.flags = flags
            driver.filterOptionDrag(event)
            return event.flags
        }
        XCTAssertEqual(try filtered(.leftMouseDown, point, .maskAlternate), .maskAlternate)
        XCTAssertEqual(try filtered(.leftMouseUp, point, .maskAlternate), .maskAlternate)
        XCTAssertEqual(try filtered(.leftMouseDragged, origin.center, .maskAlternate), .maskAlternate)
        XCTAssertEqual(try filtered(.leftMouseDragged, point, [.maskAlternate, .maskShift]), [.maskAlternate, .maskShift])
        XCTAssertEqual(try filtered(.leftMouseDragged, point, .maskAlternate), [])
        driver.noteNativeTilingPreview()
        XCTAssertFalse(driver.needsNativeTileHandoff)
        XCTAssertEqual(try filtered(.leftMouseDragged, origin.center, .maskAlternate), .maskAlternate)
        XCTAssertTrue(driver.needsNativeTileHandoff)
        driver.renderMoveFrame(force: true, mouseLocation: point, modifiers: [])
        XCTAssertNil(debugPendingWindowDragIntentSummary())
        XCTAssertEqual(try filtered(.leftMouseDragged, point, .maskAlternate), .maskAlternate)
        XCTAssertTrue(driver.needsNativeTileHandoff)
        try await resetManipulatedWithMouseIfPossible(releasePoint: point, releaseModifiers: [])
        XCTAssertFalse(driver.needsNativeTileHandoff)
        XCTAssertEqual(target.nativeFrame, targetFrame)
        XCTAssertFalse(WindowDropIntentOverlayPanelController.shared.isVisible)
    }

    func testOptionFilterRespectsFrontmostBlockerAcrossTheSameTarget() async throws {
        let workspace = try prepareNativePlacement()
        let original = config
        defer { config = original; resetNativePlacement() }
        config = embeddedConfiguration(config)
        config.windowDragLayoutTrigger = .option
        let origin = Rect(topLeftX: 110, topLeftY: 140, width: 310, height: 240)
        let frame = Rect(topLeftX: 550, topLeftY: 145, width: 420, height: 340)
        let source = NativePlacementWindow(parent: workspace, frame: origin, titled: true)
        let target = NativePlacementWindow(parent: workspace, frame: frame)
        defer { source.closeNative(); target.closeNative() }
        let driver = WindowMouseInteractionDriver.shared
        try await settleNativeWindows()
        driver.captureFreeMoveStart(at: CGPoint(x: origin.center.x, y: origin.minY + 15))
        let left = try zonePoint(.left, in: frame)
        let right = try zonePoint(.right, in: frame)
        MousePointerTracker.shared.note(point: left)
        XCTAssertTrue(driver.startFreeWindowMove(source, fallbackAnchor: origin, isLeftButtonDown: true))
        DisplayRefreshDriver.shared.remove(owner: driver)
        func flags(at point: CGPoint) throws -> CGEventFlags {
            let event = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: .leftMouseDragged,
                                              mouseCursorPosition: point, mouseButton: .left))
            event.flags = .maskAlternate
            driver.filterOptionDrag(event)
            return event.flags
        }
        driver.renderMoveFrame(force: true, mouseLocation: left, modifiers: .maskAlternate)
        XCTAssertEqual(try flags(at: right), [])
        let blocker = NativePlacementGeometry(frame: frame.stackSplitPlacementRect(position: .right), titled: false)
        defer { blocker.window.close() }
        try await settleNativeWindows()
        driver.renderMoveFrame(force: true, mouseLocation: left, modifiers: .maskAlternate)
        XCTAssertNil(freeWindowPlacementSurface(at: right, in: workspace, excluding: source))
        XCTAssertEqual(try flags(at: left), [])
        XCTAssertEqual(try flags(at: right), .maskAlternate)
        blocker.window.orderOut(nil)
        try await settleNativeWindows()
        driver.renderMoveFrame(force: true, mouseLocation: left, modifiers: .maskAlternate)
        XCTAssertEqual(try flags(at: right), [])
        driver.stop()
        XCTAssertEqual(try flags(at: left), .maskAlternate)
    }

    func testLateDragNotificationCannotClearAReleasingDrop() async throws {
        let workspace = try prepareNativePlacement()
        defer { resetNativePlacement() }
        let origin = Rect(topLeftX: 110, topLeftY: 140, width: 310, height: 240)
        let frame = Rect(topLeftX: 550, topLeftY: 145, width: 420, height: 340)
        let source = NativePlacementWindow(parent: workspace, frame: origin, titled: true)
        let target = NativePlacementWindow(parent: workspace, frame: frame)
        defer { source.closeNative(); target.closeNative() }
        try await settleNativeWindows()
        let driver = WindowMouseInteractionDriver.shared
        driver.captureFreeMoveStart(at: CGPoint(x: origin.center.x, y: origin.minY + 15))
        XCTAssertTrue(driver.startFreeWindowMove(source, fallbackAnchor: origin, isLeftButtonDown: true))
        DisplayRefreshDriver.shared.remove(owner: driver)
        source.beforeNextFrameRead = {
            XCTAssertTrue(driver.isResettingMouseInteraction)
            XCTAssertNotNil(debugPendingWindowDragIntentSummary())
            refreshPendingWindowDragIntentFromGlobalMouseDrag()
            XCTAssertNotNil(debugPendingWindowDragIntentSummary())
        }
        try await resetManipulatedWithMouseIfPossible(releasePoint: frame.center, releaseModifiers: .maskAlternate)
        XCTAssertEqual(target.nativeFrame, origin)
        XCTAssertEqual(source.nativeFrame, frame)
        XCTAssertNil(driver.moveSession)
    }

    func testTitleDragSurvivesNativeUntileResizeBeforeAndDuringMove() async throws {
        let workspace = try prepareNativePlacement()
        let original = config
        defer { config = original; resetNativePlacement() }
        config = embeddedConfiguration(config)
        config.windowDragLayoutTrigger = .option
        let origin = Rect(topLeftX: 110, topLeftY: 140, width: 410, height: 340)
        let targetFrame = Rect(topLeftX: 560, topLeftY: 145, width: 410, height: 340)
        let source = NativePlacementWindow(parent: workspace, frame: origin, titled: true)
        let target = NativePlacementWindow(parent: workspace, frame: targetFrame, titled: true)
        defer { source.closeNative(); target.closeNative() }
        let driver = WindowMouseInteractionDriver.shared
        try await settleNativeWindows()
        driver.captureFreeMoveStart(at: CGPoint(x: origin.center.x, y: origin.minY + 15))
        let point = targetFrame.center
        MousePointerTracker.shared.note(point: point)
        source.setAxFrame(CGPoint(x: point.x - 155, y: point.y - 15), CGSize(width: 310, height: 240))
        try await settleNativeWindows()
        try await handleResizedEvent(windowId: source.windowId, notif: kAXResizedNotification as String, isLeftButtonDown: true)
        XCTAssertFalse(driver.isResizingFreeWindow(source))
        XCTAssertTrue(driver.trackCapturedFreeWindowDrag(modifiers: .maskAlternate, isLeftButtonDown: true))
        try await handleResizedEvent(windowId: source.windowId, notif: kAXResizedNotification as String, isLeftButtonDown: true)
        XCTAssertTrue(driver.ownsFreeWindowMove(source))
        driver.renderMoveFrame(force: true, mouseLocation: point, modifiers: .maskAlternate)
        XCTAssertTrue(WindowDropIntentOverlayPanelController.shared.isVisible)
        try await resetManipulatedWithMouseIfPossible(releasePoint: point, releaseModifiers: .maskAlternate)
        XCTAssertEqual(source.nativeFrame, targetFrame)
        XCTAssertEqual(target.nativeFrame, origin)
    }

    func testFreePlacementStartsFromInsideNativeTitleBar() async throws {
        let workspace = try prepareNativePlacement()
        defer { resetNativePlacement() }
        let origin = Rect(topLeftX: 110, topLeftY: 140, width: 310, height: 240)
        let targetFrame = Rect(topLeftX: 560, topLeftY: 145, width: 410, height: 340)
        let source = NativePlacementWindow(parent: workspace, frame: origin, titled: true)
        let target = NativePlacementWindow(parent: workspace, frame: targetFrame, titled: true)
        defer { source.closeNative(); target.closeNative() }
        let driver = WindowMouseInteractionDriver.shared
        for titleY in [14.0, 24.0] {
            source.setAxFrame(origin.topLeftCorner, origin.size)
            target.setAxFrame(targetFrame.topLeftCorner, targetFrame.size)
            try await settleNativeWindows()
            XCTAssertGreaterThan(source.nativeTitleBarHeight, titleY)
            driver.captureFreeMoveStart(at: CGPoint(x: origin.center.x, y: origin.minY + titleY))
            source.setAxFrame(CGPoint(x: 565, y: 160), origin.size)
            try await settleNativeWindows()
            MousePointerTracker.shared.note(point: targetFrame.center)
            await handleMovedEvent(windowId: source.windowId, notif: kAXMovedNotification as String,
                                   isLeftButtonDown: true, isManipulated: { $0 === source })
            XCTAssertEqual(debugPendingWindowDragIntentSummary()?.kind, .swap(targetWindowId: target.windowId))
            XCTAssertTrue(WindowDropIntentOverlayPanelController.shared.isVisible)
            XCTAssertEqual(driver.moveSession?.freeSwapAnchor, origin)
            try await resetManipulatedWithMouseIfPossible()
            XCTAssertEqual(source.nativeFrame, targetFrame)
            XCTAssertEqual(target.nativeFrame, origin)
        }
    }

    func testNativeTabGroupChromeFollowsLiveWindowBeforeAXResponds() async throws {
        let workspace = try prepareNativePlacement()
        let chrome = WindowTabStripPanelController.shared
        let savedStrips = TrayMenuModel.shared.windowTabStrips
        defer {
            resetNativePlacement()
            TrayMenuModel.shared.windowTabStrips = savedStrips
            chrome.hideAll()
        }
        config.windowTabs.enabled = true
        let group = workspace.rootTilingContainer
        group.layout = .tabGroup
        let original = Rect(topLeftX: 110, topLeftY: 140, width: 310, height: 240)
        let source = NativePlacementWindow(parent: group, frame: original, titled: true)
        defer { source.closeNative() }
        let other = TestWindow.new(id: 13331, parent: group)
        source.markAsMostRecentChild()
        group.lastAppliedLayoutPhysicalRect = windowTabGroupFrameRect(forActiveWindowContentRect: original)
        await updateWindowTabModel()
        let id = ObjectIdentifier(group)
        let strip = try XCTUnwrap(chrome.stripPanels[id])
        let rail = try XCTUnwrap(chrome.visualPanels[id])
        try await settleNativeWindows()
        let driver = WindowMouseInteractionDriver.shared
        driver.captureFreeMoveStart(at: CGPoint(x: original.center.x, y: original.minY + 14))
        let notifyMoved: () async -> Void = {
            await handleMovedEvent(windowId: source.windowId, notif: kAXMovedNotification as String,
                                   isLeftButtonDown: true, isManipulated: { _ in
                                       XCTFail("The captured owner must not wait for AX focus")
                                       return false
                                   })
        }
        // A held button and a notification alone must not move chrome while the owner stays put.
        await notifyMoved()
        XCTAssertFalse(driver.ownsNativeFreeTabGroupMove(source))

        source.setAxFrame(CGPoint(x: 180, y: 210), nil)
        try await settleNativeWindows()
        await notifyMoved()
        XCTAssertTrue(driver.ownsNativeFreeTabGroupMove(source))
        // The test supplies the held-button state to the native entry and drives each frame itself.
        DisplayRefreshDriver.shared.remove(owner: driver)

        source.beforeNextFrameRead = { XCTFail("Live chrome must not read the frame through AX") }
        for point in [CGPoint(x: 180, y: 210), CGPoint(x: 365, y: 330), CGPoint(x: 230, y: 161)] {
            source.setAxFrame(point, nil)
            try await settleNativeWindows()
            let tick = CACurrentMediaTime()
            driver.renderMoveFrame(force: true)
            let elapsedMs = (CACurrentMediaTime() - tick) * 1000
            let groupFrame = windowTabGroupFrameRect(forActiveWindowContentRect: source.nativeFrame)
            let stripFrame = windowTabBarRect(forGroupFrameRect: groupFrame)
            XCTAssertEqual(rail.frame, stripFrame.toAppKitScreenRect.alignedToBackingPixels())
            XCTAssertEqual(strip.frame, stripFrame.toAppKitScreenRect.alignedToBackingPixels())
            XCTAssertEqual(source.nativeFrame.topLeftCorner, point)
            func sampleServerFrames() throws -> (Rect, Rect, Rect) {
                let windows = try XCTUnwrap(CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]])
                return (try windowServerRect(source.windowId, in: windows),
                        try windowServerRect(UInt32(rail.windowNumber), in: windows),
                        try windowServerRect(UInt32(strip.windowNumber), in: windows))
            }
            var (content, visual, interactive) = try sampleServerFrames()
            let immediateMatch = visual == stripFrame && interactive == stripFrame
            let deadline = ContinuousClock.now + .milliseconds(250)
            while (visual != stripFrame || interactive != stripFrame), ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(1))
                (content, visual, interactive) = try sampleServerFrames()
            }
            let publishMs = (CACurrentMediaTime() - tick) * 1000
            XCTAssertEqual(content, source.nativeFrame)
            XCTAssertEqual(visual, stripFrame)
            XCTAssertEqual(interactive, stripFrame)
            XCTAssertEqual(content.minY - visual.maxY, 6)
            print("[native-tab-motion] t=\(tick) render_ms=\(elapsedMs) publish_ms=\(publishMs) immediate_match=\(immediateMatch) content=\(content) rail=\(visual) strip=\(interactive)")
        }
        XCTAssertNotNil(source.beforeNextFrameRead)
        XCTAssertTrue(source.nearestWindowTabGroup === other.nearestWindowTabGroup)

        // The owner can move one last time after the last display tick, just before mouse-up.
        source.setAxFrame(CGPoint(x: 307, y: 194), nil)
        try await settleNativeWindows()
        let releaseGroup = windowTabGroupFrameRect(forActiveWindowContentRect: source.nativeFrame)
        let releaseRail = windowTabBarRect(forGroupFrameRect: releaseGroup).toAppKitScreenRect.alignedToBackingPixels()
        source.beforeNextFrameRead = {
            XCTAssertEqual(rail.frame, releaseRail)
            XCTAssertEqual(strip.frame, releaseRail)
        }
        await driver.flushBeforeMouseUp(generation: driver.interactionGeneration, releasePoint: source.nativeFrame.center, releaseModifiers: [])
        XCTAssertNil(source.beforeNextFrameRead)

        let beforeResize = source.nativeFrame
        driver.captureFreeMoveStart(at: CGPoint(x: beforeResize.minX + 2, y: beforeResize.center.y))
        source.setAxFrame(CGPoint(x: beforeResize.minX - 50, y: beforeResize.minY),
                          CGSize(width: beforeResize.width + 50, height: beforeResize.height))
        try await settleNativeWindows()
        await notifyMoved()
        XCTAssertFalse(driver.ownsNativeFreeTabGroupMove(source))
        XCTAssertTrue(driver.isResizingFreeWindow(source))
    }

    func testFreePlacementRejectsImmediateNativeResizeAtRelease() async throws {
        let workspace = try prepareNativePlacement()
        defer { resetNativePlacement() }
        let origin = Rect(topLeftX: 110, topLeftY: 140, width: 310, height: 240)
        let targetFrame = Rect(topLeftX: 550, topLeftY: 145, width: 420, height: 340)
        let source = NativePlacementWindow(parent: workspace, frame: origin, titled: true)
        let target = NativePlacementWindow(parent: workspace, frame: targetFrame)
        defer { source.closeNative(); target.closeNative() }
        try await settleNativeWindows()
        WindowMouseInteractionDriver.shared.captureFreeMoveStart(at: origin.center)
        MousePointerTracker.shared.note(point: try zonePoint(.left, in: targetFrame))
        await handleMovedEvent(windowId: source.windowId, notif: kAXMovedNotification as String,
                               isLeftButtonDown: true, isManipulated: { $0 === source })
        XCTAssertEqual(debugPendingWindowDragIntentSummary()?.kind, .stackSplit(targetWindowId: target.windowId, position: .left))

        let resized = Rect(topLeftX: origin.minX, topLeftY: origin.minY, width: origin.width + 70, height: origin.height)
        source.setAxFrame(resized.topLeftCorner, resized.size)
        try await resetManipulatedWithMouseIfPossible()
        XCTAssertEqual(source.nativeFrame, resized)
        XCTAssertEqual(target.nativeFrame, targetFrame)
        XCTAssertNil(debugPendingWindowDragIntentSummary())
        XCTAssertFalse(WindowDropIntentOverlayPanelController.shared.isVisible)
    }

    func testFreeNativeResizeObserverCancelsMoveAndPreventsRestartWhilePressed() async throws {
        let workspace = try prepareNativePlacement()
        defer { resetNativePlacement() }
        let origin = Rect(topLeftX: 110, topLeftY: 140, width: 310, height: 240)
        let targetFrame = Rect(topLeftX: 550, topLeftY: 145, width: 420, height: 340)
        let source = NativePlacementWindow(parent: workspace, frame: origin, titled: true)
        let target = NativePlacementWindow(parent: workspace, frame: targetFrame)
        defer { source.closeNative(); target.closeNative() }
        let driver = WindowMouseInteractionDriver.shared
        for isLeftEdge in [true, false] {
            source.setAxFrame(origin.topLeftCorner, origin.size)
            try await settleNativeWindows()
            let press = isLeftEdge ? CGPoint(x: origin.minX + 1, y: origin.center.y)
                : CGPoint(x: origin.center.x, y: origin.minY + 1)
            driver.captureFreeMoveStart(at: press)
            MousePointerTracker.shared.note(point: try zonePoint(.left, in: targetFrame))
            let resized = isLeftEdge
                ? Rect(topLeftX: origin.minX - 35, topLeftY: origin.minY, width: origin.width + 35, height: origin.height)
                : Rect(topLeftX: origin.minX, topLeftY: origin.minY - 35, width: origin.width, height: origin.height + 35)
            source.setAxFrame(resized.topLeftCorner, resized.size)
            await handleMovedEvent(windowId: source.windowId, notif: kAXMovedNotification as String,
                                   isLeftButtonDown: true, isManipulated: { $0 === source })
            XCTAssertTrue(WindowDropIntentOverlayPanelController.shared.isVisible)
            XCTAssertTrue(isContinuingManagedDragSessionForResizedEvent(source.windowId, isLeftButtonDown: true))
            try await handleResizedEvent(windowId: source.windowId, notif: kAXResizedNotification as String, isLeftButtonDown: true)
            XCTAssertFalse(WindowDropIntentOverlayPanelController.shared.isVisible)
            XCTAssertNil(debugPendingWindowDragIntentSummary())
            await handleMovedEvent(windowId: source.windowId, notif: kAXMovedNotification as String,
                                   isLeftButtonDown: true, isManipulated: { $0 === source })
            XCTAssertNil(driver.moveSession)
            XCTAssertEqual(source.nativeFrame, resized)
            XCTAssertEqual(target.nativeFrame, targetFrame)
        }
    }

    func testFreeReleaseCannotCommitOrClearTheNextGestureForTheSameWindow() async throws {
        let workspace = try prepareNativePlacement()
        defer { resetNativePlacement() }
        let origin = Rect(topLeftX: 110, topLeftY: 140, width: 310, height: 240)
        let targetFrame = Rect(topLeftX: 550, topLeftY: 145, width: 420, height: 340)
        let source = NativePlacementWindow(parent: workspace, frame: origin, titled: true)
        let target = NativePlacementWindow(parent: workspace, frame: targetFrame)
        defer { source.closeNative(); target.closeNative() }
        let driver = WindowMouseInteractionDriver.shared
        let left = try zonePoint(.left, in: targetFrame)
        let right = try zonePoint(.right, in: targetFrame)
        try await settleNativeWindows()

        func startDrag(toward point: CGPoint) async {
            driver.captureFreeMoveStart(at: CGPoint(x: origin.center.x, y: origin.minY + 14))
            MousePointerTracker.shared.note(point: point)
            await handleMovedEvent(windowId: source.windowId, notif: kAXMovedNotification as String,
                                   isLeftButtonDown: true, isManipulated: { $0 === source })
            // Releases are driven explicitly here while the physical mouse button stays up.
            DisplayRefreshDriver.shared.remove(owner: driver)
            await windowDragActualRectRefreshTask?.value
        }

        await startDrag(toward: left)
        let originalSession = try XCTUnwrap(driver.moveSession)
        let originalGeneration = driver.interactionGeneration
        let firstReadStarted = expectation(description: "The first free release is reading the source frame")
        let finishFirstRead = AwaitableOneTimeBroadcastLatch()
        source.beforeNextFrameRead = {
            firstReadStarted.fulfill()
            try await finishFirstRead.await()
        }
        let firstRelease = Task { try await resetManipulatedWithMouseIfPossible(generation: originalGeneration, releasePoint: left) }
        await fulfillment(of: [firstReadStarted], timeout: 2)
        let duplicate = try await resetManipulatedWithMouseIfPossible(generation: originalGeneration, releasePoint: right)
        XCTAssertFalse(duplicate)

        await startDrag(toward: right)
        XCTAssertEqual(driver.moveSession, originalSession)
        XCTAssertNotEqual(driver.interactionGeneration, originalGeneration)
        XCTAssertEqual(debugPendingWindowDragIntentSummary()?.kind, .stackSplit(targetWindowId: target.windowId, position: .right))
        await finishFirstRead.signalToAll()
        let firstCommitted = try await firstRelease.value
        XCTAssertFalse(firstCommitted)
        XCTAssertEqual(debugPendingWindowDragIntentSummary()?.kind, .stackSplit(targetWindowId: target.windowId, position: .right))
        XCTAssertEqual(source.nativeFrame, origin)
        XCTAssertEqual(target.nativeFrame, targetFrame)

        source.beforeNextFrameRead = { MousePointerTracker.shared.note(point: left) }
        try await resetManipulatedWithMouseIfPossible(releasePoint: right)
        XCTAssertEqual(source.nativeFrame, targetFrame.stackSplitPlacementRect(position: .right))
        XCTAssertEqual(target.nativeFrame, targetFrame.stackSplitPlacementRect(position: .left))
        XCTAssertFalse(WindowDropIntentOverlayPanelController.shared.isVisible)
    }

    private func prepareNativePlacement() throws -> Workspace {
        _ = NSApplication.shared
        config.forceTiling = false
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let display = Rect(topLeftX: 0, topLeftY: 0, width: screen.frame.width, height: screen.frame.height)
        setMonitorsForTests([TestMonitor(monitorAppKitNsScreenScreensId: 1, name: "Placement", rect: display,
                                        visibleRect: display, isMain: true)])
        setScheduledRefreshOverrideForTests { _, _ in }
        return focus.workspace
    }

    private func resetNativePlacement() {
        clearPendingWindowDragIntent()
        cancelManipulatedWithMouseState()
        MousePointerTracker.shared.reset()
        setScheduledRefreshOverrideForTests(nil)
        setMonitorsForTests(nil)
    }

    private func settleNativeWindows() async throws {
        try await Task.sleep(for: .milliseconds(70))
    }

    private func zonePoint(_ kind: WindowDropZone, in frame: Rect) throws -> CGPoint {
        try XCTUnwrap(WindowIntentZoneBuilder.zones(in: frame).first { $0.zone == kind }).frame.center
    }

    private func windowInfo(_ id: UInt32, rect: Rect) -> [String: Any] {
        let bounds = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height).dictionaryRepresentation
        return [kCGWindowNumber as String: id, kCGWindowLayer as String: 0, kCGWindowBounds as String: bounds]
    }

    private func windowServerRect(_ id: UInt32, in windows: [[String: Any]]) throws -> Rect {
        let info = try XCTUnwrap(windows.first { $0[kCGWindowNumber as String] as? UInt32 == id })
        let bounds = try XCTUnwrap(info[kCGWindowBounds as String] as? NSDictionary)
        let frame = try XCTUnwrap(CGRect(dictionaryRepresentation: bounds))
        return Rect(topLeftX: frame.minX, topLeftY: frame.minY, width: frame.width, height: frame.height)
    }
}

@MainActor
private final class NativePlacementGeometry {
    let window: NSWindow

    init(frame: Rect, titled: Bool) {
        window = NSWindow(contentRect: frame.toAppKitScreenRect, styleMask: titled ? [.titled, .resizable] : .borderless,
                          backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.setFrame(frame.toAppKitScreenRect, display: false)
        window.orderFrontRegardless()
    }

    var frame: Rect { window.frame.monitorFrameNormalized() }

    func setFrame(_ topLeft: CGPoint?, _ size: CGSize?) {
        let nextTopLeft = topLeft ?? frame.topLeftCorner
        let nextSize = size ?? frame.size
        let rect = Rect(topLeftX: nextTopLeft.x, topLeftY: nextTopLeft.y, width: nextSize.width, height: nextSize.height)
        window.setFrame(rect.toAppKitScreenRect, display: true, animate: false)
    }
}

@MainActor
private final class NativePlacementWindow: Window {
    private nonisolated let geometry: NativePlacementGeometry
    var beforeNextFrameRead: (() async throws -> Void)?

    init(parent: NonLeafTreeNodeObject, frame: Rect, titled: Bool = false) {
        let geometry = NativePlacementGeometry(frame: frame, titled: titled)
        self.geometry = geometry
        super.init(id: UInt32(geometry.window.windowNumber), TestApp.shared, lastFloatingSize: frame.size,
                   parent: parent, adaptiveWeight: 1, index: INDEX_BIND_LAST)
        recordAuthoritativeActualRect(frame)
    }

    var nativeFrame: Rect { geometry.frame }
    var nativeTitleBarHeight: CGFloat { geometry.window.frame.height - geometry.window.contentLayoutRect.height }
    override var isHiddenInCorner: Bool { false }
    override var title: String { get async { "Native free placement fixture" } }
    override func getAxRect() async throws -> Rect? {
        if let beforeNextFrameRead {
            self.beforeNextFrameRead = nil
            try await beforeNextFrameRead()
        }
        return geometry.frame
    }

    override func setAxFrame(_ topLeft: CGPoint?, _ size: CGSize?) {
        let geometry = geometry
        MainActor.assumeIsolated { geometry.setFrame(topLeft, size) }
    }

    func closeNative() { geometry.window.close() }
}
