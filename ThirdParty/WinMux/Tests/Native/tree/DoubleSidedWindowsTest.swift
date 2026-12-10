@testable import AppBundle
import AppKit
import XCTest

@MainActor
final class DoubleSidedWindowsTest: XCTestCase {
    func testClosingBackdropWaitsForTheNativeSuccessorAndItsFinalSlot() {
        let grouped = Rect(topLeftX: 520, topLeftY: 358, width: 670, height: 402)
        let standalone = Rect(topLeftX: 520, topLeftY: 394, width: 670, height: 366)
        let parked = Rect(topLeftX: 1709, topLeftY: 1080, width: 670, height: 366)

        XCTAssertFalse(canWithdrawTabBackdrop(frame: parked, expected: standalone, isFocused: true, isOpaque: true, isAboveBackdrop: true))
        XCTAssertFalse(canWithdrawTabBackdrop(frame: standalone, expected: grouped, isFocused: true, isOpaque: true, isAboveBackdrop: true))
        XCTAssertFalse(canWithdrawTabBackdrop(frame: standalone, expected: standalone, isFocused: false, isOpaque: true, isAboveBackdrop: true))
        XCTAssertFalse(canWithdrawTabBackdrop(frame: standalone, expected: standalone, isFocused: true, isOpaque: false, isAboveBackdrop: true))
        XCTAssertFalse(canWithdrawTabBackdrop(frame: standalone, expected: standalone, isFocused: true, isOpaque: true, isAboveBackdrop: false))
        XCTAssertTrue(canWithdrawTabBackdrop(frame: standalone, expected: standalone, isFocused: true, isOpaque: true, isAboveBackdrop: true))
    }
    func testStandbySurfaceExceptionDoesNotExcludeIndependentWindowsFromFlipBackdrop() {
        let body = CGRect(x: 520, y: 358, width: 670, height: 402)
        let capturedRegion = body.insetBy(dx: -64, dy: -64)
        let accessory = CGRect(x: 526, y: 364, width: 66, height: 20)
        let haloWindow = CGRect(x: 490, y: 315, width: 20, height: 20)
        let crossingWindow = CGRect(x: 510, y: 364, width: 66, height: 20)

        XCTAssertFalse(tabStandbyInterposerBlocks(frame: accessory, standbyFrame: body, region: body, isUnmanagedPeerSurface: true))
        XCTAssertTrue(tabStandbyInterposerBlocks(frame: accessory, standbyFrame: body, region: body, isUnmanagedPeerSurface: false))
        XCTAssertFalse(tabStandbyInterposerBlocks(frame: haloWindow, standbyFrame: body, region: body, isUnmanagedPeerSurface: false))
        XCTAssertTrue(tabStandbyInterposerBlocks(frame: haloWindow, standbyFrame: body, region: capturedRegion, isUnmanagedPeerSurface: false))
        XCTAssertTrue(tabStandbyInterposerBlocks(frame: crossingWindow, standbyFrame: body, region: capturedRegion, isUnmanagedPeerSurface: true))
    }
    func testFlipBackdropLeavesRoomForLiveRail() throws {
        let panelFrame = CGRect(x: 200, y: 120, width: 640, height: 470)
        let railFrame = CGRect(x: 264, y: 549, width: 512, height: 36)
        let path = try XCTUnwrap(doubleSidedBackdropMaskPath(panelFrame: panelFrame, railFrame: railFrame))

        XCTAssertEqual(path.boundingBoxOfPath, CGRect(origin: .zero, size: panelFrame.size))
        XCTAssertFalse(path.contains(CGPoint(x: 320, y: 449), using: .evenOdd))
        XCTAssertTrue(path.contains(CGPoint(x: 320, y: 425), using: .evenOdd))
        XCTAssertTrue(path.contains(CGPoint(x: 320, y: 200), using: .evenOdd))
        XCTAssertNil(doubleSidedBackdropMaskPath(panelFrame: panelFrame, railFrame: railFrame.offsetBy(dx: 0, dy: 50)))
    }

    func testBodyClickTargetsPairButDoesNotPassThroughOtherWindows() {
        setUpWorkspacesForTests()
        let saved = UserDefaults.standard.object(forKey: "doubleSidedWindows")
        defer { UserDefaults.standard.set(saved, forKey: "doubleSidedWindows") }
        var settings = ExperimentalUISettings()
        settings.doubleSidedWindows = true
        config.windowTabs.enabled = true
        let group = Workspace.get(byName: "pair").rootTilingContainer
        group.layout = .tabGroup
        let front = TestWindow.new(id: 1, parent: group)
        _ = TestWindow.new(id: 2, parent: group)
        front.markAsMostRecentChild()
        let rect = CGRect(x: 100, y: 100, width: 600, height: 400)
        let pair: [String: Any] = [
            kCGWindowNumber as String: UInt32(1),
            kCGWindowBounds as String: rect.dictionaryRepresentation,
            kCGWindowAlpha as String: 1.0,
        ]
        let point = CGPoint(x: 400, y: 300)
        XCTAssertEqual(doubleSidedWindowId(at: point, in: [pair]), 1)
        XCTAssertNil(doubleSidedWindowId(at: CGPoint(x: 50, y: 50), in: [pair]))
        var coveringWindow = pair
        coveringWindow[kCGWindowNumber as String] = UInt32(999)
        XCTAssertNil(doubleSidedWindowId(at: point, in: [coveringWindow, pair]))
        coveringWindow[kCGWindowAlpha as String] = 0.0
        XCTAssertEqual(doubleSidedWindowId(at: point, in: [coveringWindow, pair]), 1)
    }

    func testOptionTabShortcutDoesNotClaimOtherTabCombinations() {
        XCTAssertTrue(isDoubleSidedFlipShortcut(keyCode: 48, flags: .maskAlternate))
        XCTAssertTrue(isDoubleSidedFlipShortcut(keyCode: 48, flags: [.maskAlternate, .maskAlphaShift]))
        XCTAssertFalse(isDoubleSidedFlipShortcut(keyCode: 48, flags: []))
        XCTAssertFalse(isDoubleSidedFlipShortcut(keyCode: 48, flags: .maskCommand))
        XCTAssertFalse(isDoubleSidedFlipShortcut(keyCode: 48, flags: [.maskAlternate, .maskCommand]))
        XCTAssertFalse(isDoubleSidedFlipShortcut(keyCode: 48, flags: [.maskAlternate, .maskControl]))
        XCTAssertFalse(isDoubleSidedFlipShortcut(keyCode: 48, flags: [.maskAlternate, .maskShift]))
        XCTAssertFalse(isDoubleSidedFlipShortcut(keyCode: 49, flags: .maskAlternate))
    }

    func testClickTolerancePreservesDrags() {
        XCTAssertFalse(doubleSidedClickMoved(from: .zero, to: CGPoint(x: 4, y: 0)))
        XCTAssertTrue(doubleSidedClickMoved(from: .zero, to: CGPoint(x: 4, y: 1)))
        XCTAssertTrue(doubleSidedClickMoved(from: .zero, to: CGPoint(x: -5, y: 0)))
    }

    func testPairKeepsTabsAndFlipsWhenThirdWindowJoinsAndLeaves() {
        setUpWorkspacesForTests()
        let saved = UserDefaults.standard.object(forKey: "doubleSidedWindows")
        defer { UserDefaults.standard.set(saved, forKey: "doubleSidedWindows") }
        var settings = ExperimentalUISettings()
        settings.doubleSidedWindows = true
        config.windowTabs.enabled = true
        let group = Workspace.get(byName: "pair").rootTilingContainer
        group.layout = .tabGroup
        group.lastAppliedLayoutPhysicalRect = Rect(topLeftX: 20, topLeftY: 25, width: 600, height: 400)
        _ = TestWindow.new(id: 1, parent: group)
        _ = TestWindow.new(id: 2, parent: group)
        XCTAssertTrue(group.usesDoubleSidedWindows)
        XCTAssertTrue(group.usesWindowTabBehavior)
        XCTAssertTrue(group.showsWindowTabs)
        XCTAssertGreaterThan(group.windowTabBarHeight, 0)
        XCTAssertNotNil(group.windowTabGroupFrameRect)

        let third = TestWindow.new(id: 3, parent: group)
        XCTAssertFalse(group.usesDoubleSidedWindows)
        XCTAssertTrue(group.showsWindowTabs)
        third.unbindFromParent()
        XCTAssertTrue(group.usesDoubleSidedWindows)
        XCTAssertTrue(group.showsWindowTabs)

        settings.doubleSidedWindows = false
        XCTAssertFalse(group.usesDoubleSidedWindows)
        XCTAssertTrue(group.showsWindowTabs)
        XCTAssertEqual(group.children.count, 2)
    }

    func testDefaultAndFullscreenKeepExistingBehavior() {
        setUpWorkspacesForTests()
        let saved = UserDefaults.standard.object(forKey: "doubleSidedWindows")
        defer { UserDefaults.standard.set(saved, forKey: "doubleSidedWindows") }
        UserDefaults.standard.removeObject(forKey: "doubleSidedWindows")
        XCTAssertFalse(ExperimentalUISettings().doubleSidedWindows)
        config.windowTabs.enabled = true
        let group = Workspace.get(byName: "pair").rootTilingContainer
        group.layout = .tabGroup
        let front = TestWindow.new(id: 1, parent: group)
        _ = TestWindow.new(id: 2, parent: group)
        XCTAssertTrue(group.showsWindowTabs)
        var settings = ExperimentalUISettings()
        settings.doubleSidedWindows = true
        front.isFullscreen = true
        XCTAssertFalse(group.usesDoubleSidedWindows)
        XCTAssertFalse(group.showsWindowTabs)
        front.isFullscreen = false
        config.windowTabs.enabled = false
        XCTAssertFalse(group.usesDoubleSidedWindows)
    }
}
