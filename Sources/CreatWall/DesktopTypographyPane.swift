import AppKit
import SwiftUI

@MainActor struct DesktopTypographyPane: View {
  @ObservedObject var service: DesktopTypographyService
  var edit: (DesktopTypographyItem) -> Void
  @State private var error: String?

  private static let defaultRasters = Dictionary(uniqueKeysWithValues: DesktopTypographyStyle.allCases.compactMap { style in
    (try? DesktopTypographyRaster.render(DesktopTypographyItem(style: style))).map { (style, $0) }
  })

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      GeometryReader { viewport in
        let count = WallpaperPageLayout(size: viewport.size, itemCount: 0).columns
        let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 10), count: count)
        AppScrollView {
          LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
            ForEach(DesktopTypographyStyle.allCases) { style in
              styleCard(style)
            }
          }.padding(2).accessibilityIdentifier("desktopTypography.templates")
        }
      }
      if let message = error ?? service.error {
        Text(message).font(.system(size: 10)).foregroundStyle(.orange).lineLimit(3).textSelection(.enabled)
      }
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private func styleCard(_ style: DesktopTypographyStyle) -> some View {
    let saved = service.items.last { $0.style == style }
    let configured = service.previewItem.flatMap { $0.style == style ? $0 : nil } ?? saved
    let item = configured ?? DesktopTypographyItem(style: style)
    let raster = configured.map { service.cardRaster(for: $0) } ?? Self.defaultRasters[style]
    return Button { edit(saved ?? DesktopTypographyItem(style: style)) } label: {
      DesktopTypographyCard(title: style.title, raster: raster,
        color: item.textColor, textOpacity: item.textOpacity, backing: item.background, applied: saved != nil)
    }.buttonStyle(.plain).accessibilityLabel(style.title)
      .accessibilityIdentifier("desktopTypography.template.\(style.rawValue)")
      .accessibilityAddTraits(saved != nil ? [.isSelected] : [])
      .overlay(alignment: .topTrailing) {
        if let saved {
          Menu {
            Button(L("移除"), role: .destructive) {
              do { try service.remove(saved); error = nil }
              catch { self.error = L("无法保存桌面组件：{0}", error.localizedDescription) }
            }.accessibilityIdentifier("desktopTypography.remove.\(saved.id)")
          } label: {
            Image(systemName: "ellipsis").font(.system(size: 12, weight: .semibold))
              .padding(6).background(.black.opacity(0.55), in: Circle())
          }.menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain)
            .accessibilityLabel(L("组件操作")).padding(4)
        }
      }
  }
}

private struct DesktopTypographyCard: View {
  let title: String
  let raster: DesktopTypographyRaster?
  let color: DesktopTypographyColor
  let textOpacity: Double
  var backing = DesktopTypographyBackground()
  var applied = false

  var body: some View {
    let outline = RoundedRectangle(cornerRadius: 9)
    VStack(alignment: .leading, spacing: 5) {
      Canvas { context, size in
        guard let raster, size.width > 12, size.height > 12 else { return }
        let scale = min(1, (size.width - 14) / raster.size.width, (size.height - 14) / raster.size.height)
        let radius = raster.radius * scale
        let offset = CGPoint(x: (size.width - raster.size.width * scale) / 2,
          y: (size.height - raster.size.height * scale) / 2)
        var path = Path()
        for point in raster.points {
          path.addEllipse(in: CGRect(x: offset.x + point.x * scale - radius,
            y: offset.y + (raster.size.height - point.y) * scale - radius, width: 2 * radius, height: 2 * radius))
        }
        context.fill(path, with: .color(Color(nsColor: color.nsColor)))
      }
      .frame(height: 88)
      .opacity(textOpacity)
      .background { previewBacking.background(.white.opacity(0.06)) }
      .clipShape(outline)
      .overlay(outline.stroke(applied ? Style.blue : .white.opacity(0.1), lineWidth: applied ? 2 : 1))
      .accessibilityHidden(true)
      Text(title).font(.system(size: 10)).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
  }

  @ViewBuilder private var previewBacking: some View {
    let tint = Color(nsColor: backing.color.nsColor)
    switch backing.kind {
    case .transparent:
      Color.clear
    case .solid:
      tint.opacity(backing.opacity)
    case .gradient:
      LinearGradient(colors: [tint.opacity(backing.opacity),
        Color(nsColor: backing.endColor.nsColor).opacity(backing.opacity)],
        startPoint: .topLeading, endPoint: .bottomTrailing)
    case .frosted, .glass:
      Color(white: backing.kind == .glass ? 0.40 : 0.30).opacity(backing.opacity)
        .overlay(tint.opacity(backing.tintOpacity * backing.opacity))
    }
  }
}

private extension DesktopTypographyStyle {
  var title: String {
    switch self {
    case .standard: return L("标准粒子")
    case .fine: return L("细颗粒（高密度）")
    }
  }
}

private extension DesktopTypographyContentSource {
  var title: String {
    switch self {
    case .text: return L("自定义文字")
    case .clock: return L("实时时间")
    }
  }
}

private extension DesktopTypographyClockFormat {
  var title: String {
    switch self {
    case .hourMinute24: return L("24 小时 · 23:59")
    case .hourMinuteSecond24: return L("24 小时 · 23:59:58")
    case .hourMinute12: return L("12 小时 · 晚上 11:59")
    case .hourMinuteSecond12: return L("12 小时 · 晚上 11:59:58")
    }
  }
}

@MainActor struct DesktopTypographyEditor: View {
  @ObservedObject var service: DesktopTypographyService
  @State private var draft: DesktopTypographyItem
  @State private var error: String?
  @State private var activeColorPicker: String?
  let close: () -> Void
  private let families: [(String, String)]

  init(service: DesktopTypographyService, item: DesktopTypographyItem, close: @escaping () -> Void) {
    self.service = service
    _draft = State(initialValue: item)
    self.close = close
    let installed = NSFontManager.shared.availableFontFamilies
      .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    families = [("", L("系统字体"))] + installed.map { ($0, $0) }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text(L("粒子文字")).font(.system(size: 19, weight: .semibold)).accessibilityAddTraits(.isHeader)

      AppScrollView {
        VStack(alignment: .leading, spacing: 16) {
          HStack(alignment: .top, spacing: 12) {
            field(L("内容来源")) {
              ChoiceMenu(title: L("内容来源"), selection: $draft.contentSource,
                options: DesktopTypographyContentSource.allCases.map { ($0, $0.title) })
                .accessibilityIdentifier("desktopTypography.source")
            }
            field(L("粒子样式")) {
              ChoiceMenu(title: L("粒子样式"), selection: $draft.style,
                options: DesktopTypographyStyle.allCases.map { ($0, $0.title) })
                .accessibilityIdentifier("desktopTypography.style")
            }
          }
          if draft.contentSource == .text {
            field(L("文字")) {
              AppTextEditor(text: $draft.text)
                .font(.system(size: 14)).scrollContentBackground(.hidden)
                .padding(6).frame(height: 82)
                .background(.gray.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
                .accessibilityLabel(L("文字")).accessibilityIdentifier("desktopTypography.text")
            }
          } else {
            field(L("时间格式")) {
              ChoiceMenu(title: L("时间格式"), selection: $draft.clockFormat,
                options: DesktopTypographyClockFormat.allCases.map { ($0, $0.title) })
                .accessibilityIdentifier("desktopTypography.clockFormat")
            }
          }
          HStack(alignment: .top, spacing: 12) {
            field(L("字体")) {
              ChoiceMenu(title: L("字体"), selection: fontFamily, options: fontFamilies)
                .accessibilityIdentifier("desktopTypography.font")
            }
            field(L("字重与样式")) {
              ChoiceMenu(title: L("字重与样式"), selection: $draft.fontFace, options: fontFaces)
                .accessibilityIdentifier("desktopTypography.face")
            }
          }
          HStack(alignment: .top, spacing: 12) {
            measure(L("字号"), value: $draft.fontSize, range: 12...300, identifier: "fontSize")
            measure(L("行距"), value: $draft.lineSpacing, range: 0...80, identifier: "lineSpacing")
          }
          HStack(alignment: .top, spacing: 12) {
            field(L("文字对齐")) {
              ChoiceMenu(title: L("文字对齐"), selection: $draft.alignment,
                options: DesktopTypographyAlignment.allCases.map { ($0, $0.title) })
                .accessibilityIdentifier("desktopTypography.alignment")
            }
            field(L("文字颜色")) {
              colorPicker(L("文字颜色"), selection: $draft.textColor, identifier: "textColor")
            }
            measure(L("文字不透明度"), value: $draft.textOpacity, range: 0...1, percent: true,
              identifier: "textOpacity")
          }
          HStack(alignment: .top, spacing: 12) {
            field(L("显示器")) {
              ChoiceMenu(title: L("显示器"), selection: display, options: displayOptions)
                .accessibilityIdentifier("desktopTypography.display")
            }
            field(L("屏幕位置")) {
              ChoiceMenu(title: L("屏幕位置"), selection: $draft.anchor,
                options: DesktopTypographyAnchor.allCases.map { ($0, $0.title) })
                .accessibilityIdentifier("desktopTypography.anchor")
            }
          }
          field(L("背景")) {
            ChoiceMenu(title: L("背景"), selection: $draft.background.kind, options: backgroundOptions)
              .accessibilityIdentifier("desktopTypography.background")
          }
          if draft.background.kind != .transparent { backgroundControls }
        }.padding(.horizontal, 2).padding(.vertical, 2)
      }
      if let error {
        Text(error).font(.system(size: 11)).foregroundStyle(.red).textSelection(.enabled)
          .accessibilityIdentifier("desktopTypography.validation")
      }
      HStack {
        Spacer()
        Button(L("取消"), action: close)
          .keyboardShortcut(activeColorPicker == nil ? .cancelAction : nil)
          .accessibilityIdentifier("desktopTypography.cancel")
        Button(L("应用"), action: apply)
          .buttonStyle(PillButtonStyle(primary: true))
          .keyboardShortcut(activeColorPicker == nil ? .defaultAction : nil)
          .accessibilityIdentifier("desktopTypography.apply")
      }
    }.padding(20)
      .onAppear { service.previewItem = draft }
      .onChange(of: draft) { _, value in service.previewItem = value }
      .onDisappear { service.previewItem = nil }
  }

  private var backgroundControls: some View {
    let kind = draft.background.kind
    let usesMaterial = kind == .frosted || kind == .glass
    return VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .top, spacing: 12) {
        field(usesMaterial ? L("着色") : L("背景颜色")) {
          colorPicker(usesMaterial ? L("着色") : L("背景颜色"), selection: $draft.background.color,
            identifier: "backgroundColor")
        }
        if kind == .gradient {
          field(L("渐变结束色")) {
            colorPicker(L("渐变结束色"), selection: $draft.background.endColor, identifier: "gradientEnd")
          }
        }
      }
      HStack(alignment: .top, spacing: 12) {
        measure(usesMaterial ? L("效果强度") : L("不透明度"), value: $draft.background.opacity,
          range: 0...1, percent: true, identifier: "backgroundOpacity")
        measure(L("圆角"), value: $draft.background.cornerRadius, range: 0...64, identifier: "cornerRadius")
      }
      if usesMaterial {
        measure(L("着色强度"), value: $draft.background.tintOpacity, range: 0...1, percent: true,
          identifier: "tintOpacity")
      }
    }
  }

  private var fontFamily: Binding<String> {
    Binding(get: { draft.fontFamily }, set: { family in
      guard draft.fontFamily != family else { return }
      draft.fontFamily = family
      if family.isEmpty {
        draft.fontFace = "bold"
      } else {
        let faces = DesktopTypographyFonts.installedFaces(in: family)
        draft.fontFace = faces.first { $0.1.caseInsensitiveCompare("Regular") == .orderedSame }?.0
          ?? faces.first?.0 ?? ""
      }
    })
  }

  private var fontFamilies: [(String, String)] {
    let family = draft.fontFamily
    return families.contains { $0.0 == family } ? families : families + [(family, L("{0}（未安装）", family))]
  }

  private var fontFaces: [(String, String)] {
    if draft.fontFamily.isEmpty {
      return DesktopTypographyFonts.systemFaces.map { ($0, systemFaceName($0)) }
    }
    let faces = DesktopTypographyFonts.installedFaces(in: draft.fontFamily)
    if faces.contains(where: { $0.0 == draft.fontFace }) { return faces }
    return [(draft.fontFace, L("系统替代字体"))] + faces
  }

  private func systemFaceName(_ id: String) -> String {
    let components = id.components(separatedBy: ".")
    let weight: String
    switch components.first {
    case "ultraLight": weight = L("超细")
    case "thin": weight = L("纤细")
    case "light": weight = L("细体")
    case "medium": weight = L("中等")
    case "semibold": weight = L("半粗体")
    case "bold": weight = L("粗体")
    case "heavy": weight = L("特粗体")
    case "black": weight = L("极粗体")
    default: weight = L("常规")
    }
    return components.last == "italic" ? L("{0} · 斜体", weight) : weight
  }

  private var display: Binding<String?> {
    Binding(get: { draft.preferredDisplay }, set: { id in
      draft.preferredDisplay = id
      draft.preferredDisplayName = service.displayTargets.first { $0.id == id }?.name
    })
  }

  private var displayOptions: [(String?, String)] {
    var options: [(String?, String)] = [(nil, L("主显示器"))] + service.displayTargets.map { ($0.id, $0.name) }
    if let saved = draft.preferredDisplay, !options.contains(where: { $0.0 == saved }) {
      options.append((saved, L("{0}（未连接）", draft.preferredDisplayName ?? L("显示器"))))
    }
    return options
  }

  private var backgroundOptions: [(DesktopTypographyBackground.Kind, String)] {
    if #available(macOS 26.0, *) { return DesktopTypographyBackground.Kind.allCases.map { ($0, $0.title) } }
    var options = DesktopTypographyBackground.Kind.allCases.filter { $0 != .glass }.map { ($0, $0.title) }
    if draft.background.kind == .glass { options.append((.glass, L("磨砂（玻璃替代）"))) }
    return options
  }

  private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
      content()
    }.frame(maxWidth: .infinity, alignment: .leading)
  }

  private func colorPicker(_ title: String, selection: Binding<DesktopTypographyColor>, identifier: String) -> some View {
    let expanded = Binding(get: { activeColorPicker == identifier }, set: { isExpanded in
      if isExpanded { activeColorPicker = identifier }
      else if activeColorPicker == identifier { activeColorPicker = nil }
    })
    return DesktopTypographyColorPicker(title: title, selection: selection, expanded: expanded)
      .accessibilityIdentifier("desktopTypography.\(identifier)")
  }

  private func measure<Value: BinaryFloatingPoint>(_ title: String, value: Binding<Value>,
    range: ClosedRange<Value>, percent: Bool = false, identifier: String) -> some View {
    let number = Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = Value($0) })
    return field(title) {
      SettingsSlider(value: number, range: Double(range.lowerBound)...Double(range.upperBound),
        step: percent ? 0.01 : 1, label: title, showsTicks: false, readout: { value in
          if percent { value.formatted(.percent.precision(.fractionLength(0)).locale(Localization.locale)) }
          else { value.formatted(.number.precision(.fractionLength(0)).locale(Localization.locale)) }
        }, updatesContinuously: true)
        .frame(height: 28)
        .accessibilityIdentifier("desktopTypography.\(identifier)")
    }
  }

  private func apply() {
    do {
      try service.apply(draft)
      close()
    } catch let error as DesktopTypographyError {
      self.error = error.localizedDescription
    } catch {
      self.error = L("无法保存桌面组件：{0}", error.localizedDescription)
    }
  }
}

private extension DesktopTypographyAlignment {
  var title: String {
    switch self {
    case .left: return L("左对齐")
    case .center: return L("居中")
    case .right: return L("右对齐")
    }
  }
}

private extension DesktopTypographyAnchor {
  var title: String {
    switch self {
    case .center: return L("屏幕中央")
    case .topLeft: return L("左上角")
    case .topRight: return L("右上角")
    case .bottomLeft: return L("左下角")
    case .bottomRight: return L("右下角")
    }
  }
}

private extension DesktopTypographyBackground.Kind {
  var title: String {
    switch self {
    case .transparent: return L("透明")
    case .solid: return L("纯色")
    case .gradient: return L("双色渐变")
    case .frosted: return L("磨砂")
    case .glass: return L("液态玻璃")
    }
  }
}
