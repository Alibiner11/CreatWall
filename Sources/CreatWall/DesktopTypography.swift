import AppKit
import CoreText
import QuartzCore
import SwiftUI
import os

struct DesktopTypographyColor: Codable, Equatable {
  var red: Double
  var green: Double
  var blue: Double

  static let white = Self(red: 1, green: 1, blue: 1)
  static let charcoal = Self(red: 0.09, green: 0.10, blue: 0.15)
  static let indigo = Self(red: 0.26, green: 0.31, blue: 0.67)

  var nsColor: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: 1) }

  init(red: Double, green: Double, blue: Double) {
    self.red = red
    self.green = green
    self.blue = blue
  }

  init?(_ color: NSColor) {
    guard let rgb = color.usingColorSpace(.sRGB) else { return nil }
    self.init(red: rgb.redComponent, green: rgb.greenComponent, blue: rgb.blueComponent)
  }
}

struct DesktopTypographyBackground: Codable, Equatable {
  enum Kind: String, Codable, CaseIterable { case transparent, solid, gradient, frosted, glass }

  var kind = Kind.transparent
  var color = DesktopTypographyColor.charcoal
  var endColor = DesktopTypographyColor.indigo
  var opacity = 0.8
  var tintOpacity = 0.18
  var cornerRadius: CGFloat = 24
}

enum DesktopTypographyAnchor: String, Codable, CaseIterable {
  case center, topLeft, topRight, bottomLeft, bottomRight
}

enum DesktopTypographyAlignment: String, Codable, CaseIterable {
  case left, center, right

  func offset(for spareWidth: CGFloat) -> CGFloat {
    switch self {
    case .left: return 0
    case .center: return spareWidth / 2
    case .right: return spareWidth
    }
  }
}

enum DesktopTypographyStyle: String, Codable, CaseIterable, Identifiable {
  case standard, fine

  var id: Self { self }
  var spacing: Int { self == .fine ? 2 : 4 }
  var radius: CGFloat { self == .fine ? 1 : 1.5 }
}

enum DesktopTypographyContentSource: String, Codable, CaseIterable {
  case text, clock
}

enum DesktopTypographyClockFormat: String, Codable, CaseIterable {
  case hourMinute24, hourMinuteSecond24, hourMinute12, hourMinuteSecond12

  var pattern: String {
    switch self {
    case .hourMinute24: return "HH:mm"
    case .hourMinuteSecond24: return "HH:mm:ss"
    case .hourMinute12: return "h:mm a"
    case .hourMinuteSecond12: return "h:mm:ss a"
    }
  }

  var showsSeconds: Bool { self == .hourMinuteSecond24 || self == .hourMinuteSecond12 }
  var showsDayPeriod: Bool { self == .hourMinute12 || self == .hourMinuteSecond12 }

  func formatter(locale: Locale = .autoupdatingCurrent, timeZone: TimeZone = .autoupdatingCurrent) -> DateFormatter {
    let formatter = DateFormatter()
    // A component's explicit 12/24-hour choice must not be rewritten by the
    // system hour-cycle preference attached to autoupdatingCurrent.
    formatter.locale = Locale(identifier: locale.identifier)
    formatter.timeZone = timeZone
    formatter.dateFormat = pattern
    return formatter
  }
}

struct DesktopTypographyItem: Codable, Equatable, Identifiable {
  var id = UUID()
  var text = "CreatWall"
  var fontFamily = ""
  var fontFace = "bold"
  var fontSize: CGFloat = 140
  var alignment = DesktopTypographyAlignment.center
  var lineSpacing: CGFloat = 0
  var textColor = DesktopTypographyColor.white
  var textOpacity = 1.0
  var anchor = DesktopTypographyAnchor.center
  var preferredDisplay: String?
  var preferredDisplayName: String?
  var background = DesktopTypographyBackground()
  var style = DesktopTypographyStyle.standard
  var contentSource = DesktopTypographyContentSource.text
  var clockFormat = DesktopTypographyClockFormat.hourMinute24

  func resolvedText(at date: Date, formatter: DateFormatter? = nil) -> String {
    contentSource == .text ? text : (formatter ?? clockFormat.formatter()).string(from: date)
  }
}

extension DesktopTypographyItem {
  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decode(UUID.self, forKey: .id)
    text = try container.decode(String.self, forKey: .text)
    fontFamily = try container.decode(String.self, forKey: .fontFamily)
    fontFace = try container.decode(String.self, forKey: .fontFace)
    fontSize = try container.decode(CGFloat.self, forKey: .fontSize)
    alignment = try container.decode(DesktopTypographyAlignment.self, forKey: .alignment)
    lineSpacing = try container.decode(CGFloat.self, forKey: .lineSpacing)
    textColor = try container.decode(DesktopTypographyColor.self, forKey: .textColor)
    textOpacity = min(1, max(0, try container.decodeIfPresent(Double.self, forKey: .textOpacity) ?? 1))
    anchor = try container.decode(DesktopTypographyAnchor.self, forKey: .anchor)
    preferredDisplay = try container.decodeIfPresent(String.self, forKey: .preferredDisplay)
    preferredDisplayName = try container.decodeIfPresent(String.self, forKey: .preferredDisplayName)
    background = try container.decode(DesktopTypographyBackground.self, forKey: .background)
    style = try container.decodeIfPresent(DesktopTypographyStyle.self, forKey: .style) ?? .standard
    contentSource = try container.decodeIfPresent(DesktopTypographyContentSource.self, forKey: .contentSource) ?? .text
    clockFormat = try container.decodeIfPresent(DesktopTypographyClockFormat.self, forKey: .clockFormat) ?? .hourMinute24
  }
}

@MainActor enum DesktopTypographyFonts {
  private static let systemWeights: [(String, NSFont.Weight)] = [
    ("ultraLight", .ultraLight), ("thin", .thin), ("light", .light),
    ("regular", .regular), ("medium", .medium), ("semibold", .semibold),
    ("bold", .bold), ("heavy", .heavy), ("black", .black),
  ]

  static let systemFaces = systemWeights.flatMap { id, _ in [id, "\(id).italic"] }

  static func installedFaces(in family: String) -> [(String, String)] {
    (NSFontManager.shared.availableMembers(ofFontFamily: family) ?? []).compactMap { entry in
      guard entry.count >= 2, let name = entry[0] as? String, let face = entry[1] as? String else { return nil }
      return (name, face)
    }
  }

  static func font(for item: DesktopTypographyItem) -> NSFont {
    if !item.fontFamily.isEmpty, let font = NSFont(name: item.fontFace, size: item.fontSize) {
      return font
    }
    let face = item.fontFace.components(separatedBy: ".")
    let weight = systemWeights.first { $0.0 == face.first }?.1 ?? .regular
    let font = NSFont.systemFont(ofSize: item.fontSize, weight: weight)
    if face.last == "italic" {
      let descriptor = font.fontDescriptor
      return NSFont(descriptor: descriptor.withSymbolicTraits(descriptor.symbolicTraits.union(.italic)),
        size: item.fontSize) ?? font
    }
    return font
  }
}

enum DesktopTypographyError: LocalizedError {
  case emptyText, textTooLarge, noVisibleText, displayTooSmall, unreadableStore

  var errorDescription: String? {
    switch self {
    case .emptyText: return L("请输入组件文字。")
    case .textTooLarge: return L("这段文字太长或排版尺寸过大。请缩短文字、调整换行或减小字号。")
    case .noVisibleText: return L("这段文字没有可显示的字形。")
    case .displayTooSmall: return L("这段文字在所选显示器上会太小。请缩短文字或调整换行。")
    case .unreadableStore: return L("无法读取桌面组件。已保留原文件。")
    }
  }
}

struct DesktopTypographyRaster {
  let size: CGSize
  let points: [CGPoint]
  let spacing: Int
  let radius: CGFloat
  private static let guardBand: CGFloat = 2

  private struct Line {
    let text: CTLine
    let width: CGFloat
    let leadingEdge: CGFloat
    let baseline: CGFloat
  }

  @MainActor static func render(_ item: DesktopTypographyItem, text resolvedText: String? = nil) throws -> Self {
    if item.contentSource == .clock {
      let formatter = item.clockFormat.formatter()
      let layout = try ClockLayout(item: item, formatter: formatter)
      return try layout.render(resolvedText ?? formatter.string(from: .now))
    }
    let text = resolvedText ?? item.text
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      throw DesktopTypographyError.emptyText
    }
    // Checking the input and bitmap dimensions bounds native shaping and sampling work.
    guard text.utf16.count <= 12_000, (12...300).contains(item.fontSize),
      (0...80).contains(item.lineSpacing)
    else { throw DesktopTypographyError.textTooLarge }
    let rows = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
    guard rows.count <= 128 else { throw DesktopTypographyError.textTooLarge }

    let font = DesktopTypographyFonts.font(for: item)
    let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
    var lines: [Line] = []
    var naturalWidth: CGFloat = 0
    var naturalHeight: CGFloat = 0
    for row in rows {
      let line = CTLineCreateWithAttributedString(NSAttributedString(string: String(row), attributes: attributes))
      var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
      let advance = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
      let ink = CTLineGetImageBounds(line, nil)
      let left = ink.isNull ? 0 : min(0, ink.minX)
      let right = ink.isNull ? advance : max(advance, ink.maxX)
      let above = max(ascent, font.ascender, ink.isNull ? 0 : ink.maxY)
      let below = max(descent, -font.descender, ink.isNull ? 0 : -ink.minY)
      let width = right - left
      lines.append(Line(text: line, width: width, leadingEdge: left, baseline: naturalHeight + above))
      naturalWidth = max(naturalWidth, width)
      naturalHeight += above + below + max(0, leading, font.leading) + item.lineSpacing
    }
    naturalHeight -= item.lineSpacing
    let width = ceil(naturalWidth + guardBand * 2)
    let height = ceil(naturalHeight + guardBand * 2)
    return try rasterize(size: CGSize(width: width, height: height), style: item.style) { bitmap in
      for line in lines {
        bitmap.textPosition = CGPoint(
          x: guardBand + item.alignment.offset(for: naturalWidth - line.width) - line.leadingEdge,
          y: height - guardBand - line.baseline)
        CTLineDraw(line.text, bitmap)
      }
    }
  }

  // Clock values use the same raster and sampler as text, with fixed logical
  // numeral slots and a reserved day-period run instead of measured line width.
  struct ClockLayout {
    private struct Glyph {
      let line: CTLine
      let width: CGFloat
      let left: CGFloat
      let ascent: CGFloat
      let descent: CGFloat

      init(_ value: String, font: CTFont) {
        line = CTLineCreateWithAttributedString(NSAttributedString(string: value, attributes: [
          NSAttributedString.Key(rawValue: kCTFontAttributeName as String): font,
          NSAttributedString.Key(rawValue: kCTForegroundColorAttributeName as String): NSColor.white.cgColor,
        ]))
        var above: CGFloat = 0, below: CGFloat = 0
        let advance = CTLineGetTypographicBounds(line, &above, &below, nil)
        let ink = CTLineGetImageBounds(line, nil)
        left = ink.isNull ? 0 : min(0, ink.minX)
        width = (ink.isNull ? advance : max(advance, ink.maxX)) - left
        ascent = max(above, ink.isNull ? 0 : ink.maxY)
        descent = max(below, ink.isNull ? 0 : -ink.minY)
      }

      func draw(in bitmap: CGContext, x: CGFloat, baseline: CGFloat) {
        bitmap.textPosition = CGPoint(x: x - left, y: baseline)
        CTLineDraw(line, bitmap)
      }
    }

    private let format: DesktopTypographyClockFormat
    private let style: DesktopTypographyStyle
    private let digits: [Glyph]
    private let separator: Glyph
    private let periods: [String: Glyph]
    private let digitWidth: CGFloat
    private let periodGap: CGFloat
    private let periodWidth: CGFloat
    private let periodOnLeft: Bool
    private let size: CGSize
    private let baseline: CGFloat

    @MainActor init(item: DesktopTypographyItem, formatter: DateFormatter) throws {
      guard (12...300).contains(item.fontSize) else { throw DesktopTypographyError.textTooLarge }
      format = item.clockFormat
      style = item.style
      let face = DesktopTypographyFonts.font(for: item) as CTFont
      let tabular = CTFontDescriptorCreateCopyWithFeature(CTFontCopyFontDescriptor(face),
        NSNumber(value: kNumberSpacingType), NSNumber(value: kMonospacedNumbersSelector))
      let font = CTFontCreateCopyWithAttributes(face, 0, nil, tabular)
      let reference = Date(timeIntervalSinceReferenceDate: 0)
      let samples = item.clockFormat.formatter(locale: formatter.locale ?? .autoupdatingCurrent,
        timeZone: .gmt)
      samples.dateFormat = "s"
      digits = (0...9).map { Glyph(samples.string(from: reference.addingTimeInterval(Double($0))), font: font) }
      separator = Glyph(":", font: font)
      if format.showsDayPeriod {
        samples.dateFormat = "a"
        let names = Set([samples.string(from: reference), samples.string(from: reference.addingTimeInterval(12 * 3600))])
        periods = Dictionary(uniqueKeysWithValues: names.map { ($0, Glyph($0, font: font)) })
        periodGap = Glyph(" ", font: font).width
        samples.dateFormat = format.pattern
        let example = samples.string(from: reference.addingTimeInterval(11 * 3600 + 11 * 61))
        periodOnLeft = Self.periodPrecedesNumbers(in: example, font: font)
      } else {
        periods = [:]
        periodGap = 0
        periodOnLeft = false
      }
      periodWidth = periods.values.map(\.width).max() ?? 0
      digitWidth = digits.map(\.width).max() ?? 0
      let glyphs = digits + [separator] + Array(periods.values)
      let top = max(CTFontGetAscent(font), glyphs.map(\.ascent).max() ?? 0)
      let bottom = max(CTFontGetDescent(font), glyphs.map(\.descent).max() ?? 0)
      let pairs: CGFloat = format.showsSeconds ? 3 : 2
      let contentWidth = pairs * 2 * digitWidth + (pairs - 1) * separator.width
        + periodGap + periodWidth
      size = CGSize(width: ceil(contentWidth + 2 * guardBand),
        height: ceil(top + bottom + max(0, CTFontGetLeading(font)) + 2 * guardBand))
      baseline = size.height - guardBand - top
    }

    private static func periodPrecedesNumbers(in example: String, font: CTFont) -> Bool {
      let parts = example.split(maxSplits: 1, whereSeparator: \.isWhitespace)
      guard parts.count == 2 else { return false }
      let numberEnd = parts[0].utf16.count
      let periodStart = (example as NSString).range(of: String(parts[1]), options: .backwards).location
      let nativeLine = Glyph(example, font: font).line
      var numberX = CGFloat.infinity
      var periodX = CGFloat.infinity
      // Core Text resolves the visual order of the same localized string and
      // face. The digits still fill their fixed slots in numeric order.
      for run in CTLineGetGlyphRuns(nativeLine) as! [CTRun] {
        let count = CTRunGetGlyphCount(run)
        guard count > 0 else { continue }
        var indices = Array(repeating: 0, count: count)
        var positions = Array(repeating: CGPoint.zero, count: count)
        CTRunGetStringIndices(run, CFRange(location: 0, length: 0), &indices)
        CTRunGetPositions(run, CFRange(location: 0, length: 0), &positions)
        for (index, position) in zip(indices, positions) {
          if index >= 0 && index < numberEnd { numberX = min(numberX, position.x) }
          if index >= periodStart { periodX = min(periodX, position.x) }
        }
      }
      return periodX < numberX
    }

    func render(_ text: String) throws -> DesktopTypographyRaster {
      let parts = text.split(maxSplits: 1, whereSeparator: \.isWhitespace)
      let values = parts.first?.compactMap(\.wholeNumberValue) ?? []
      let slots = format.showsSeconds ? 6 : 4
      let blanks = slots - values.count
      guard blanks == 0 || (blanks == 1 && format.showsDayPeriod),
        values.allSatisfy({ digits.indices.contains($0) })
      else { throw DesktopTypographyError.noVisibleText }
      let suffix = parts.count == 2 ? periods[String(parts[1])] : nil
      guard !format.showsDayPeriod || suffix != nil else { throw DesktopTypographyError.noVisibleText }
      return try rasterize(size: size, style: style, clock: true) { bitmap in
        var x = guardBand
        if periodOnLeft, let suffix {
          suffix.draw(in: bitmap, x: x + periodWidth - suffix.width, baseline: baseline)
          x += periodWidth + periodGap
        }
        for index in 0..<slots {
          if index > 0 && index.isMultiple(of: 2) {
            separator.draw(in: bitmap, x: x, baseline: baseline)
            x += separator.width
          }
          if index >= blanks {
            let digit = digits[values[index - blanks]]
            digit.draw(in: bitmap, x: x + (digitWidth - digit.width) / 2, baseline: baseline)
          }
          x += digitWidth
        }
        if !periodOnLeft { suffix?.draw(in: bitmap, x: x + periodGap, baseline: baseline) }
      }
    }
  }

  private static func rasterize(size: CGSize, style: DesktopTypographyStyle, clock: Bool = false,
                                draw: (CGContext) -> Void) throws -> Self {
    let (width, height) = (size.width, size.height)
    guard width > 0, height > 0, width <= 8_192, height <= 8_192, width * height <= 4_000_000
    else { throw DesktopTypographyError.textTooLarge }

    let columns = Int(width), bitmapRows = Int(height), stride = columns * 4
    guard let bitmap = CGContext(data: nil, width: columns, height: bitmapRows, bitsPerComponent: 8,
      bytesPerRow: stride, space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
      let bytes = bitmap.data?.assumingMemoryBound(to: UInt8.self)
    else { throw DesktopTypographyError.textTooLarge }
    bitmap.clear(CGRect(x: 0, y: 0, width: width, height: height))
    draw(bitmap)

    // Standard keeps its existing larger-mask fallback. Fine counts actual ink
    // so ordinary masks retain the reference 2-point grid.
    let standardLimit = 18_000
    let fineLimit = clock ? 36_000 : 24_000
    func gridSpacing(minimum: Int, limit: Int) -> Int {
      var spacing = max(minimum, Int(ceil(sqrt(width * height / Double(limit)))))
      while ((columns + spacing - 1) / spacing) * ((bitmapRows + spacing - 1) / spacing) > limit {
        spacing += 1
      }
      return spacing
    }
    func sample(spacing: Int, limit: Int) -> [CGPoint]? {
      let startX = -((spacing - columns % spacing) % spacing + 1) / 2
      let startY = -((spacing - bitmapRows % spacing) % spacing + 1) / 2
      let halfStep = CGFloat(spacing) / 2
      var points: [CGPoint] = []
      var y = startY
      while y < bitmapRows {
        let firstRow = max(0, y), lastRow = min(bitmapRows, y + spacing)
        var x = startX
        while x < columns {
          let firstAlpha = max(0, x) * 4 + 3
          let endAlpha = min(columns, x + spacing) * 4
          var row = firstRow
          cell: while row < lastRow {
            let rowBytes = bytes + row * stride
            var alpha = firstAlpha
            while alpha < endAlpha {
              if rowBytes[alpha] > 32 {
                guard points.count < limit else { return nil }
                points.append(CGPoint(x: CGFloat(x) + halfStep, y: height - CGFloat(y) - halfStep))
                break cell
              }
              alpha += 4
            }
            row += 1
          }
          x += spacing
        }
        y += spacing
      }
      return points
    }
    defer { withExtendedLifetime(bitmap) {} }
    // A clock chooses pitch from its reserved bounds before sampling any digits.
    let limit = style == .standard ? standardLimit : fineLimit
    let step = style == .standard || clock ? gridSpacing(minimum: style.spacing, limit: limit) : style.spacing
    guard let points = sample(spacing: step, limit: limit) else { throw DesktopTypographyError.textTooLarge }
    guard !points.isEmpty else { throw DesktopTypographyError.noVisibleText }
    return Self(size: size, points: points, spacing: step, radius: style.radius)
  }
}

struct DesktopTypographyPlacement {
  // CreatWall's external gap from the system's visible desktop bounds.
  static let edgeInset: CGFloat = 20
  private static let motionReserve: CGFloat = 192
  private static let backgroundPadding: CGFloat = 16
  private static let transparentPadding: CGFloat = 2

  let windowFrame: CGRect
  let surfaceFrame: CGRect // Screen coordinates, like windowFrame.
  let textOrigin: CGPoint // Window-local coordinates.
  let scale: CGFloat

  init?(textSize: CGSize, screenFrame: CGRect, visibleFrame: CGRect,
        anchor: DesktopTypographyAnchor, transparent: Bool) {
    guard visibleFrame.width > 0, visibleFrame.height > 0, textSize.width > 0, textSize.height > 0 else { return nil }
    let insetX = min(Self.edgeInset, visibleFrame.width / 4)
    let insetY = min(Self.edgeInset, visibleFrame.height / 4)
    let desktop = visibleFrame.insetBy(dx: insetX, dy: insetY)
    let padding = transparent ? Self.transparentPadding : Self.backgroundPadding
    let natural = CGSize(width: textSize.width + 2 * padding, height: textSize.height + 2 * padding)
    scale = min(1, desktop.width / natural.width, desktop.height / natural.height)
    let width = natural.width * scale
    let height = natural.height * scale
    let x: CGFloat
    let y: CGFloat
    switch anchor {
    case .center:
      x = min(max(screenFrame.midX - width / 2, desktop.minX), desktop.maxX - width)
      y = min(max(screenFrame.midY - height / 2, desktop.minY), desktop.maxY - height)
    case .topLeft:
      x = desktop.minX
      y = desktop.maxY - height
    case .topRight:
      x = desktop.maxX - width
      y = desktop.maxY - height
    case .bottomLeft:
      x = desktop.minX
      y = desktop.minY
    case .bottomRight:
      x = desktop.maxX - width
      y = desktop.minY
    }
    surfaceFrame = CGRect(x: x, y: y, width: width, height: height)
    windowFrame = surfaceFrame.insetBy(dx: -Self.motionReserve, dy: -Self.motionReserve).intersection(visibleFrame)
    textOrigin = CGPoint(x: x - windowFrame.minX + padding * scale,
                         y: y - windowFrame.minY + padding * scale)
  }
}

// Springs and cursor repulsion adapted from Componentry's Particle Typography (MIT).
// See Resources/Componentry-LICENSE.txt for its copyright and permission notice.
struct DesktopTypographyParticle {
  static let hoverRadius: CGFloat = 120
  let origin: CGPoint
  var position: CGPoint
  var velocity: CGVector

  init(origin: CGPoint, offset: CGVector = .zero, velocity: CGVector = .zero) {
    self.origin = origin
    position = CGPoint(x: origin.x + offset.dx, y: origin.y + offset.dy)
    self.velocity = velocity
  }

  mutating func advance(cursor: CGPoint?, bounds: CGRect) -> Bool {
    if let cursor {
      let dx = position.x - cursor.x, dy = position.y - cursor.y
      let squaredDistance = dx * dx + dy * dy
      if squaredDistance < Self.hoverRadius * Self.hoverRadius {
        let distance = sqrt(squaredDistance)
        let force = (Self.hoverRadius - distance) / Self.hoverRadius * 15
        if distance < 0.0001 {
          velocity.dx += force
        } else {
          velocity.dx += dx / distance * force
          velocity.dy += dy / distance * force
        }
      }
    }
    velocity.dx = (velocity.dx + (origin.x - position.x) * 0.08) * 0.85
    velocity.dy = (velocity.dy + (origin.y - position.y) * 0.08) * 0.85
    position.x += velocity.dx
    position.y += velocity.dy
    if position.x < bounds.minX || position.x > bounds.maxX {
      position.x = max(bounds.minX, min(bounds.maxX, position.x))
      velocity.dx = 0
    }
    if position.y < bounds.minY || position.y > bounds.maxY {
      position.y = max(bounds.minY, min(bounds.maxY, position.y))
      velocity.dy = 0
    }
    let unsettled = abs(position.x - origin.x) > 0.02 || abs(position.y - origin.y) > 0.02
      || abs(velocity.dx) > 0.02 || abs(velocity.dy) > 0.02
    if !unsettled {
      position = origin
      velocity = .zero
    }
    return unsettled
  }
}

private struct DesktopTypographyLibrary: Codable {
  let items: [DesktopTypographyItem]
}

@MainActor final class DesktopTypographyService: ObservableObject {
  @Published private(set) var items: [DesktopTypographyItem] = []
  @Published var previewItem: DesktopTypographyItem?
  @Published private(set) var displayTargets: [DesktopTypographyDisplay] = []
  @Published private(set) var error: String?
  @Published private(set) var clockText: [UUID: String] = [:]
  let directory: URL
  private var writeBlocked = false
  private var started = false
  private var windows: [UUID: DesktopTypographyWindow] = [:]
  private var layouts: [UUID: DesktopTypographyRaster] = [:]
  private var observers: [(NotificationCenter, NSObjectProtocol)] = []
  private var pauses: Set<Pause> = []
  private var pointerTimer: Timer?
  private var clockTimer: Timer?
  private var clockFormatters: [DesktopTypographyClockFormat: DateFormatter] = [:]
  private var clockLayouts: [UUID: DesktopTypographyRaster.ClockLayout] = [:]
  private var activePolling = false
  private var reduceMotion = false
  private let logger = Logger(subsystem: "com.creatwall.desktop", category: "desktop-typography")

  private enum Pause: Hashable { case systemSleep, displaySleep, inactiveSession, locked }
  private var libraryURL: URL { directory.appendingPathComponent("components.json") }

  init(directory: URL) {
    self.directory = directory
    do {
      let data = try Data(contentsOf: libraryURL)
      items = try JSONDecoder().decode(DesktopTypographyLibrary.self, from: data).items
    } catch let failure as CocoaError where failure.code == .fileReadNoSuchFile {
      // The file is created on the first Apply.
    } catch {
      writeBlocked = true
      self.error = DesktopTypographyError.unreadableStore.localizedDescription
    }
  }

  var isPointerPolling: Bool { pointerTimer != nil }

  func raster(for item: DesktopTypographyItem) -> DesktopTypographyRaster? { layouts[item.id] }

  func cardRaster(for item: DesktopTypographyItem) -> DesktopTypographyRaster? {
    if previewItem != item, let raster = layouts[item.id] { return raster }
    return try? DesktopTypographyRaster.render(item, text: item.resolvedText(at: .now))
  }

  func start(reduceMotion: Bool? = nil) {
    guard !started else { return }
    started = true
    self.reduceMotion = reduceMotion ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    observe(.default, NSApplication.didChangeScreenParametersNotification) { $0.refreshDisplays() }
    let workspace = NSWorkspace.shared.notificationCenter
    observe(workspace, NSWorkspace.accessibilityDisplayOptionsDidChangeNotification) { service in
      service.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
      service.updateActivity()
    }
    for (reason, pause, resume) in [
      (Pause.systemSleep, NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification),
      (.displaySleep, NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification),
      (.inactiveSession, NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification),
    ] {
      observe(workspace, pause) { $0.setPaused(reason, true) }
      observe(workspace, resume) { $0.setPaused(reason, false) }
    }
    // Lock/unlock are delivered separately from workspace session switches.
    let distributed = DistributedNotificationCenter.default()
    observe(distributed, Notification.Name("com.apple.screenIsLocked")) { $0.setPaused(.locked, true) }
    observe(distributed, Notification.Name("com.apple.screenIsUnlocked")) { $0.setPaused(.locked, false) }
    for name in [Notification.Name.NSSystemClockDidChange, .NSSystemTimeZoneDidChange,
      NSLocale.currentLocaleDidChangeNotification] {
      observe(.default, name) { service in
        service.clockFormatters.removeAll()
        service.clockLayouts.removeAll()
        service.updateClocks()
      }
    }
    refreshDisplays()
    updateClocks()
  }

  func shutdown() {
    started = false
    previewItem = nil
    observers.forEach { $0.0.removeObserver($0.1) }
    observers.removeAll()
    pointerTimer?.invalidate()
    pointerTimer = nil
    clockTimer?.invalidate()
    clockTimer = nil
    clockFormatters.removeAll()
    clockLayouts.removeAll()
    clockText.removeAll()
    windows.values.forEach { $0.close() }
    windows.removeAll()
    layouts.removeAll()
    pauses.removeAll()
  }

  func apply(_ item: DesktopTypographyItem) throws {
    guard !writeBlocked else { throw DesktopTypographyError.unreadableStore }
    let text = resolvedText(for: item, at: .now)
    let clockLayout = item.contentSource == .clock
      ? try DesktopTypographyRaster.ClockLayout(item: item, formatter: clockFormatter(for: item.clockFormat)) : nil
    let raster = try clockLayout?.render(text) ?? DesktopTypographyRaster.render(item, text: text)
    if let display = display(for: item),
      let placement = DesktopTypographyPlacement(textSize: raster.size, screenFrame: display.frame,
        visibleFrame: display.visibleFrame,
        anchor: item.anchor, transparent: item.background.kind == .transparent),
      item.fontSize * placement.scale < 12
    {
      throw DesktopTypographyError.displayTooSmall
    }

    var next = items
    if let index = next.firstIndex(where: { $0.id == item.id }) {
      next[index] = item
    } else if let index = next.firstIndex(where: { $0.style == item.style }) {
      next[index] = item
    } else {
      next.append(item)
    }
    next.removeAll { $0.style == item.style && $0.id != item.id }
    let retired = items.filter { old in !next.contains { $0.id == old.id } }
    try save(next)
    for old in retired {
      layouts.removeValue(forKey: old.id)
      clockLayouts.removeValue(forKey: old.id)
      clockText.removeValue(forKey: old.id)
      windows.removeValue(forKey: old.id)?.close()
    }
    layouts[item.id] = raster
    clockLayouts[item.id] = clockLayout
    clockText[item.id] = item.contentSource == .clock ? text : nil
    if started {
      show(item, raster: raster)
      updateActivity()
      updateClocks()
    }
  }

  func remove(_ item: DesktopTypographyItem) throws {
    guard items.contains(where: { $0.id == item.id }) else { return }
    try save(items.filter { $0.id != item.id })
    layouts.removeValue(forKey: item.id)
    clockLayouts.removeValue(forKey: item.id)
    clockText.removeValue(forKey: item.id)
    windows.removeValue(forKey: item.id)?.close()
    updateActivity()
    updateClocks()
  }

  private func save(_ next: [DesktopTypographyItem]) throws {
    guard !writeBlocked else { throw DesktopTypographyError.unreadableStore }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try JSONEncoder().encode(DesktopTypographyLibrary(items: next)).write(to: libraryURL, options: .atomic)
    items = next
    error = nil
  }

  private func observe(_ center: NotificationCenter, _ name: Notification.Name,
                        action: @escaping @MainActor (DesktopTypographyService) -> Void) {
    let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self, self.started else { return }
        action(self)
      }
    }
    observers.append((center, token))
  }

  private func display(for item: DesktopTypographyItem) -> DesktopTypographyDisplay? {
    displayTargets.first { $0.id == item.preferredDisplay } ?? displayTargets.first
  }

  private func refreshDisplays() {
    displayTargets = DesktopTypographyDisplay.connected
    let now = Date()
    for item in items {
      do {
        let text = resolvedText(for: item, at: now)
        let cached = item.contentSource == .text || (clockText[item.id] == text && clockLayouts[item.id] != nil)
          ? layouts[item.id] : nil
        let raster = try cached ?? renderStoredItem(item, text: text)
        layouts[item.id] = raster
        if item.contentSource == .clock, clockText[item.id] != text { clockText[item.id] = text }
        show(item, raster: raster)
      } catch {
        self.error = error.localizedDescription
        logger.error("Could not restore desktop typography \(item.id.uuidString, privacy: .public)")
      }
    }
    updateActivity()
  }

  private func show(_ item: DesktopTypographyItem, raster: DesktopTypographyRaster, clockTick: Bool = false,
                    preserveClockMotion: Bool = false) {
    guard let display = display(for: item),
      let placement = DesktopTypographyPlacement(textSize: raster.size, screenFrame: display.frame,
        visibleFrame: display.visibleFrame,
        anchor: item.anchor, transparent: item.background.kind == .transparent)
    else {
      windows.removeValue(forKey: item.id)?.close()
      return
    }
    let window = windows[item.id] ?? DesktopTypographyWindow(id: item.id)
    let allowsMotion = pauses.isEmpty && !reduceMotion
    window.show(item, raster: raster, placement: placement, animated: !clockTick && allowsMotion,
      preserveClockMotion: preserveClockMotion && allowsMotion)
    windows[item.id] = window
    if !clockTick {
      logger.debug("Positioned typography \(item.id.uuidString, privacy: .public) on display \(display.id, privacy: .public)")
    }
  }

  private func setPaused(_ reason: Pause, _ paused: Bool) {
    if paused { pauses.insert(reason) } else { pauses.remove(reason) }
    updateActivity()
    updateClocks()
  }

  private func resolvedText(for item: DesktopTypographyItem, at date: Date) -> String {
    guard item.contentSource == .clock else { return item.text }
    return clockFormatter(for: item.clockFormat).string(from: date)
  }

  private func clockFormatter(for format: DesktopTypographyClockFormat) -> DateFormatter {
    if let formatter = clockFormatters[format] { return formatter }
    let formatter = format.formatter()
    clockFormatters[format] = formatter
    return formatter
  }

  private func renderStoredItem(_ item: DesktopTypographyItem, text: String) throws -> DesktopTypographyRaster {
    guard item.contentSource == .clock else { return try DesktopTypographyRaster.render(item, text: text) }
    let layout = try clockLayouts[item.id]
      ?? DesktopTypographyRaster.ClockLayout(item: item, formatter: clockFormatter(for: item.clockFormat))
    let raster = try layout.render(text)
    clockLayouts[item.id] = layout
    return raster
  }

  private func updateClocks() {
    clockTimer?.invalidate()
    clockTimer = nil
    guard started, pauses.isEmpty else { return }
    let clocks = items.filter { $0.contentSource == .clock }
    guard !clocks.isEmpty else { return }
    let now = Date()
    for item in clocks {
      let text = resolvedText(for: item, at: now)
      let hasPreviousLayout = clockLayouts[item.id] != nil
      guard clockText[item.id] != text || !hasPreviousLayout else { continue }
      do {
        let raster = try renderStoredItem(item, text: text)
        layouts[item.id] = raster
        show(item, raster: raster, clockTick: true, preserveClockMotion: hasPreviousLayout)
        clockText[item.id] = text
        logger.debug("Updated particle clock \(item.id.uuidString, privacy: .public) \(text, privacy: .public)")
      } catch {
        layouts.removeValue(forKey: item.id)
        windows.removeValue(forKey: item.id)?.close()
        clockText.removeValue(forKey: item.id)
        self.error = error.localizedDescription
      }
    }
    let unit: TimeInterval = clocks.contains { $0.clockFormat.showsSeconds } ? 1 : 60
    let timestamp = now.timeIntervalSinceReferenceDate
    let nextBoundary = Date(timeIntervalSinceReferenceDate: (floor(timestamp / unit) + 1) * unit)
    let timer = Timer(fire: nextBoundary, interval: 0, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated { self?.updateClocks() }
    }
    timer.tolerance = unit == 1 ? 0.025 : 0.1
    clockTimer = timer
    RunLoop.main.add(timer, forMode: .common)
  }

  private func updateActivity() {
    guard started, pauses.isEmpty, !reduceMotion, !windows.isEmpty else {
      pointerTimer?.invalidate()
      pointerTimer = nil
      windows.values.forEach { $0.particles.settle() }
      return
    }
    if pointerTimer == nil { schedulePolling(active: true) }
  }

  private func schedulePolling(active: Bool) {
    pointerTimer?.invalidate()
    activePolling = active
    let timer = Timer(timeInterval: active ? 1.0 / 60 : 1.0 / 20, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.tick() }
    }
    timer.tolerance = active ? 0.002 : 0.008
    pointerTimer = timer
    RunLoop.main.add(timer, forMode: .common)
  }

  private func tick() {
    let cursor = NSEvent.mouseLocation
    var animated = false
    for window in windows.values {
      let local = CGPoint(x: cursor.x - window.frame.minX, y: cursor.y - window.frame.minY)
      if window.particles.advance(cursor: local) { animated = true }
    }
    if animated != activePolling { schedulePolling(active: animated) }
  }
}

struct DesktopTypographyDisplay: Identifiable, Equatable {
  let id: String
  let name: String
  let frame: CGRect
  let visibleFrame: CGRect

  @MainActor static var connected: [Self] {
    let screens = NSScreen.screens
    let nameCounts = Dictionary(grouping: screens, by: \.localizedName).mapValues(\.count)
    return screens.enumerated().compactMap { index, screen in
      guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
        return nil
      }
      let displayID = CGDirectDisplayID(number.uint32Value)
      let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue()
      let id = uuid.map { CFUUIDCreateString(nil, $0) as String } ?? "display:\(displayID)"
      let name = screen.localizedName
      let suffix = (index + 1).formatted(.number.locale(Localization.locale))
      return Self(id: id, name: nameCounts[name] == 1 ? name : "\(name) (\(suffix))",
        frame: screen.frame, visibleFrame: screen.visibleFrame)
    }
  }
}

@MainActor final class DesktopTypographyWindow: NSWindow {
  let particles = DesktopTypographyParticleView()
  private let surface = NSView()
  private let host = NSView()
  private var configuredBackground: DesktopTypographyBackground?
  private var configuredPlacement: DesktopTypographyPlacement?

  init(id: UUID) {
    super.init(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
    // Video wallpaper occupies desktopIconWindow - 1. Normal application windows are above both.
    level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)))
    collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
    ignoresMouseEvents = true
    isOpaque = false
    backgroundColor = .clear
    hasShadow = false
    isReleasedWhenClosed = false
    isRestorable = false
    hidesOnDeactivate = false
    title = L("粒子文字")
    identifier = .init("CreatWall.DesktopTypography.\(id.uuidString)")
    surface.wantsLayer = true
    particles.wantsLayer = true
    host.addSubview(surface)
    host.addSubview(particles)
    contentView = host
  }

  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }

  func show(_ item: DesktopTypographyItem, raster: DesktopTypographyRaster,
            placement: DesktopTypographyPlacement, animated: Bool, preserveClockMotion: Bool = false) {
    configure(item, raster: raster, placement: placement, animated: animated, preserveClockMotion: preserveClockMotion)
    if !isVisible { orderFrontRegardless() }
  }

  func configure(_ item: DesktopTypographyItem, raster: DesktopTypographyRaster,
                 placement: DesktopTypographyPlacement, animated: Bool, preserveClockMotion: Bool = false) {
    // AppKit can align fractional requested origins to whole screen points.
    // Compare successive requests to decide whether a clock's local geometry changed.
    let samePlacement = configuredPlacement?.windowFrame == placement.windowFrame
      && configuredPlacement?.textOrigin == placement.textOrigin
      && configuredPlacement?.scale == placement.scale
    if (!preserveClockMotion || !samePlacement) && frame != placement.windowFrame {
      setFrame(placement.windowFrame, display: false)
    }
    configuredPlacement = placement
    surface.frame = placement.surfaceFrame.offsetBy(dx: -placement.windowFrame.minX, dy: -placement.windowFrame.minY)
    particles.frame = host.bounds
    if configuredBackground != item.background {
      renderBackground(item.background)
      configuredBackground = item.background
    }
    let radius = min(item.background.cornerRadius * placement.scale, surface.bounds.width / 2, surface.bounds.height / 2)
    surface.layer?.cornerRadius = radius
    if #available(macOS 26.0, *), let glass = surface.subviews.first as? NSGlassEffectView {
      glass.cornerRadius = radius
    }
    surface.layer?.sublayers?.first(where: { $0 is CAGradientLayer })?.frame = surface.bounds
    particles.configure(item: item, raster: raster, placement: placement, animated: animated,
      preserveClockMotion: preserveClockMotion && samePlacement)
  }

  private func renderBackground(_ background: DesktopTypographyBackground) {
    surface.subviews.forEach { $0.removeFromSuperview() }
    guard let layer = surface.layer else { return }
    layer.sublayers?.filter { $0 is CAGradientLayer }.forEach { $0.removeFromSuperlayer() }
    layer.backgroundColor = nil
    surface.isHidden = background.kind == .transparent
    guard !surface.isHidden else { return }
    layer.cornerCurve = .continuous
    layer.masksToBounds = true
    let color = background.color.nsColor
    switch background.kind {
    case .transparent: break
    case .solid:
      layer.backgroundColor = color.withAlphaComponent(background.opacity).cgColor
    case .gradient:
      let gradient = CAGradientLayer()
      gradient.frame = surface.bounds
      gradient.startPoint = CGPoint(x: 0, y: 1)
      gradient.endPoint = CGPoint(x: 1, y: 0)
      gradient.colors = [color.withAlphaComponent(background.opacity).cgColor,
        background.endColor.nsColor.withAlphaComponent(background.opacity).cgColor]
      layer.addSublayer(gradient)
    case .frosted, .glass:
      if #available(macOS 26.0, *), background.kind == .glass {
        let glass = NSGlassEffectView(frame: surface.bounds)
        glass.autoresizingMask = [.width, .height]
        glass.style = .regular
        if background.tintOpacity > 0 { glass.tintColor = color.withAlphaComponent(background.tintOpacity) }
        glass.alphaValue = background.opacity
        surface.addSubview(glass)
      } else {
        let blur = NSVisualEffectView(frame: surface.bounds)
        blur.autoresizingMask = [.width, .height]
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.alphaValue = background.opacity
        surface.addSubview(blur)
        let tint = NSView(frame: surface.bounds)
        tint.autoresizingMask = [.width, .height]
        tint.wantsLayer = true
        tint.layer?.backgroundColor = color.withAlphaComponent(background.tintOpacity * background.opacity).cgColor
        surface.addSubview(tint)
      }
    }
  }
}

@MainActor final class DesktopTypographyParticleView: NSView {
  private struct Site: Hashable {
    let x: CGFloat
    let y: CGFloat

    init(_ point: CGPoint) { x = point.x; y = point.y }
  }

  private(set) var particles: [DesktopTypographyParticle] = []
  private var color = NSColor.white
  private var radius = DesktopTypographyStyle.standard.radius
  private var influenceArea = CGRect.null
  private var edge = CGRect.zero
  private var moving = false

  func configure(item: DesktopTypographyItem, raster: DesktopTypographyRaster,
                 placement: DesktopTypographyPlacement, animated: Bool, preserveClockMotion: Bool) {
    color = item.textColor.nsColor
    alphaValue = item.textOpacity
    radius = raster.radius * placement.scale
    edge = bounds.insetBy(dx: radius, dy: radius)
    let text = CGRect(origin: placement.textOrigin,
      size: CGSize(width: raster.size.width * placement.scale, height: raster.size.height * placement.scale))
    influenceArea = text.insetBy(dx: -DesktopTypographyParticle.hoverRadius, dy: -DesktopTypographyParticle.hoverRadius)
    let displaced = preserveClockMotion && moving ? Dictionary(uniqueKeysWithValues: particles.compactMap { particle in
      (particle.position != particle.origin || particle.velocity != .zero) ? (Site(particle.origin), particle) : nil
    }) : [:]
    var retainedMotion = false
    particles = raster.points.map { point in
      let origin = CGPoint(x: text.minX + point.x * placement.scale, y: text.minY + point.y * placement.scale)
      if let previous = displaced[Site(origin)] {
        retainedMotion = true
        return previous
      }
      if animated {
        return DesktopTypographyParticle(origin: origin,
          offset: CGVector(dx: .random(in: -5...5), dy: .random(in: -5...5)),
          velocity: CGVector(dx: .random(in: -2.5...2.5), dy: .random(in: -2.5...2.5)))
      }
      return DesktopTypographyParticle(origin: origin)
    }
    moving = animated || retainedMotion
    needsDisplay = true
  }

  func settle() {
    guard moving else { return }
    for i in particles.indices {
      particles[i].position = particles[i].origin
      particles[i].velocity = .zero
    }
    moving = false
    needsDisplay = true
  }

  func advance(cursor: CGPoint) -> Bool {
    let nearby = influenceArea.contains(cursor)
    let pointer = nearby ? cursor : nil
    guard moving || nearby else { return false }
    var minX = CGFloat.infinity, minY = CGFloat.infinity
    var maxX = -CGFloat.infinity, maxY = -CGFloat.infinity
    moving = false
    for i in particles.indices {
      let old = particles[i].position
      if particles[i].advance(cursor: pointer, bounds: edge) { moving = true }
      let new = particles[i].position
      if old != new {
        minX = min(minX, old.x, new.x)
        minY = min(minY, old.y, new.y)
        maxX = max(maxX, old.x, new.x)
        maxY = max(maxY, old.y, new.y)
      }
    }
    if minX.isFinite {
      // Include the old position so backing-store redraws erase the trail.
      let damage = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
      setNeedsDisplay(damage.insetBy(dx: -(radius + 1), dy: -(radius + 1)))
    }
    return moving
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let context = NSGraphicsContext.current?.cgContext else { return }
    let diameter = radius * 2
    context.setFillColor(color.cgColor)
    let visibleCenters = dirtyRect.insetBy(dx: -radius, dy: -radius)
    // Filling one compound path makes Quartz resolve intersections for every
    // dot together as particles cluster around the pointer.
    for particle in particles {
      guard visibleCenters.contains(particle.position) else { continue }
      context.fillEllipse(in: CGRect(x: particle.position.x - radius, y: particle.position.y - radius,
        width: diameter, height: diameter))
    }
  }
}
