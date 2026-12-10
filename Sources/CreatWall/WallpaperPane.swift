import AppKit
import SwiftUI

struct WallpaperPane: View {
  @ObservedObject var service: WallpaperService
  let typography: DesktopTypographyService
  var presentation: (Bool) -> Void
  var pagingEnabled = true
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var showingComponentStyles = false
  @StateObject private var typographyEditor = IslandDialogWindow()
  @State private var page: Int? = 0
  @State private var draftID: UUID?
  @State private var screens = NSScreen.screens

  private var draft: WallpaperItem? { service.items.first { $0.id == draftID } }

  private var displayTargets: [(screen: NSScreen, key: String, name: String)] {
    let nameCounts = Dictionary(grouping: screens, by: \.localizedName).mapValues(\.count)
    return screens.enumerated().map { index, screen in
      let name = screen.localizedName
      let number = (index + 1).formatted(.number.locale(Localization.locale))
      return (screen, WallpaperService.displayKey(screen), nameCounts[name] == 1 ? name : "\(name) (\(number))")
    }
  }
  var body: some View {
    let targets = displayTargets
    let appliedItems = Set(targets.compactMap { service.displays[$0.key] })
    VStack(alignment: .leading, spacing: 10) {
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 6) {
          paneTabs
          Spacer(minLength: 4)
          actionRow(targets)
        }
        VStack(alignment: .leading, spacing: IslandToolbarMetrics.controlSpacing) {
          paneTabs
          HStack(spacing: 0) {
            Spacer(minLength: 0)
            actionRow(targets)
          }
        }
      }.islandPageLayer(.toolbar)
      IslandPageDeck(count: 2, selection: showingComponentStyles ? 1 : 0) { page, active in
        if page == 0 {
          wallpaperContent(appliedItems: appliedItems, pagingActive: pagingEnabled && active)
            .islandPageLayer(.content)
        } else {
          DesktopTypographyPane(service: typography, edit: editTypography)
            .islandPageLayer(.content)
        }
      }.islandPageLayer(.content)
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
      .onDisappear { typographyEditor.close() }
      .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
        screens = NSScreen.screens
      }
  }

  private var paneTabs: some View {
    HStack(spacing: 6) {
      paneTab(L("壁纸"), components: false, identifier: "wallpaper.tab.library")
      paneTab(L("组件样式"), components: true, identifier: "wallpaper.tab.components")
    }
  }

  private func actionRow(_ targets: [(screen: NSScreen, key: String, name: String)]) -> some View {
    HStack(spacing: IslandToolbarMetrics.controlSpacing) { wallpaperActions(targets) }
      .islandPageLayer(.toolbar, visible: !showingComponentStyles)
      .allowsHitTesting(!showingComponentStyles)
      .accessibilityHidden(showingComponentStyles)
  }

  private func paneTab(_ title: String, components: Bool, identifier: String) -> some View {
    let selected = showingComponentStyles == components
    return Button { showingComponentStyles = components } label: {
      Text(title).font(.system(size: 13, weight: selected ? .semibold : .medium)).lineLimit(1)
        .padding(.horizontal, 8).padding(.vertical, 5)
        .foregroundStyle(selected ? Color.primary : Color.secondary)
        .background(.white.opacity(selected ? 0.12 : 0), in: Capsule())
    }.buttonStyle(.plain).fixedSize(horizontal: true, vertical: false).accessibilityIdentifier(identifier)
      .accessibilityAddTraits(selected ? .isSelected : [])
      .animation(IslandMotion.pageAnimation(reduceMotion: reduceMotion), value: selected)
  }

  private func editTypography(_ item: DesktopTypographyItem) {
    guard typographyEditor.window == nil else { return }
    presentation(true)
    typographyEditor.show(title: L("粒子文字"), id: "desktopTypography",
      size: CGSize(width: 540, height: 610), onClose: { presentation(false) }) { close in
      DesktopTypographyEditor(service: typography, item: item, close: close)
    }
  }

  @ViewBuilder private func wallpaperActions(_ targets: [(screen: NSScreen, key: String, name: String)]) -> some View {
    if service.busy { ProgressView().controlSize(.small) }
    if service.canUse {
      if targets.count <= 1 {
        applyButton(L("应用壁纸"), to: targets.first?.screen, identifier: "wallpaper.apply")
      } else if targets.count == 2 {
        ForEach(targets.indices, id: \.self) { index in
          let target = targets[index]
          applyButton(L("应用到 {0}", target.name), to: target.screen, identifier: "wallpaper.apply.\(target.key)")
        }
      } else {
        Menu {
          ForEach(targets.indices, id: \.self) { index in
            let target = targets[index]
            Button(L("应用到 {0}", target.name)) { apply(to: target.screen) }
              .accessibilityIdentifier("wallpaper.apply.\(target.key)")
          }
        } label: {
          HStack(spacing: IslandToolbarMetrics.iconTextSpacing) {
            Text(L("应用壁纸"))
            Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
              .frame(width: IslandToolbarMetrics.iconSize).accessibilityHidden(true)
          }
          .islandToolbarPill()
          .background(.white.opacity(0.12), in: Capsule())
        }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
          .disabled(draft == nil || service.busy)
          .accessibilityIdentifier("wallpaper.apply")
      }
      Button { Task { await service.chooseFiles(presentation: presentation) } } label: {
        Label(L("导入壁纸"), systemImage: "plus")
          .islandToolbarPill()
          .background(.white.opacity(0.12), in: Capsule())
      }.buttonStyle(.plain).disabled(service.busy).accessibilityIdentifier("wallpaper.import")
    }
  }

  private func wallpaperContent(appliedItems: Set<UUID>, pagingActive: Bool) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      if !service.canUse {
        VStack(spacing: 10) {
          Image(systemName: "lock.fill").font(.system(size: 24)).foregroundStyle(.secondary)
          Text(L("壁纸订阅功能")).font(.system(size: 14, weight: .semibold))
          Text(L("订阅后可导入图片和视频，点击切换桌面壁纸。购买即将开放。"))
            .font(.system(size: 11)).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if service.items.isEmpty {
        VStack(spacing: 8) {
          Image(systemName: "photo.on.rectangle.angled").font(.system(size: 26)).foregroundStyle(.secondary)
          Text(L("添加你的第一张壁纸")).font(.system(size: 13, weight: .medium))
          Text(L("图片：JPEG、PNG、HEIC、TIFF · 视频：MP4、MOV、M4V"))
            .font(.system(size: 10)).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        GeometryReader { viewport in
          let layout = WallpaperPageLayout(size: viewport.size, itemCount: service.items.count)
          VStack(spacing: 12) {
            AppScrollView(.horizontal, showsIndicators: false) {
              LazyHStack(spacing: 0) {
                ForEach(0..<layout.pageCount, id: \.self) { index in
                  LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: layout.columns), spacing: 10) {
                    ForEach(Array(service.items.dropFirst(index * layout.pageSize).prefix(layout.pageSize))) { item in
                      Button { draftID = item.id } label: {
                        WallpaperTile(item: item, thumbnail: service.thumbnailURL(for: item),
                          selected: draftID == item.id, applied: appliedItems.contains(item.id))
                      }.buttonStyle(.plain).accessibilityLabel(item.name)
                        .accessibilityIdentifier("wallpaper.select.\(item.id)")
                        .accessibilityAddTraits(draftID == item.id ? .isSelected : [])
                    }
                  }.padding(2).frame(width: viewport.size.width, height: layout.gridHeight, alignment: .top)
                    .id(index).accessibilityHidden(index != (page ?? 0))
                }
              }.scrollTargetLayout().background {
                MouseWheelPager(enabled: pagingActive && layout.pageCount > 1, mode: .launcher) { direction in
                  withAnimation(.smooth(duration: 0.25)) {
                    page = layout.clampedPage((page ?? 0) + direction)
                  }
                }.frame(width: 0, height: 0)
              }
            }.scrollTargetBehavior(.paging).scrollPosition(id: $page, anchor: .leading)
              .scrollDisabled(true).frame(height: layout.gridHeight)
              .accessibilityIdentifier("wallpaper.grid")
            if layout.pageCount > 1 {
              HStack(spacing: 8) {
                ForEach(0..<layout.pageCount, id: \.self) { index in
                  Button {
                    withAnimation(.smooth(duration: 0.25)) { page = index }
                  } label: {
                    Circle().fill(page == index ? Color.primary : Color.secondary.opacity(0.25))
                      .frame(width: page == index ? 8 : 6, height: page == index ? 8 : 6)
                  }.buttonStyle(.plain).accessibilityLabel(L("第 {0} 页，共 {1} 页", index + 1, layout.pageCount))
                    .accessibilityIdentifier("wallpaper.page.\(index)")
                    .accessibilityAddTraits(page == index ? .isSelected : [])
                }
              }.frame(maxWidth: .infinity).frame(height: 8)
                .accessibilityIdentifier("wallpaper.pageIndicator")
            }
          }.onChange(of: layout.pageCount) { _, _ in page = layout.clampedPage(page ?? 0) }
        }

      }
      if let error = service.error {
        Text(error).font(.system(size: 10)).foregroundStyle(.orange).lineLimit(3).textSelection(.enabled)
      }
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private func applyButton(_ title: String, to screen: NSScreen?, identifier: String) -> some View {
    Button { if let screen { apply(to: screen) } } label: {
      Text(title).truncationMode(.middle).islandToolbarPill()
        .background(Style.blue.opacity(draft == nil ? 0.3 : 1), in: Capsule())
    }.buttonStyle(.plain).disabled(screen == nil || draft == nil || service.busy)
      .help(title).accessibilityIdentifier(identifier)
  }

  private func apply(to screen: NSScreen) {
    guard let draft else { return }
    service.apply(draft, to: screen)
  }
}

private struct WallpaperTile: View {
  let item: WallpaperItem
  let thumbnail: URL
  let selected: Bool
  let applied: Bool
  @State private var image: NSImage?
  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      GeometryReader { geometry in
        ZStack(alignment: .bottomTrailing) {
          Color.white.opacity(0.06)
          if let image {
            Image(nsImage: image).resizable().scaledToFill()
              .frame(width: geometry.size.width, height: geometry.size.height).clipped()
          }
          if item.kind == .video {
            Image(systemName: "play.fill").font(.system(size: 10)).padding(6)
              .background(.black.opacity(0.55), in: Circle()).padding(6)
          }
        }
      }.frame(height: 88).clipShape(RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(applied ? Style.blue : .white.opacity(selected ? 0.85 : 0.1), lineWidth: applied || selected ? 2 : 1))
      Text(item.name).font(.system(size: 10)).lineLimit(1).foregroundStyle(.white.opacity(0.85))
    }.task(id: thumbnail) { image = NSImage(contentsOf: thumbnail) }
  }
}

struct WallpaperPageLayout {
  let columns: Int
  let rows: Int
  let pageCount: Int
  let gridHeight: CGFloat
  var pageSize: Int { columns * rows }
  init(size: CGSize, itemCount: Int) {
    columns = max(1, Int((size.width + 6) / 155))
    gridHeight = max(0, size.height - 20)
    rows = max(1, Int((gridHeight + 6) / 118))
    pageCount = max(1, (max(0, itemCount) + columns * rows - 1) / (columns * rows))
  }
  func clampedPage(_ page: Int) -> Int { min(pageCount - 1, max(0, page)) }
}
