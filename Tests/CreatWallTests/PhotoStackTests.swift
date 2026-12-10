import AppKit
import SwiftUI
import Testing
@testable import CreatWall

@Test func stripUsesCompactSpacingAndOnlyShowsNavigationWhenContentOverflows() {
  for count in 1...4 {
    let layout = IslandStripLayout(widgets: Array(Widget.allCases.prefix(count)), viewportWidth: 800, dateStyle: .flip)
    #expect(!layout.overflows && layout.contentHeight == 129 && layout.dockWidth == 0)
    #expect(layout.frames.first?.minX == 28)
    #expect(IslandStripLayout.bottomInset == layout.frames[0].minX - 16)
    #expect(layout.offset(centeredOn: layout.widgets.last!) == 0)
  }
  let many = IslandStripLayout(widgets: Widget.allCases, viewportWidth: 760, dateStyle: .flip)
  #expect(many.overflows && many.contentHeight == 159 && many.dockWidth > 0)
  #expect(IslandStripLayout.dockHeight == 26 && IslandStripLayout.dockTopInset == 5 && IslandStripLayout.dockBottomInset == 5)
  let narrower = IslandStripLayout(widgets: Array(Widget.allCases.prefix(3)), viewportWidth: 600, dateStyle: .flip)
  #expect(narrower.overflows)
}

@Test func floatingNavigationMaskKeepsGapTransparentAndDockClickable() {
  let path = IslandShape(shoulder: 16, cornerRadius: 20, dockWidth: 180,
    dockHeight: IslandStripLayout.dockHeight, dockGap: IslandStripLayout.dockGap)
    .path(in: CGRect(x: 0, y: 0, width: 760, height: 200))
  #expect(path.contains(CGPoint(x: 380, y: 150)))
  #expect(!path.contains(CGPoint(x: 380, y: 172)))
  #expect(path.contains(CGPoint(x: 380, y: 187)))
  #expect(!path.contains(CGPoint(x: 40, y: 187)))
}

@Test @MainActor func stripEdgeMaskFadesOnlyWhereContentIsClipped() throws {
  for (leading, trailing) in [(0.0, 0.0), (40.0, 40.0), (0.0, 40.0), (40.0, 0.0)] {
    let renderer = ImageRenderer(content: IslandStripEdgeMask(leadingOverflow: leading, trailingOverflow: trailing)
      .frame(width: 160, height: 30))
    renderer.scale = 1
    let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
    let left = try #require(bitmap.colorAt(x: 0, y: 15)).alphaComponent
    let center = try #require(bitmap.colorAt(x: 80, y: 15)).alphaComponent
    let right = try #require(bitmap.colorAt(x: 159, y: 15)).alphaComponent
    #expect(center > 0.99)
    #expect(leading > 0 ? left < 0.1 : left > 0.99)
    #expect(trailing > 0 ? right < 0.1 : right > 0.99)
    if leading > 0 {
      let middle = try #require(bitmap.colorAt(x: 9, y: 15)).alphaComponent
      #expect(middle > left && middle < center)
    }
  }
}

@Test @MainActor func photoStackEmptyAndImageFitExistingIslandBounds() throws {
  let sample = NSImage(size: NSSize(width: 120, height: 160), flipped: false) { rect in
    NSColor.systemTeal.setFill(); rect.fill()
    NSColor.systemOrange.setFill(); NSBezierPath(ovalIn: NSRect(x: 62, y: 105, width: 34, height: 34)).fill()
    return true
  }
  for (name, image) in [("photo-empty", Optional<NSImage>.none), ("photo-filled", sample)] {
    let renderer = ImageRenderer(content: PhotoStackFace(image: image))
    renderer.scale = 3
    let cg = try #require(renderer.cgImage)
    #expect(cg.width == 348 && cg.height == 336)
    if let directory = ProcessInfo.processInfo.environment["CREATWALL_PHOTO_PREVIEW_DIR"] {
      let url = URL(fileURLWithPath: directory)
      try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
      let png = try #require(NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]))
      try png.write(to: url.appendingPathComponent(name + ".png"))
    }
  }
}
