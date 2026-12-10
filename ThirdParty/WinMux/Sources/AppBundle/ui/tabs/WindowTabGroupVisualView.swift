import SwiftUI

struct WindowTabGroupVisualView: View {
    let strip: WindowTabStripViewModel

    var body: some View {
        if strip.tabStripIsOccludedByFloatingWindow {
            WindowTabGroupFrameView().windowTabOcclusionMasked(
                panelFrame: strip.frame,
                occludingScreenFrames: strip.occludingFloatingWindowFrames,
            )
        } else {
            WindowTabGroupFrameView()
        }
    }
}
