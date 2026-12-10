import AppKit
import Common
import SwiftUI

@MainActor
final class WindowTabGroupVisualPanel: NSPanelHud {
    let hostingView = NSHostingView(rootView: AnyView(EmptyView()))
    var currentContent: WindowTabGroupChromeContent?
    var currentPanelFrame: CGRect?

    init(id: ObjectIdentifier) {
        super.init()
        identifier = NSUserInterfaceItemIdentifier(windowTabVisualPanelPrefix + String(id.hashValue))
        hasShadow = false
        isFloatingPanel = false
        isExcludedFromWindowsMenu = true
        collectionBehavior.insert(.transient)
        animationBehavior = .none
        backgroundColor = .clear
        ignoresMouseEvents = true
        applyWinMuxLayer(.windowChrome)
        contentView = hostingView
        hostingView.frame = contentView?.bounds ?? .zero
        hostingView.autoresizingMask = [.width, .height]
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func update(with strip: WindowTabStripViewModel) {
        let displayStrip = strip.alignedForWindowTabChrome()
        let panelFrame = displayStrip.frame
        let nextContent = WindowTabGroupChromeContent(strip: displayStrip)
        guard shouldUpdate(content: nextContent, frame: panelFrame) else { return }
        if currentContent != nextContent || (currentPanelFrame != panelFrame && !nextContent.occludingFloatingWindowFrames.isEmpty) {
            hostingView.rootView = AnyView(WindowTabGroupVisualView(
                strip: displayStrip,
            ))
            currentContent = nextContent
        }
        currentPanelFrame = panelFrame
        debugFocusLog("WindowTabGroupVisualPanel.update id=\(String(describing: identifier?.rawValue)) frame=\(panelFrame)")
        setWindowTabChromePanelFrame(panelFrame, on: self)
        ignoresMouseEvents = true
    }

    private func shouldUpdate(content: WindowTabGroupChromeContent, frame: CGRect) -> Bool {
        if currentContent == content, currentPanelFrame == frame, isVisible {
            ignoresMouseEvents = true
            return false
        }
        return true
    }
}
