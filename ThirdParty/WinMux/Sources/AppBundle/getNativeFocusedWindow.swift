import AppKit
import Common

@MainActor
var appForTests: (any AbstractApp)? = nil

@MainActor
func getNativeFocusedWindow(allowCachedOnTimeout: Bool = true) async throws -> Window? {
    if isUnitTest {
        return try await appForTests?.getFocusedWindow()
    }
    check(appForTests == nil)
    let workspace = NSWorkspace.shared
    guard let frontmost = workspace.frontmostApplication,
          let app = try await MacApp.getOrRegister(frontmost),
          workspace.frontmostApplication?.processIdentifier == app.pid
    else { return nil }
    let window = try await app.getFocusedWindow(allowCachedOnTimeout: allowCachedOnTimeout)
    // The AX query runs on the app's worker while macOS can switch frontmost apps.
    return workspace.frontmostApplication?.processIdentifier == app.pid ? window : nil
}
