import CoreGraphics

struct WindowTabGroupChromeContent: Equatable {
    let workspaceName: String
    let activeWindowId: UInt32?
    let tabs: [WindowTabItemViewModel]
    let occludingFloatingWindowFrames: [CGRect]
    let chromeStyle: ChromeStyle
    let solidChromeColor: ChromeSolidColor
    let solidChromeCustomColor: String?

    @MainActor init(strip: WindowTabStripViewModel) {
        workspaceName = strip.workspaceName
        activeWindowId = strip.activeWindowId
        tabs = strip.tabs
        occludingFloatingWindowFrames = strip.occludingFloatingWindowFrames
        chromeStyle = config.workspaceSidebar.chromeStyle
        solidChromeColor = config.workspaceSidebar.solidChromeColor
        solidChromeCustomColor = solidChromeColor == .custom ? config.workspaceSidebar.solidChromeCustomColor : nil
    }
}
