import AppKit
import SwiftUI

struct PhotoStackFace: View {
  @Environment(\.islandWidgetBackground) private var appearance
  let image: NSImage?

  var body: some View {
    ZStack {
      RoundedRectangle(cornerRadius: 12).fill(appearance == .black ? Color(white: 0.07) : .white.opacity(0.055))
        .frame(width: 84, height: 88).rotationEffect(.degrees(3)).offset(x: 4, y: 2)
      Group {
        if let image {
          Image(nsImage: image).resizable().scaledToFill().frame(width: 84, height: 88)
        } else {
          VStack(spacing: 7) {
            Image(systemName: "photo.badge.plus").font(.system(size: 21, weight: .regular))
            Text(L("添加照片")).font(.system(size: 9, weight: .medium))
          }.foregroundStyle(.white.opacity(0.85)).frame(width: 84, height: 88)
            .islandWidgetSurface(Color(white: 0.035))
        }
      }.clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.08), lineWidth: 0.6))
        .rotationEffect(.degrees(-4))
        .shadow(color: .black.opacity(0.22), radius: 2, y: 1)
    }.frame(width: 100, height: IslandWidgetMetrics.contentHeight).padding(IslandWidgetMetrics.inset)
      .frame(width: 116, height: IslandWidgetMetrics.height)
  }
}
