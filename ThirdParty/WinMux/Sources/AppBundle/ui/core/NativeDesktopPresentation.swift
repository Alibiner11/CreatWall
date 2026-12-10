import AppKit
import Common

@MainActor
private var nativeDesktopExitWatch: Task<Void, Never>?

private enum NativeDesktopPresentation {
    case showDesktop, missionControl
}

@MainActor
func nativeDesktopPresentationBlocksRefresh(
    windows: [[String: Any]]? = nil, allowingExplicitSidebarReveal: Bool = false,
) -> Bool {
    guard !isUnitTest, TrayMenuModel.shared.isEnabled else { return false }
    guard let windows = windows ?? windowTabChromeWindows(),
          let presentation = nativeDesktopPresentation(in: windows) else { return false }

    if nativeDesktopExitWatch == nil { watchForNativeDesktopPresentationExit() }
    return presentation == .missionControl || !allowingExplicitSidebarReveal
}

@MainActor
private func watchForNativeDesktopPresentationExit() {
    // WindowServer is moving the native windows. A newly ordered tab panel or a layout write
    // can appear on top of that transition even though the app's original window is offscreen.
    let chrome = WindowTabStripPanelController.shared
    chrome.refreshHiddenChrome(activeIds: Set(TrayMenuModel.shared.windowTabStrips.map(\.id)))
    WindowTabHandoffBackdropController.shared.discardAll()
    _ = MacApp.cancelClosingTabFocus()
    nativeDesktopExitWatch = Task { @MainActor in
        defer { nativeDesktopExitWatch = nil }
        while !Task.isCancelled && TrayMenuModel.shared.isEnabled && EmbeddedMutationAccess.shared.permitsMutation() {
            do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
            guard let windows = windowTabChromeWindows() else { continue }
            if nativeDesktopPresentation(in: windows) == nil {
                // Restoring the desktop can finish without another application activation or
                // AX notification. Read the current native focus and geometry once on exit.
                scheduleRefreshSession(.globalObserver("NativeDesktopPresentationEnded"))
                return
            }
        }
    }
}

@MainActor
func stopNativeDesktopPresentationWatch() {
    nativeDesktopExitWatch?.cancel()
}

@MainActor
private func nativeDesktopPresentation(in windows: [[String: Any]]) -> NativeDesktopPresentation? {
    // Show Desktop uses a display-sized surface at level 18, owned by WindowManager
    // on macOS 27 and by Dock on macOS 26. Mission Control uses level 19 in WindowManager.
    var showingDesktop = false
    for info in windows {
        guard let layer = info[kCGWindowLayer as String] as? Int, layer == 18 || layer == 19,
              (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
              let pid = info[kCGWindowOwnerPID as String] as? Int32,
              let bounds = info[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds)
        else { continue }
        let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
        guard bundle == "com.apple.WindowManager" || (layer == 18 && bundle == "com.apple.dock") else { continue }
        guard NSScreen.screens.contains(where: { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
            return CGDisplayBounds(id.uint32Value) == frame
        }) else { continue }
        if layer == 19 { return .missionControl }
        showingDesktop = true
    }
    return showingDesktop ? .showDesktop : nil
}
