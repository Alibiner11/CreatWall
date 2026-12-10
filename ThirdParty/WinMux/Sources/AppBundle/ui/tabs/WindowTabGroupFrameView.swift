import SwiftUI

struct WindowTabGroupFrameView: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: windowTabStripCornerRadius, style: .continuous)
        GlassSurface(
            shape: shape,
            hasBorder: false,
            style: config.workspaceSidebar.chromeStyle,
            solidColor: config.workspaceSidebar.resolvedSolidChromeColor,
        )
        .glassShadow(.raised)
        .allowsHitTesting(false)
    }
}
