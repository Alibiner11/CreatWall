import AppKit

enum WinMuxPanelLayer: CaseIterable {
    case windowChrome
    case windowIntentPreview
    case overlay
    case dragCursorProxy
    case workspaceSidebar

    var level: NSWindow.Level {
        switch self {
            case .windowChrome:
                .normal
            case .windowIntentPreview:
                .statusBar
            case .overlay:
                .statusBar
            case .dragCursorProxy:
                NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
            case .workspaceSidebar:
                NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        }
    }
}

extension NSPanelHud {
    func applyWinMuxLayer(_ layer: WinMuxPanelLayer) {
        level = layer.level
    }

    func applyWorkspaceSidebarLayer(stayOnTop: Bool) {
        // Keep modal file pickers usable even when a sidebar refresh occurs.
        level = NSApp.modalWindow == nil ? workspaceSidebarPanelLevel(stayOnTop: stayOnTop) : .floating
    }
}

func workspaceSidebarPanelLevel(stayOnTop: Bool) -> NSWindow.Level {
    stayOnTop ? WinMuxPanelLayer.workspaceSidebar.level : .floating
}
