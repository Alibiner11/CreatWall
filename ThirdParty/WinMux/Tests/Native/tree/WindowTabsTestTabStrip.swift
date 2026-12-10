@testable import AppBundle
import AppKit
import CoreGraphics
import XCTest

@MainActor extension WindowTabsTest {
    func testFreeTopEdgeRailClearsNativeTitleBar() async throws {
        setUpWorkspacesForTests()
        config.windowTabs.enabled = true
        config.forceTiling = false
        defer { setMonitorsForTests(nil) }
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let screenTop = screen.frame.maxY
        func cgRect(_ frame: CGRect) -> Rect {
            Rect(topLeftX: frame.minX, topLeftY: screenTop - frame.maxY, width: frame.width, height: frame.height)
        }
        let visible = cgRect(screen.visibleFrame)
        setMonitorsForTests([WindowTabsTestMonitor(
            monitorAppKitNsScreenScreensId: 1, name: "Native test display", rect: cgRect(screen.frame),
            visibleRect: visible, isMain: true,
        )])
        let content = CGRect(x: screen.visibleFrame.midX - 300, y: screen.visibleFrame.minY,
                             width: 600, height: screen.visibleFrame.height)
        _ = NSApplication.shared
        let native = NSWindow(contentRect: content, styleMask: [.titled, .closable, .resizable, .miniaturizable],
                              backing: .buffered, defer: false)
        native.isReleasedWhenClosed = false
        native.setFrame(content, display: true)
        native.orderFrontRegardless()
        defer { native.close() }
        let startingFrame = cgRect(native.frame)
        let workspace = Workspace.get(byName: "top edge rail")
        let group = workspace.rootTilingContainer
        group.layout = .tabGroup
        let active = TestWindow.new(id: UInt32(native.windowNumber), parent: group, rect: startingFrame)
        _ = TestWindow.new(id: 100, parent: group, rect: startingFrame)
        active.markAsMostRecentChild()
        try await workspace.layoutWorkspace()
        let observedFrame = try await active.getAxRect()
        let applied = try XCTUnwrap(observedFrame)
        native.setFrame(applied.toAppKitScreenRect, display: true)
        let owner = cgRect(native.frame)
        let id = ObjectIdentifier(group)
        let controller = WindowTabStripPanelController.shared
        let base = WindowTabStripViewModel(
            id: id, workspaceName: workspace.name, frame: .zero, groupFrame: .zero,
            activeWindowId: active.windowId, activeWindowCornerRadius: 16, tabs: [], occludingFloatingWindowFrames: [],
        )
        let strip = controller.resizingTabGroupStrip(baseStrip: base, activeWindowRect: owner)
        let savedStrips = TrayMenuModel.shared.windowTabStrips
        defer {
            controller.orderOutPanels(id: id)
            controller.visualPanels.removeValue(forKey: id)
            controller.stripPanels.removeValue(forKey: id)
            TrayMenuModel.shared.windowTabStrips = savedStrips
        }
        TrayMenuModel.shared.windowTabStrips = [strip]
        try await Task.sleep(for: .milliseconds(90))
        controller.refresh()
        let visual = try XCTUnwrap(controller.visualPanels[id])
        let interactive = try XCTUnwrap(controller.stripPanels[id])
        let panels: [NSPanelHud] = [visual, interactive]
        try await Task.sleep(for: .milliseconds(90))
        print("rail-top fixture nativeID=\(native.windowNumber) visible=\(native.isVisible) panelIDs=\(panels.map(\.windowNumber))")
        func actualBounds(_ window: NSWindow) throws -> CGRect {
            let rows = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] ?? []
            let row = rows.first { $0[kCGWindowNumber as String] as? Int == window.windowNumber }
            let bounds = try XCTUnwrap(row?[kCGWindowBounds as String] as? NSDictionary)
            return try XCTUnwrap(CGRect(dictionaryRepresentation: bounds))
        }
        let ownerCG = try actualBounds(native)
        print("rail-top visible=\(visible) start=\(startingFrame) faceTarget=\(applied) faceAppKit=\(owner) faceCG=\(ownerCG)")
        for panel in panels {
            let actual = try actualBounds(panel)
            print("rail-top panelID=\(panel.windowNumber) desired=\(cgRect(strip.frame)) AppKit=\(cgRect(panel.frame)) CG=\(actual)")
            XCTAssertEqual(actual.minY, visible.minY, accuracy: 1)
            XCTAssertEqual(owner.minY - actual.maxY, 6, accuracy: 0.5)
            XCTAssertFalse(ownerCG.intersects(actual))
        }
        XCTAssertEqual(owner.maxY, visible.maxY, accuracy: 0.5)

        func hit(_ point: CGPoint) -> Int {
            NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0)
        }
        func buttonCenter(_ type: NSWindow.ButtonType) throws -> CGPoint {
            let button = try XCTUnwrap(native.standardWindowButton(type))
            XCTAssertTrue(button.isEnabled)
            return native.convertPoint(toScreen: button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil))
        }
        func clusterOrder() -> [Int] {
            let windows = windowTabChromeWindowOrder(windowTabChromeWindows() ?? [])
            let normal = windows[0] ?? []
            guard let ownerIndex = normal.firstIndex(of: native.windowNumber) else { return [] }
            return Array(normal[ownerIndex...].prefix(3))
        }
        let cluster = [native.windowNumber, interactive.windowNumber, visual.windowNumber]
        XCTAssertEqual(clusterOrder(), cluster)
        for button: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
            XCTAssertEqual(hit(try buttonCenter(button)), native.windowNumber)
        }
        let railPoint = CGPoint(x: interactive.frame.midX, y: interactive.frame.midY)
        XCTAssertEqual(hit(railPoint), interactive.windowNumber)

        // Before the AX move reaches our controller, native input must still win an actual overlap.
        native.setFrame(content, display: true)
        try await Task.sleep(for: .milliseconds(90))
        let closePoint = try buttonCenter(.closeButton)
        XCTAssertTrue(interactive.frame.contains(closePoint))
        XCTAssertEqual(hit(closePoint), native.windowNumber)
        controller.refresh()
        XCTAssertFalse(interactive.isVisible)
        XCTAssertFalse(visual.isVisible)
        native.setFrame(applied.toAppKitScreenRect, display: true)
        try await Task.sleep(for: .milliseconds(90))
        controller.refresh()
        XCTAssertTrue(interactive.isVisible)
        XCTAssertTrue(visual.isVisible)

        let foreground = NSWindow(contentRect: CGRect(x: interactive.frame.minX, y: native.frame.maxY - 70,
                                                      width: interactive.frame.width, height: 120),
                                  styleMask: .borderless, backing: .buffered, defer: false)
        foreground.isReleasedWhenClosed = false
        defer { foreground.close() }
        foreground.order(.above, relativeTo: interactive.windowNumber)
        try await Task.sleep(for: .milliseconds(90))
        XCTAssertEqual(clusterOrder().dropFirst().first, foreground.windowNumber)
        controller.refreshStacking()
        try await Task.sleep(for: .milliseconds(90))
        XCTAssertEqual(clusterOrder(), cluster)
        foreground.order(.above, relativeTo: native.windowNumber)
        for _ in 0..<3 { controller.refreshStacking() }
        try await Task.sleep(for: .milliseconds(90))
        XCTAssertEqual(clusterOrder(), cluster)
        XCTAssertEqual(hit(railPoint), foreground.windowNumber)
        XCTAssertEqual(hit(try buttonCenter(.zoomButton)), foreground.windowNumber)
        print("rail-top cluster=\(clusterOrder()) foregroundID=\(foreground.windowNumber) native and rail WindowServer hit targets verified")
    }

    func testFloatingGroupRailPanelsReserveGapAboveNativeWindow() {
        setUpWorkspacesForTests()
        config.windowTabs.enabled = true
        let workspace = Workspace.get(byName: "rail")
        let group = workspace.rootTilingContainer
        group.layout = .tabGroup
        let activeFrame = Rect(topLeftX: 191.25, topLeftY: 241.5, width: 475.5, height: 316.5)
        let activeWindow = TestWindow.new(id: 100, parent: group, rect: activeFrame)
        _ = TestWindow.new(id: 101, parent: group, rect: activeFrame)
        activeWindow.markAsMostRecentChild()
        let id = ObjectIdentifier(group)
        let controller = WindowTabStripPanelController.shared
        let savedStrips = TrayMenuModel.shared.windowTabStrips
        defer {
            TrayMenuModel.shared.windowTabStrips = savedStrips
            controller.clearMovingTabGroupChrome()
            controller.visualPanels.removeValue(forKey: id)
            controller.stripPanels.removeValue(forKey: id)
        }
        let groupFrame = windowTabGroupFrameRect(forActiveWindowContentRect: activeFrame)
        let base = WindowTabStripViewModel(
            id: id, workspaceName: workspace.name, frame: .zero, groupFrame: .zero,
            activeWindowId: activeWindow.windowId, activeWindowCornerRadius: 16, tabs: [], occludingFloatingWindowFrames: [],
        )
        let strip = controller.resizingTabGroupStrip(baseStrip: base, activeWindowRect: activeFrame)
        TrayMenuModel.shared.windowTabStrips = [strip]
        let visual = controller.visualPanel(for: id)
        let interactive = controller.stripPanel(for: id)
        visual.update(with: strip)
        interactive.update(with: strip)

        XCTAssertEqual(strip.frame, windowTabBarFrame(fromGroupFrame: groupFrame.toAppKitScreenRect.alignedToBackingPixels()))
        XCTAssertEqual(visual.currentPanelFrame, strip.frame)
        XCTAssertEqual(interactive.currentPanelFrame, strip.frame)
        XCTAssertEqual(visual.frame, interactive.frame)
        let activeTop = activeFrame.toAppKitScreenRect.maxY
        XCTAssertEqual(strip.frame.minY - activeTop, 6, accuracy: 0.5)
        XCTAssertEqual(visual.frame.minY - activeTop, 6, accuracy: 0.5)
        XCTAssertFalse(visual.frame.intersects(activeFrame.toAppKitScreenRect))
        XCTAssertTrue(visual.ignoresMouseEvents)

        let movedFrame = Rect(topLeftX: 241.25, topLeftY: 270.5, width: activeFrame.width, height: activeFrame.height)
        controller.updateMovingTabGroupChrome(window: activeWindow, activeWindowRect: movedFrame)
        let expectedRail = strip.frame.offsetBy(dx: 50, dy: -29)
        XCTAssertEqual(visual.currentPanelFrame, expectedRail)
        XCTAssertEqual(interactive.currentPanelFrame, expectedRail)
        XCTAssertEqual(visual.frame, interactive.frame)
        XCTAssertEqual(visual.frame.minY - movedFrame.toAppKitScreenRect.maxY, 6, accuracy: 0.5)
    }

    func testCompositedGroupMoveChromeDrawsOnlyTheRail() {
        let groupBounds = CGRect(x: 0, y: 0, width: 430, height: 300)
        let path = windowResizePreviewTabGroupRailPath(in: groupBounds, headerHeight: 36)
        XCTAssertEqual(path.boundingBoxOfPath, CGRect(x: 0, y: 0, width: 430, height: 36))
        XCTAssertTrue(path.contains(CGPoint(x: 215, y: 18)))
        for point in [CGPoint(x: 1, y: 166), CGPoint(x: 215, y: 299), CGPoint(x: 429, y: 166),
                      CGPoint(x: 215, y: 39), CGPoint(x: 1, y: 35)] {
            XCTAssertFalse(path.contains(point), "\(point) must be clear")
        }
    }

    func testTabStripBlankSpaceBetweenTabsMovesGroup() {
        let firstTabStart = windowTabStripContentHorizontalPadding
        XCTAssertFalse(isWindowTabStripScrollBackgroundDragStart(
            localX: firstTabStart + 60, contentMinX: 0, tabWidth: 120, tabCount: 2,
        ))
        XCTAssertTrue(isWindowTabStripScrollBackgroundDragStart(
            localX: firstTabStart + 120 + windowTabStripTabSpacing / 2,
            contentMinX: 0, tabWidth: 120, tabCount: 2,
        ))
    }

    func testTabStripGroupDragCoversVerticalMarginsAndViewportRunout() {
        for point in [CGPoint(x: 50, y: 1), CGPoint(x: 50, y: 34), CGPoint(x: 281, y: 17)] {
            XCTAssertTrue(isWindowTabStripChromeGroupDragStart(
                point: point, stripHeight: 36, itemHeight: 26, viewportWidth: 278,
                contentMinX: 0, tabWidth: 120, tabCount: 2,
            ))
        }
        XCTAssertFalse(isWindowTabStripChromeGroupDragStart(
            point: CGPoint(x: 50, y: 17), stripHeight: 36, itemHeight: 26, viewportWidth: 278,
            contentMinX: -80, tabWidth: 120, tabCount: 2,
        ))
    }

    func testFreeTabGroupMovementUsesInitialPointerAndKeepsChromeAnchoredToObservedFrame() {
        let frame = Rect(topLeftX: 200, topLeftY: 300, width: 500, height: 300)
        let target = freeTabGroupTargetPosition(base: frame, start: CGPoint(x: 230, y: 275),
                                                current: CGPoint(x: 530, y: 450))
        XCTAssertEqual(target, CGPoint(x: 500, y: 475))
        let measured = Rect(topLeftX: 497, topLeftY: 474, width: 500, height: 300)
        let controller = WindowTabStripPanelController.shared
        let strip = WindowTabStripViewModel(
            id: ObjectIdentifier(controller), workspaceName: "tab", frame: .zero, groupFrame: .zero,
            activeWindowId: 100, activeWindowCornerRadius: 6, tabs: [], occludingFloatingWindowFrames: [],
        )
        let live = controller.resizingTabGroupStrip(baseStrip: strip, activeWindowRect: measured)
        let groupFrame = windowTabGroupFrameRect(forActiveWindowContentRect: measured)
        XCTAssertEqual(live.groupFrame, groupFrame.toAppKitScreenRect.alignedToBackingPixels())
        XCTAssertEqual(live.frame, windowTabBarRect(forGroupFrameRect: groupFrame).toAppKitScreenRect.alignedToBackingPixels())
        XCTAssertEqual(live.activeWindowId, strip.activeWindowId)
    }

    func testTabChromeRelativeOrderDetectsExternalInterposerWithoutRaisingOwner() {
        let foreground = 90, strip = 10, owner = 20, shell = 30
        XCTAssertFalse(windowTabChromeIsAdjacent(
            panel: strip, owner: owner, order: .above, windows: [strip, foreground, owner, shell],
        ))
        XCTAssertFalse(windowTabChromeIsAdjacent(
            panel: shell, owner: owner, order: .below, windows: [strip, owner, foreground, shell],
        ))
        XCTAssertTrue(windowTabChromeIsAdjacent(
            panel: strip, owner: owner, order: .above, windows: [foreground, strip, owner, shell],
        ))
        XCTAssertTrue(windowTabChromeIsAdjacent(
            panel: shell, owner: owner, order: .below, windows: [foreground, strip, owner, shell],
        ))
        XCTAssertFalse(windowTabChromeIsAdjacent(
            panel: strip, owner: owner, order: .above, windows: [foreground, strip, shell],
        ))
    }

    func testTabChromeStackingKeepsVisibleOwnerAtItsOwnLayer() {
        func info(_ id: Int, _ level: NSWindow.Level, alpha: Double = 1) -> [String: Any] {
            [kCGWindowNumber as String: id, kCGWindowLayer as String: level.rawValue, kCGWindowAlpha as String: alpha]
        }
        let owner = 20
        let strip = 10
        let foreground = 90
        let windows = [
            info(70, .modalPanel), info(foreground, .floating), info(strip, .floating),
            info(owner, .floating), info(40, .floating, alpha: 0), info(50, .normal),
        ]
        let windowsByLevel = windowTabChromeWindowOrder(windows)
        let order = windowsByLevel[NSWindow.Level.floating.rawValue] ?? []
        XCTAssertEqual(order, [foreground, strip, owner])
        XCTAssertTrue(windowTabChromeIsAdjacent(panel: strip, owner: owner, order: .above, windows: order))
        XCTAssertEqual(windowsByLevel[NSWindow.Level.modalPanel.rawValue], [70])
        XCTAssertEqual(windowsByLevel[NSWindow.Level.normal.rawValue], [50])
    }

    func testNativeFreeTabGroupMoveYieldsToResizeWithoutDetaching() {
        setUpWorkspacesForTests()
        let workspace = Workspace.get(byName: "tab group")
        XCTAssertTrue(workspace.focusWorkspace())
        let group = workspace.rootTilingContainer
        group.layout = .tabGroup
        config.forceTiling = false
        config.windowTabs.enabled = true
        let window = TestWindow.new(id: 101, parent: group)
        let other = TestWindow.new(id: 102, parent: group)
        window.markAsMostRecentChild()
        let frame = Rect(topLeftX: 20, topLeftY: 25, width: 600, height: 400)
        group.lastAppliedLayoutPhysicalRect = frame
        let driver = WindowMouseInteractionDriver.shared
        defer { cancelManipulatedWithMouseState() }
        XCTAssertTrue(driver.startTabGroupMove(window, origin: .window, frame: frame))
        XCTAssertTrue(driver.ownsNativeFreeTabGroupMove(window))
        driver.noteFreeWindowResize(window, isLeftButtonDown: true)
        XCTAssertFalse(driver.ownsNativeFreeTabGroupMove(window))
        XCTAssertTrue(driver.isResizingFreeWindow(window))
        XCTAssertEqual(group.children, [window, other])
    }

    func testBlankStripMoveDoesNotWriteAfterActiveTabChanges() async throws {
        let (window, other, frame, start) = makeFreeTabGroupDrag()
        defer { clearPendingWindowDragIntent(); cancelManipulatedWithMouseState() }
        let driver = WindowMouseInteractionDriver.shared
        let generation = driver.interactionGeneration
        other.markAsMostRecentChild()
        driver.renderMoveFrame(force: true, mouseLocation: CGPoint(x: start.x + 90, y: start.y + 75))
        let afterRender = try await window.getAxRect()
        XCTAssertEqual(afterRender, frame)
        await driver.flushBeforeMouseUp(generation: generation, releasePoint: CGPoint(x: start.x + 130, y: start.y + 100), releaseModifiers: [])
        let afterRelease = try await window.getAxRect()
        XCTAssertEqual(afterRelease, frame)
    }

    func testBlankStripReleaseReservesRailAtUsableTop() async throws {
        let (window, _, frame, start) = makeFreeTabGroupDrag()
        defer { clearPendingWindowDragIntent(); cancelManipulatedWithMouseState() }
        let driver = WindowMouseInteractionDriver.shared
        await driver.flushBeforeMouseUp(generation: driver.interactionGeneration,
                                        releasePoint: CGPoint(x: start.x + 50, y: start.y - 25), releaseModifiers: [])
        let moved = try await window.getAxRect()
        XCTAssertEqual(moved?.topLeftCorner, CGPoint(x: frame.minX + 50, y: 42))
    }

    func testBlankStripReleaseDoesNotWriteAfterWorkspaceHides() async throws {
        let (window, _, frame, start) = makeFreeTabGroupDrag()
        defer { clearPendingWindowDragIntent(); cancelManipulatedWithMouseState() }
        let driver = WindowMouseInteractionDriver.shared
        let generation = driver.interactionGeneration
        XCTAssertTrue(Workspace.get(byName: "other workspace").focusWorkspace())
        XCTAssertEqual(window.nodeWorkspace?.isVisible, false)
        await driver.flushBeforeMouseUp(generation: generation, releasePoint: CGPoint(x: start.x + 150, y: start.y + 80), releaseModifiers: [])
        let afterRelease = try await window.getAxRect()
        XCTAssertEqual(afterRelease, frame)
    }

    func testBlankStripReleaseDoesNotWriteAfterGroupReassignment() async throws {
        let (window, _, frame, start) = makeFreeTabGroupDrag()
        defer { clearPendingWindowDragIntent(); cancelManipulatedWithMouseState() }
        let driver = WindowMouseInteractionDriver.shared
        let generation = driver.interactionGeneration
        let root = try XCTUnwrap(window.nodeWorkspace?.rootTilingContainer)
        let differentGroup = TilingContainer(parent: root, adaptiveWeight: WEIGHT_AUTO, .v, .tabGroup, index: INDEX_BIND_LAST)
        TestWindow.new(id: 103, parent: differentGroup)
        window.bind(to: differentGroup, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        window.markAsMostRecentChild()
        XCTAssertTrue(differentGroup.tabActiveWindow === window)
        await driver.flushBeforeMouseUp(generation: generation, releasePoint: CGPoint(x: start.x + 65, y: start.y + 50), releaseModifiers: [])
        let afterRelease = try await window.getAxRect()
        XCTAssertEqual(afterRelease, frame)
    }

    func testBlankStripReleaseUsesOnlyItsOwnGestureGeneration() async throws {
        let (window, other, frame, start) = makeFreeTabGroupDrag()
        defer { clearPendingWindowDragIntent(); cancelManipulatedWithMouseState() }
        let driver = WindowMouseInteractionDriver.shared
        let oldGeneration = driver.interactionGeneration
        driver.cancelTabGroupMoveIfPresent()
        XCTAssertTrue(driver.startTabGroupMove(window, origin: .tabStrip, frame: frame, stripPointerStart: start))
        let currentGeneration = driver.interactionGeneration
        XCTAssertNotEqual(currentGeneration, oldGeneration)

        await driver.flushBeforeMouseUp(generation: oldGeneration, releasePoint: CGPoint(x: start.x + 200, y: start.y + 200), releaseModifiers: [])
        let afterOldRelease = try await window.getAxRect()
        XCTAssertEqual(afterOldRelease, frame)
        XCTAssertTrue(driver.tabGroupMove?.window === window)

        await driver.flushBeforeMouseUp(generation: currentGeneration, releasePoint: CGPoint(x: start.x + 42, y: start.y + 57), releaseModifiers: [])
        let afterCurrentRelease = try await window.getAxRect()
        XCTAssertEqual(afterCurrentRelease?.topLeftCorner, CGPoint(x: frame.minX + 42, y: frame.minY + 57))
        XCTAssertTrue(window.nearestWindowTabGroup === other.nearestWindowTabGroup)
    }

    private func makeFreeTabGroupDrag() -> (TestWindow, TestWindow, Rect, CGPoint) {
        setUpWorkspacesForTests()
        let workspace = Workspace.get(byName: "tab group")
        XCTAssertTrue(workspace.focusWorkspace())
        let group = workspace.rootTilingContainer
        group.layout = .tabGroup
        config.forceTiling = false
        config.windowTabs.enabled = true
        let frame = Rect(topLeftX: 20, topLeftY: 25, width: 600, height: 400)
        let window = TestWindow.new(id: 101, parent: group, rect: frame)
        let other = TestWindow.new(id: 102, parent: group)
        window.markAsMostRecentChild()
        group.lastAppliedLayoutPhysicalRect = frame
        let start = CGPoint(x: 100, y: 20)
        MousePointerTracker.shared.note(point: start)
        XCTAssertTrue(WindowMouseInteractionDriver.shared.startTabGroupMove(
            window, origin: .tabStrip, frame: frame, stripPointerStart: start,
        ))
        return (window, other, frame, start)
    }

    func testTiledBlankStripDragStartsCompositedGroupPreview() {
        setUpWorkspacesForTests()
        defer { clearPendingWindowDragIntent(); cancelManipulatedWithMouseState() }
        let workspace = Workspace.get(byName: "tab group")
        XCTAssertTrue(workspace.focusWorkspace())
        let group = workspace.rootTilingContainer
        group.layout = .tabGroup
        config.forceTiling = true
        config.windowTabs.enabled = true
        let frame = Rect(topLeftX: 20, topLeftY: 25, width: 600, height: 400)
        let window = TestWindow.new(id: 101, parent: group, rect: frame)
        TestWindow.new(id: 102, parent: group)
        window.markAsMostRecentChild()
        group.lastAppliedLayoutPhysicalRect = frame

        let start = CGPoint(x: 100, y: 20)
        MousePointerTracker.shared.note(point: CGPoint(x: 135, y: 80))
        updateMoveFromTabStrip(window.windowId, groupDragStart: start)
        let preview = WindowMouseInteractionDriver.shared.dragSourcePreviewState
        XCTAssertEqual(preview?.windowId, window.windowId)
        XCTAssertEqual(preview?.subject, .group)
        XCTAssertEqual(preview?.mouseOffset, CGPoint(x: start.x - frame.minX, y: start.y - frame.minY))
        XCTAssertTrue(WindowResizePreviewPanel.shared.isVisible)

        let driver = WindowMouseInteractionDriver.shared
        driver.startResize(windowId: window.windowId)
        XCTAssertEqual(driver.resizeSession?.windowId, window.windowId)
        XCTAssertNil(driver.tabGroupMove)
        XCTAssertNil(driver.moveSession)
    }

    func testCrossWorkspaceMoveHintStillWorks() {
        setUpWorkspacesForTests()
        clearPendingWindowDragIntent()
        let main = WindowTabsTestMonitor(
            monitorAppKitNsScreenScreensId: 1,
            name: "Main",
            rect: Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080),
            visibleRect: Rect(topLeftX: 0, topLeftY: 0, width: 1920, height: 1080),
            isMain: true,
        )
        let secondary = WindowTabsTestMonitor(
            monitorAppKitNsScreenScreensId: 2,
            name: "Secondary",
            rect: Rect(topLeftX: 1920, topLeftY: 0, width: 1920, height: 1080),
            visibleRect: Rect(topLeftX: 1920, topLeftY: 0, width: 1920, height: 1080),
            isMain: false,
        )
        setMonitorsForTests([main, secondary])
        defer { clearPendingWindowDragIntent() }

        let sourceWorkspace = Workspace.get(byName: "source")
        XCTAssertTrue(sourceWorkspace.focusWorkspace())
        let source = TestWindow.new(id: 1, parent: sourceWorkspace.rootTilingContainer)
        source.lastAppliedLayoutPhysicalRect = Rect(topLeftX: 0, topLeftY: 0, width: 220, height: 180)

        let targetWorkspace = Workspace.get(byName: "target")
        targetWorkspace.seedMonitorIfNeeded(secondary)
        XCTAssertTrue(secondary.setActiveWorkspace(targetWorkspace))
        let mouseLocation = targetWorkspace.workspaceMonitor.visibleRectPaddedByOuterGaps.center

        XCTAssertTrue(updatePendingWindowDragIntent(
            sourceWindow: source,
            mouseLocation: mouseLocation,
            subject: .window,
            detachOrigin: .window,
        ))

        XCTAssertEqual(debugPendingWindowDragIntentSummary()?.kind, .moveToWorkspace(workspaceName: targetWorkspace.name))
    }

    @MainActor
    func testCrossWorkspaceDragOverTargetWindowOffersSurfaceIntent() {
        setUpWorkspacesForTests()
        clearPendingWindowDragIntent()
        defer { clearPendingWindowDragIntent() }

        let sourceWorkspace = Workspace.get(byName: "source")
        let source = TestWindow.new(id: 1, parent: sourceWorkspace.rootTilingContainer)
        source.lastAppliedLayoutPhysicalRect = Rect(topLeftX: 0, topLeftY: 0, width: 220, height: 180)

        let targetWorkspace = Workspace.get(byName: "target")
        let target = TestWindow.new(id: 2, parent: targetWorkspace.rootTilingContainer)
        target.lastAppliedLayoutPhysicalRect = Rect(topLeftX: 120, topLeftY: 80, width: 420, height: 300)
        XCTAssertTrue(targetWorkspace.focusWorkspace())

        XCTAssertTrue(updatePendingWindowDragIntent(
            sourceWindow: source,
            mouseLocation: target.stackSplitDropZoneRect(position: .left).orDie().center,
            subject: .window,
            detachOrigin: .window,
        ))

        XCTAssertEqual(
            debugPendingWindowDragIntentSummary()?.kind,
            .stackSplit(targetWindowId: target.windowId, position: .left)
        )
    }

    @MainActor
    func testWindowTabStripGroupDragDefersToDetachedTabDrag() {
        setUpWorkspacesForTests()
        cancelManipulatedWithMouseState()

        XCTAssertTrue(beginWindowMoveWithMouseSessionIfNeeded(
            windowId: 42,
            subject: .window,
            detachOrigin: .tabStrip,
            startedInSidebar: false,
            anchorRect: nil,
        ))

        XCTAssertTrue(shouldDeferWindowTabStripGroupDragToDetachedTabDrag())
    }

    @MainActor
    func testWindowTabStripGroupDragEndIsIgnoredForDetachedTabDrags() {
        setUpWorkspacesForTests()
        cancelManipulatedWithMouseState()

        XCTAssertTrue(beginWindowMoveWithMouseSessionIfNeeded(
            windowId: 42,
            subject: .window,
            detachOrigin: .tabStrip,
            startedInSidebar: false,
            anchorRect: nil,
        ))

        XCTAssertFalse(shouldHandleWindowTabStripGroupDragEnd())
    }

    @MainActor
    func testWindowTabStripGroupDragEndRunsForGroupDrags() {
        setUpWorkspacesForTests()
        cancelManipulatedWithMouseState()

        XCTAssertTrue(beginWindowMoveWithMouseSessionIfNeeded(
            windowId: 42,
            subject: .group,
            detachOrigin: .window,
            startedInSidebar: false,
            anchorRect: nil,
        ))

        XCTAssertTrue(shouldHandleWindowTabStripGroupDragEnd())
    }

    func testWindowTabStripDragInProgressRecognizesDetachedTabDrag() {
        XCTAssertTrue(isWindowTabStripDragInProgress(
            kind: .move,
            subject: .window,
            detachOrigin: .tabStrip,
            startedInSidebar: false,
        ))
    }

    func testWindowTabStripDragInProgressRecognizesGroupDrag() {
        XCTAssertTrue(isWindowTabStripDragInProgress(
            kind: .move,
            subject: .group,
            detachOrigin: .window,
            startedInSidebar: false,
        ))
    }

    func testTabStripOriginatedDragKeepsTabStripMouseEventsEnabled() {
        XCTAssertFalse(shouldIgnoreWindowTabStripMouseEventsDuringDrag(detachOrigin: .tabStrip))
        XCTAssertTrue(shouldIgnoreWindowTabStripMouseEventsDuringDrag(detachOrigin: .window))
    }

    func testTabStripReentryTargetIndexTracksPointerPosition() {
        let stripRect = Rect(topLeftX: 100, topLeftY: 20, width: 420, height: 44)
        let tabWidth = windowTabStripTabWidth(stripWidth: stripRect.width, count: 3)
        let firstTabMinX = stripRect.minX + windowTabStripContentHorizontalPadding
        let secondTabCenterX = firstTabMinX + tabWidth + windowTabStripTabSpacing + tabWidth / 2

        XCTAssertEqual(
            tabReentryTargetIndex(mouseLocation: CGPoint(x: 120, y: 40), tabStripRect: stripRect, tabCount: 3, sourceIndex: 0),
            0
        )
        XCTAssertEqual(
            tabReentryTargetIndex(mouseLocation: CGPoint(x: secondTabCenterX - 1, y: 40), tabStripRect: stripRect, tabCount: 3, sourceIndex: 0),
            0
        )
        XCTAssertEqual(
            tabReentryTargetIndex(mouseLocation: CGPoint(x: secondTabCenterX + 1, y: 40), tabStripRect: stripRect, tabCount: 3, sourceIndex: 0),
            1
        )
    }

    func testTabStripReentryTargetIndexAdjustsForSourceRemovalWhenDraggingBackward() {
        let stripRect = Rect(topLeftX: 100, topLeftY: 20, width: 420, height: 44)
        let tabWidth = windowTabStripTabWidth(stripWidth: stripRect.width, count: 3)
        let firstTabCenterX = stripRect.minX + windowTabStripContentHorizontalPadding + tabWidth / 2

        XCTAssertEqual(
            tabReentryTargetIndex(mouseLocation: CGPoint(x: firstTabCenterX - 1, y: 40), tabStripRect: stripRect, tabCount: 3, sourceIndex: 2),
            0
        )
        XCTAssertEqual(
            tabReentryTargetIndex(mouseLocation: CGPoint(x: firstTabCenterX + 1, y: 40), tabStripRect: stripRect, tabCount: 3, sourceIndex: 2),
            1
        )
    }

    func testTabStripReentrySourceVisualOffsetTracksPointerSmoothly() {
        let stripRect = Rect(topLeftX: 100, topLeftY: 20, width: 420, height: 54)
        let middle = tabReentrySourceVisualOffset(
            mouseLocation: CGPoint(x: 310, y: 40),
            tabStripRect: stripRect,
            tabCount: 3,
            sourceIndex: 1
        )
        let right = tabReentrySourceVisualOffset(
            mouseLocation: CGPoint(x: 350, y: 40),
            tabStripRect: stripRect,
            tabCount: 3,
            sourceIndex: 1
        )

        XCTAssertGreaterThan(right, middle)
    }

    @MainActor
    func testDetachedTabReentryReordersWithinCurrentTabGroup() {
        setUpWorkspacesForTests()
        let workspace = Workspace.get(byName: "tabs")
        let tabGroup = TilingContainer(parent: workspace.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, .v, .tabGroup, index: INDEX_BIND_LAST)
        let first = TestWindow.new(id: 1, parent: tabGroup)
        let second = TestWindow.new(id: 2, parent: tabGroup)
        let third = TestWindow.new(id: 3, parent: tabGroup)

        XCTAssertTrue(reorderWindowTabInCurrentGroup(third, toIndex: 1))
        XCTAssertEqual(tabGroup.children.compactMap { ($0 as? Window)?.windowId }, [first.windowId, third.windowId, second.windowId])
    }

    func testCompositedGroupPreviewOnlyRunsForTabStripOriginatedGroupDrags() {
        XCTAssertTrue(shouldShowCompositedGroupMovePreview(
            subject: .group,
            startedInSidebar: false,
        ))
        XCTAssertFalse(shouldShowCompositedGroupMovePreview(
            subject: .group,
            startedInSidebar: true,
        ))
        XCTAssertFalse(shouldShowCompositedGroupMovePreview(
            subject: .window,
            startedInSidebar: false,
        ))
    }

    func testWindowTabStripLayoutMatchesNextChromeMetrics() {
        let stripWidth: CGFloat = 360
        let expectedViewportWidth = stripWidth
            - 16
            - windowTabStripReservedGroupHandleWidth()
            - windowTabStripTrailingGroupDragGutterWidth
            - 18
        let expectedTabsWidth = expectedViewportWidth
            - (windowTabStripContentPadding() * 2)

        XCTAssertEqual(windowTabStripScrollViewportWidth(stripWidth: stripWidth), expectedViewportWidth)
        XCTAssertEqual(windowTabStripAvailableTabsWidth(stripWidth: stripWidth), expectedTabsWidth)
        XCTAssertEqual(windowTabStripTabWidth(stripWidth: stripWidth, count: 1), 240)
        XCTAssertEqual(windowTabStripTabWidth(stripWidth: stripWidth, count: 2), 132)
        XCTAssertEqual(windowTabStripTabWidth(stripWidth: stripWidth, count: 3), windowTabStripMinimumTabWidth)
        XCTAssertLessThanOrEqual(
            CGFloat(2) * windowTabStripTabWidth(stripWidth: stripWidth, count: 2)
                + windowTabStripTabSpacing
                + windowTabStripContentPadding() * 2,
            windowTabStripScrollViewportWidth(stripWidth: stripWidth)
        )
        XCTAssertGreaterThan(
            CGFloat(3) * windowTabStripTabWidth(stripWidth: stripWidth, count: 3)
                + CGFloat(2) * windowTabStripTabSpacing
                + windowTabStripContentPadding() * 2,
            windowTabStripScrollViewportWidth(stripWidth: stripWidth)
        )
        XCTAssertLessThan(windowTabStripAvailableTabsWidth(stripWidth: stripWidth), stripWidth)
    }

    func testWindowTabStripScrollBackgroundDragIgnoresTabPills() {
        let tabWidth: CGFloat = 120
        let tabsStart = windowTabStripContentHorizontalPadding
        let tabsEnd = tabsStart + tabWidth * 2 + windowTabStripTabSpacing

        XCTAssertFalse(isWindowTabStripScrollBackgroundDragStart(
            localX: tabsStart + 12,
            contentMinX: 0,
            tabWidth: tabWidth,
            tabCount: 2,
        ))
        XCTAssertFalse(isWindowTabStripScrollBackgroundDragStart(
            localX: tabsEnd - 12,
            contentMinX: 0,
            tabWidth: tabWidth,
            tabCount: 2,
        ))
        XCTAssertTrue(isWindowTabStripScrollBackgroundDragStart(
            localX: tabsEnd + 12,
            contentMinX: 0,
            tabWidth: tabWidth,
            tabCount: 2,
        ))
    }

    func testWindowTabStripLeadingFadeOnlyAppearsAfterScrollingFromLeftEdge() {
        let stripWidth: CGFloat = 240

        XCTAssertEqual(windowTabLeadingScrollFadeWidth(
            isScrollable: true,
            contentMinX: 0,
            stripWidth: stripWidth,
        ), 0)
        XCTAssertEqual(windowTabLeadingScrollFadeWidth(
            isScrollable: true,
            contentMinX: -windowTabStripContentHorizontalPadding - 0.5,
            stripWidth: stripWidth,
        ), 0)
        XCTAssertEqual(windowTabLeadingScrollFadeWidth(
            isScrollable: false,
            contentMinX: -12,
            stripWidth: stripWidth,
        ), 0)
        XCTAssertGreaterThan(windowTabLeadingScrollFadeWidth(
            isScrollable: true,
            contentMinX: -windowTabStripContentHorizontalPadding - 2,
            stripWidth: stripWidth,
        ), 0)
    }

    func testWindowTabStripTrailingFadeTracksScrollableContent() {
        let stripWidth: CGFloat = 240
        let viewportWidth: CGFloat = 180

        XCTAssertEqual(windowTabTrailingScrollFadeWidth(
            isScrollable: false,
            contentMaxX: viewportWidth + 24,
            viewportWidth: viewportWidth,
            stripWidth: stripWidth,
        ), 0)
        XCTAssertEqual(windowTabTrailingScrollFadeWidth(
            isScrollable: true,
            contentMaxX: viewportWidth,
            viewportWidth: viewportWidth,
            stripWidth: stripWidth,
        ), 0)
        XCTAssertEqual(windowTabTrailingScrollFadeWidth(
            isScrollable: true,
            contentMaxX: viewportWidth + windowTabStripContentHorizontalPadding + 0.5,
            viewportWidth: viewportWidth,
            stripWidth: stripWidth,
        ), 0)
        XCTAssertGreaterThan(windowTabTrailingScrollFadeWidth(
            isScrollable: true,
            contentMaxX: viewportWidth + windowTabStripContentHorizontalPadding + 2,
            viewportWidth: viewportWidth,
            stripWidth: stripWidth,
        ), 0)
    }

    @MainActor
    func testHudPanelBaseDoesNotPaintSystemHudBackdrop() {
        let panel = NSPanelHud()

        XCTAssertFalse(panel.styleMask.contains(.hudWindow))
        XCTAssertFalse(panel.isOpaque)
    }

    @MainActor
    func testResizePreviewWeightMapDoesNotMutateWeightsUntilCommit() {
        setUpWorkspacesForTests()
        let workspace = Workspace.get(byName: "tabs")
        let root = workspace.rootTilingContainer
        root.changeOrientation(.h)
        root.layout = .tiles

        let left = TestWindow.new(id: 1, parent: root, adaptiveWeight: 500)
        let right = TestWindow.new(id: 2, parent: root, adaptiveWeight: 500)
        left.lastAppliedLayoutPhysicalRect = Rect(topLeftX: 0, topLeftY: 0, width: 500, height: 400)
        left.lastAppliedLayoutVirtualRect = left.lastAppliedLayoutPhysicalRect
        right.lastAppliedLayoutPhysicalRect = Rect(topLeftX: 500, topLeftY: 0, width: 500, height: 400)
        right.lastAppliedLayoutVirtualRect = right.lastAppliedLayoutPhysicalRect

        let proposedRect = Rect(topLeftX: 0, topLeftY: 0, width: 620, height: 400)
        let weightMap = proposedResizeWeightMap(left, rect: proposedRect).orDie()

        XCTAssertEqual(left.hWeight, 500)
        XCTAssertEqual(right.hWeight, 500)
        XCTAssertEqual(weightMap.weight(for: left, orientation: .h), 620)
        XCTAssertEqual(weightMap.weight(for: right, orientation: .h), 380)

        applyResizeWithMouse(left, rect: proposedRect)

        XCTAssertEqual(left.hWeight, 620)
        XCTAssertEqual(right.hWeight, 380)
        cancelManipulatedWithMouseState()
    }

    @MainActor
    func testResizePreviewStopsBeforeTiledSiblingWouldOverlap() {
        setUpWorkspacesForTests()
        let workspace = Workspace.get(byName: "tabs")
        let root = workspace.rootTilingContainer
        root.changeOrientation(.h)
        root.layout = .tiles

        let left = TestWindow.new(id: 1, parent: root, adaptiveWeight: 500)
        let right = TestWindow.new(id: 2, parent: root, adaptiveWeight: 500)
        left.lastAppliedLayoutPhysicalRect = Rect(topLeftX: 0, topLeftY: 0, width: 500, height: 400)
        left.lastAppliedLayoutVirtualRect = left.lastAppliedLayoutPhysicalRect
        right.lastAppliedLayoutPhysicalRect = Rect(topLeftX: 500, topLeftY: 0, width: 500, height: 400)
        right.lastAppliedLayoutVirtualRect = right.lastAppliedLayoutPhysicalRect

        let excessiveRect = Rect(topLeftX: 0, topLeftY: 0, width: 2_000, height: 400)
        let weightMap = proposedResizeWeightMap(left, rect: excessiveRect).orDie()

        XCTAssertEqual(weightMap.weight(for: left, orientation: .h), 920)
        XCTAssertEqual(weightMap.weight(for: right, orientation: .h), minimumTiledResizeWeight)
        XCTAssertEqual(left.hWeight, 500)
        XCTAssertEqual(right.hWeight, 500)
    }

    @MainActor
    func testResizePreviewCreatesSurfaceForEveryPassivePane() {
        setUpWorkspacesForTests()
        let workspace = Workspace.get(byName: "three-panes")
        let root = workspace.rootTilingContainer
        root.changeOrientation(.h)
        root.layout = .tiles

        let left = TestWindow.new(id: 1, parent: root, adaptiveWeight: 400)
        let middle = TestWindow.new(id: 2, parent: root, adaptiveWeight: 400)
        let right = TestWindow.new(id: 3, parent: root, adaptiveWeight: 400)
        for (index, window) in [left, middle, right].enumerated() {
            let rect = Rect(topLeftX: CGFloat(index) * 400, topLeftY: 0, width: 400, height: 600)
            window.lastAppliedLayoutPhysicalRect = rect
            window.lastAppliedLayoutVirtualRect = rect
        }

        let proposedRect = Rect(topLeftX: 0, topLeftY: 0, width: 500, height: 600)
        let weightMap = proposedResizeWeightMap(left, rect: proposedRect).orDie()
        let items = windowResizePreviewItems(
            in: workspace,
            weightMap: weightMap,
            excludingActiveWindowId: left.windowId,
        )

        XCTAssertEqual(Set(items.map(\.id)), [middle.windowId, right.windowId])
    }

    func testWindowTabStripDragInProgressIgnoresRegularWindowMove() {
        XCTAssertFalse(isWindowTabStripDragInProgress(
            kind: .move,
            subject: .window,
            detachOrigin: .window,
            startedInSidebar: false,
        ))
        XCTAssertFalse(isWindowTabStripDragInProgress(
            kind: .move,
            subject: .group,
            detachOrigin: .window,
            startedInSidebar: true,
        ))
    }

}
