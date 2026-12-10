import AppKit
import SwiftUI
import AppBundle

typealias AppScrollView<Content: View> = AppBundle.AppScrollView<Content>
typealias AppTextEditor = AppBundle.AppTextEditor
typealias ScrollChrome = AppBundle.ScrollChrome

// The SwiftUI scroll host can restore legacy scroller space after ScrollChrome
// runs. This fixed-width popover owns its native viewport so chrome never narrows cards.
struct IslandPopoverScroll<Content: View>: NSViewRepresentable {
  let content: Content
  init(@ViewBuilder content: () -> Content) { self.content = content() }
  final class Viewport: NSScrollView {
    override func tile() {
      if scrollerStyle != .overlay { scrollerStyle = .overlay }
      super.tile()
    }
  }
  func makeNSView(context: Context) -> NSScrollView {
    let scroll = Viewport()
    scroll.hasVerticalScroller = true
    scroll.documentView = NSHostingView(rootView: AnyView(content.frame(width: 380).fixedSize(horizontal: false, vertical: true)
      .buttonStyle(PillButtonStyle()).preferredColorScheme(.dark).appLanguage()))
    ScrollChrome.apply(to: scroll)
    updateNSView(scroll, context: context)
    return scroll
  }
  func updateNSView(_ scroll: NSScrollView, context: Context) {
    guard let host = scroll.documentView as? NSHostingView<AnyView> else { return }
    host.rootView = AnyView(content.frame(width: 380).fixedSize(horizontal: false, vertical: true)
      .buttonStyle(PillButtonStyle()).preferredColorScheme(.dark).appLanguage())
    host.frame = NSRect(x: 0, y: 0, width: 380, height: host.fittingSize.height)
    ScrollChrome.apply(to: scroll)
  }
}
