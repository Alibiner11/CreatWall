@testable import AppBundle
import AppKit
import XCTest

final class RefreshFocusSyncTest: XCTestCase {
    @MainActor
    func testShouldNotSyncFocusBackToPopupWindow() {
        setUpWorkspacesForTests()

        let popup = TestWindow.new(id: 1, parent: macosPopupWindowsContainer)

        XCTAssertFalse(shouldSyncFocusBackToMacOs(nativeFocused: popup, verifiedNativeFocused: popup))
    }

    @MainActor
    func testShouldNotSyncFocusBackWithoutAnObservedNativeWindow() {
        XCTAssertFalse(shouldSyncFocusBackToMacOs(nativeFocused: nil, verifiedNativeFocused: nil))
    }

    @MainActor
    func testShouldSyncFocusBackToRegularWorkspaceWindow() {
        setUpWorkspacesForTests()

        let window = TestWindow.new(id: 1, parent: focus.workspace)

        XCTAssertTrue(shouldSyncFocusBackToMacOs(nativeFocused: window, verifiedNativeFocused: window))
    }

    @MainActor
    func testShouldNotSyncWhenNativeVerificationIsUnavailableOrHasChangedWindows() {
        setUpWorkspacesForTests()
        let initial = TestWindow.new(id: 1, parent: focus.workspace)
        let newer = TestWindow.new(id: 2, parent: focus.workspace)

        XCTAssertFalse(shouldSyncFocusBackToMacOs(nativeFocused: initial, verifiedNativeFocused: nil))
        XCTAssertFalse(shouldSyncFocusBackToMacOs(nativeFocused: initial, verifiedNativeFocused: newer))
    }
}
