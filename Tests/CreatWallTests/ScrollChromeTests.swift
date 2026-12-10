import AppKit
import Testing
import SwiftUI
@testable import CreatWall

@Test @MainActor func scrollChromeRemovesBothTracksWithoutResettingScrollPosition() throws {
  let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 200, height: 120))
  scroll.hasVerticalScroller = true
  scroll.hasHorizontalScroller = true
  scroll.borderType = .bezelBorder
  scroll.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 900))
  scroll.contentView.scroll(to: NSPoint(x: 90, y: 140))
  ScrollChrome.apply(to: scroll)
  let vertical = try #require(scroll.verticalScroller as? ScrollChrome.Thumb)
  let horizontal = try #require(scroll.horizontalScroller as? ScrollChrome.Thumb)
  let origin = scroll.contentView.bounds.origin
  ScrollChrome.apply(to: scroll)
  #expect(scroll.verticalScroller === vertical)
  #expect(scroll.horizontalScroller === horizontal)
  #expect(scroll.contentView.bounds.origin == origin)
  #expect(origin.x > 0 && origin.y > 0)
  #expect(scroll.borderType == .noBorder)
  #expect(!scroll.drawsBackground && !scroll.contentView.drawsBackground)
  #expect(scroll.scrollerStyle == .overlay)
  #expect(!vertical.isOpaque && !horizontal.isOpaque)
  // A knob-slot draw must leave a transparent image in both orientations/themes.
  for scroller in [vertical, horizontal] {
    for appearance in [NSAppearance.Name.aqua, .darkAqua] {
      scroller.appearance = NSAppearance(named: appearance)
      let image = NSImage(size: NSSize(width: 30, height: 30), flipped: false) { rect in
        scroller.drawKnobSlot(in: rect, highlight: false)
        return true
      }
      let bitmap = NSBitmapImageRep(cgImage: try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil)))
      #expect((0..<bitmap.pixelsWide).allSatisfy { x in
        (0..<bitmap.pixelsHigh).allSatisfy { y in
          (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 1) == 0
        }
      })
    }
  }
}


@Test @MainActor func statusPopoverScrollerNeverReservesCardWidth() async throws {
  let host = NSHostingView(rootView: IslandPopoverScroll {
    Color.clear.frame(height: 1000)
  }.frame(width: 380, height: 200))
  let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 380, height: 200),
    styleMask: .borderless, backing: .buffered, defer: false)
  window.isReleasedWhenClosed = false
  window.contentView = host
  defer { window.close() }
  host.layoutSubtreeIfNeeded()
  try await Task.sleep(for: .milliseconds(80))
  func findScroll(_ view: NSView) -> NSScrollView? {
    if let scroll = view as? NSScrollView { return scroll }
    return view.subviews.lazy.compactMap(findScroll).first
  }
  let scroll = try #require(findScroll(host))
  // AppKit may reapply the system's legacy preference when attaching a window.
  scroll.scrollerStyle = .legacy
  scroll.tile()
  #expect(scroll.scrollerStyle == .overlay)
  #expect(scroll.contentSize.width == 380)
  #expect(scroll.documentView?.frame.width == 380)
  scroll.contentView.scroll(to: NSPoint(x: 0, y: 100))
  scroll.reflectScrolledClipView(scroll.contentView)
  scroll.tile()
  #expect(scroll.contentView.bounds.origin.y == 100)
  #expect(scroll.contentSize.width == scroll.bounds.width)
}

@Test @MainActor func sharedScrollChromeRejectsLateLegacyGuttersAcrossResize() async throws {
  let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 500, height: 300))
  scroll.hasVerticalScroller = true
  scroll.hasHorizontalScroller = true
  scroll.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 1000, height: 1200))
  ScrollChrome.apply(to: scroll)
  scroll.contentView.scroll(to: NSPoint(x: 40, y: 80))
  let origin = scroll.contentView.bounds.origin
  for width: CGFloat in [500, 640, 380] {
    scroll.setFrameSize(CGSize(width: width, height: 300))
    // SwiftUI/system preference can reset the style after our marker ran.
    scroll.scrollerStyle = .legacy
    scroll.tile()
    #expect(scroll.scrollerStyle == .overlay)
    #expect(scroll.contentSize.width == scroll.bounds.width)
    #expect(scroll.contentSize.height == scroll.bounds.height)
    #expect(scroll.contentView.bounds.origin == origin)
  }
}

@MainActor private final class ScrollContentWidthProbe { var rect: CGRect = .zero }
@Test @MainActor func sharedScrollContentUsesContainerWidthInsteadOfTheLegacyProposal() async throws {
  let probe = ScrollContentWidthProbe()
  let host = NSHostingView(rootView: AppScrollView {
    Color.clear.frame(height: 1000).frame(maxWidth: .infinity)
      .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("scrollProbe")) } action: { probe.rect = $0 }
  }.coordinateSpace(name: "scrollProbe"))
  let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 500, height: 300),
    styleMask: .borderless, backing: .buffered, defer: false)
  window.isReleasedWhenClosed = false
  window.contentView = host
  window.orderFront(nil)
  defer { window.close() }
  for width: CGFloat in [500, 640, 380] {
    window.setContentSize(CGSize(width: width, height: 300))
    host.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(100))
    #expect(abs(probe.rect.width - width) < 0.5)
    #expect(abs(probe.rect.minX) < 0.5)
  }
}
