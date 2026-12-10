import AppKit
import SwiftUI

struct DesktopTypographyColorPicker: View {
  let title: String
  @Binding var selection: DesktopTypographyColor
  @Binding var expanded: Bool
  @State private var sampler: NSColorSampler?

  var body: some View {
    Button { expanded.toggle() } label: {
      HStack(spacing: 8) {
        RoundedRectangle(cornerRadius: 4).fill(Color(nsColor: selection.nsColor))
          .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(.primary.opacity(0.14)) }
          .frame(width: 16, height: 16)
        Text(DesktopTypographyColorFormat.hex.values(for: .init(selection))[0])
          .font(.system(size: 12, design: .monospaced))
        Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
          .foregroundStyle(.secondary)
      }
      .padding(.horizontal, 10)
      .frame(height: 28)
      .background(.gray.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
    }
    .buttonStyle(.plain)
    .accessibilityLabel(title)
    .accessibilityValue(DesktopTypographyColorFormat.hex.values(for: .init(selection))[0])
    .popover(isPresented: $expanded, arrowEdge: .top) {
      DesktopTypographyColorEditor(selection: $selection, sample: sample, dismiss: { expanded = false })
    }
    .onDisappear { sampler = nil }
  }

  private func sample() {
    guard sampler == nil else { return }
    let activeSampler = NSColorSampler()
    sampler = activeSampler
    activeSampler.show { [weak activeSampler] color in
      guard let activeSampler, sampler === activeSampler else { return }
      sampler = nil
      if let color, let rgb = DesktopTypographyColor(color) { selection = rgb }
    }
  }
}

private struct DesktopTypographyColorEditor: View {
  @Binding var selection: DesktopTypographyColor
  let sample: () -> Void
  let dismiss: () -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @FocusState private var focusedChannel: Int?
  @State private var tone: DesktopTypographyPickerTone
  @State private var format = DesktopTypographyColorFormat.hex
  @State private var fields: [String]
  @State private var revealed = false

  init(selection: Binding<DesktopTypographyColor>, sample: @escaping () -> Void, dismiss: @escaping () -> Void) {
    _selection = selection
    self.sample = sample
    self.dismiss = dismiss
    let tone = DesktopTypographyPickerTone(selection.wrappedValue)
    _tone = State(initialValue: tone)
    _fields = State(initialValue: DesktopTypographyColorFormat.hex.values(for: tone))
  }

  private static let presets = ["FFFFFF", "202124", "EF5350", "F59E42", "F5CD57", "53AD75", "478BED", "A477E3"]
  private static let spectrum = (0...6).map { Color(hue: Double($0) / 6, saturation: 1, brightness: 1) }

  var body: some View {
    VStack(spacing: 12) {
      plane
      HStack(spacing: 8) {
        control(symbol: "eyedropper", label: L("屏幕取色"), action: sample)
          .accessibilityIdentifier("desktopTypography.color.sample")
        hueTrack
      }
      HStack(spacing: 8) {
        ForEach(format.channels.indices, id: \.self) { index in
          VStack(spacing: 5) {
            TextField(format.channels[index], text: input(at: index))
              .textFieldStyle(.plain)
              .font(.system(size: 12, design: .monospaced))
              .multilineTextAlignment(.center)
              .disableAutocorrection(true)
              .padding(.horizontal, 4)
              .frame(height: 28)
              .background(.gray.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
              .focused($focusedChannel, equals: index)
              .onSubmit { focusedChannel = nil }
              .submitScope()
              .accessibilityIdentifier("desktopTypography.color.value.\(index)")
            Text(format.channels[index]).font(.system(size: 10))
              .foregroundStyle(.secondary).accessibilityHidden(true)
          }
        }
        control(symbol: "chevron.up.chevron.down", label: L("切换颜色格式")) {
          focusedChannel = nil
          format = format.next
          fields = format.values(for: tone)
        }
        .accessibilityValue(format.rawValue)
        .accessibilityIdentifier("desktopTypography.color.format")
        .padding(.bottom, 15)
      }
      .environment(\.layoutDirection, .leftToRight)
      HStack(spacing: 8) {
        ForEach(Self.presets, id: \.self) { hex in
          if let preset = DesktopTypographyColorFormat.hex.parse([hex]) {
            Button { select(preset) } label: {
              Circle().fill(Color(nsColor: preset.color.nsColor))
                .overlay { Circle().strokeBorder(.primary.opacity(0.15)) }
                .frame(width: 18, height: 18)
                .padding(2)
                .overlay {
                  if DesktopTypographyColorFormat.hex.values(for: tone)[0] == "#" + hex {
                    Circle().strokeBorder(.primary.opacity(0.6))
                  }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("#" + hex)
          }
        }
      }
    }
    .padding(12)
    .frame(width: 256)
    .onAppear {
      withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { revealed = true }
    }
    .onChange(of: focusedChannel) { _, _ in fields = format.values(for: tone) }
    .onChange(of: selection) { _, color in
      if tone.color != color {
        tone = DesktopTypographyPickerTone(color, preservingHue: tone.hue)
        fields = format.values(for: tone)
      }
    }
    .onExitCommand(perform: dismiss)
  }

  private var plane: some View {
    GeometryReader { geometry in
      let size = geometry.size
      let hue = Color(hue: tone.hue, saturation: 1, brightness: 1)
      RoundedRectangle(cornerRadius: 8)
        .fill(LinearGradient(colors: [.white, hue], startPoint: .leading, endPoint: .trailing))
        .overlay {
          RoundedRectangle(cornerRadius: 8)
            .fill(LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom))
        }
        .overlay {
          RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: selection.nsColor))
            .opacity(revealed ? 0 : 1).allowsHitTesting(false)
        }
        .overlay {
          grip(size: 14)
            .position(x: 7 + (size.width - 14) * tone.saturation, y: 7 + (size.height - 14) * (1 - tone.brightness))
            .opacity(revealed ? 1 : 0).allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
          var next = tone
          next.saturation = fraction(drag.location.x - 7, across: size.width - 14)
          next.brightness = 1 - fraction(drag.location.y - 7, across: size.height - 14)
          select(next)
        })
    }
    .frame(height: 128)
    .environment(\.layoutDirection, .leftToRight)
    .accessibilityRepresentation {
      VStack {
        Slider(value: channel(\.saturation), in: 0...1, step: 0.01) { Text(L("饱和度")) }
        Slider(value: channel(\.brightness), in: 0...1, step: 0.01) { Text(L("亮度")) }
      }
    }
  }

  private var hueTrack: some View {
    GeometryReader { geometry in
      let width = geometry.size.width
      Capsule()
        .fill(LinearGradient(colors: Self.spectrum, startPoint: .leading, endPoint: .trailing))
        .frame(height: 10)
        .frame(height: 28)
        .overlay {
          grip(size: 14, color: Color(hue: tone.hue, saturation: 1, brightness: 1))
            .position(x: 7 + (width - 14) * tone.hue, y: 14)
            .allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
          var next = tone
          next.hue = fraction(drag.location.x - 7, across: width - 14)
          select(next)
        })
    }
    .frame(height: 28)
    .environment(\.layoutDirection, .leftToRight)
    .accessibilityRepresentation {
      Slider(value: channel(\.hue), in: 0...1, step: 1.0 / 360) { Text(L("色相")) }
    }
  }

  private func grip(size: CGFloat, color: Color? = nil) -> some View {
    Circle().fill(color ?? Color(nsColor: selection.nsColor))
      .overlay { Circle().strokeBorder(.white, lineWidth: 2) }
      .shadow(color: .black.opacity(0.5), radius: 2)
      .frame(width: size, height: size)
  }

  private func control(symbol: String, label: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: symbol).font(.system(size: 12, weight: .medium))
        .frame(width: 28, height: 28)
        .background(.gray.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }
    .buttonStyle(.plain)
    .accessibilityLabel(label)
    .help(label)
  }

  private func channel(_ keyPath: WritableKeyPath<DesktopTypographyPickerTone, Double>) -> Binding<Double> {
    Binding(get: { tone[keyPath: keyPath] }, set: { value in
      var next = tone
      next[keyPath: keyPath] = value
      select(next)
    })
  }

  private func select(_ next: DesktopTypographyPickerTone) {
    focusedChannel = nil
    tone = next
    selection = next.color
    fields = format.values(for: next)
  }

  private func input(at index: Int) -> Binding<String> {
    Binding(get: { fields.indices.contains(index) ? fields[index] : "" }, set: { value in
      guard fields.indices.contains(index) else { return }
      fields[index] = value
      guard var next = format.parse(fields) else { return }
      if format != .hsl && next.saturation == 0 { next.hue = tone.hue }
      tone = next
      selection = next.color
    })
  }

  private func fraction(_ position: CGFloat, across extent: CGFloat) -> Double {
    max(0, min(1, position / max(1, extent)))
  }
}

struct DesktopTypographyPickerTone {
  var hue: Double
  var saturation: Double
  var brightness: Double

  init(hue: Double, saturation: Double, brightness: Double) {
    self.hue = hue
    self.saturation = saturation
    self.brightness = brightness
  }

  init(_ color: DesktopTypographyColor, preservingHue: Double = 0) {
    let rgb = color.nsColor
    self.init(hue: rgb.saturationComponent == 0 ? preservingHue : rgb.hueComponent,
      saturation: rgb.saturationComponent, brightness: rgb.brightnessComponent)
  }

  var color: DesktopTypographyColor {
    let h = (hue * 6).truncatingRemainder(dividingBy: 6)
    func component(_ offset: Double) -> Double {
      let k = (offset + h).truncatingRemainder(dividingBy: 6)
      return brightness * (1 - saturation * max(0, min(k, 4 - k, 1)))
    }
    return .init(red: component(5), green: component(3), blue: component(1))
  }
}

enum DesktopTypographyColorFormat: String, CaseIterable {
  case hex = "HEX", rgb = "RGB", hsl = "HSL"

  var channels: [String] {
    switch self {
    case .hex: return ["HEX"]
    case .rgb: return ["R", "G", "B"]
    case .hsl: return ["H", "S", "L"]
    }
  }

  var next: Self {
    switch self {
    case .hex: return .rgb
    case .rgb: return .hsl
    case .hsl: return .hex
    }
  }

  func values(for tone: DesktopTypographyPickerTone) -> [String] {
    let color = tone.color
    let rgb = [color.red, color.green, color.blue].map { Int(($0 * 255).rounded()) }
    switch self {
    case .hex: return [String(format: "#%02X%02X%02X", rgb[0], rgb[1], rgb[2])]
    case .rgb: return rgb.map { String($0) }
    case .hsl:
      let lightness = tone.brightness * (1 - tone.saturation / 2)
      let denominator = min(lightness, 1 - lightness)
      let saturation = denominator > 0 ? (tone.brightness - lightness) / denominator : 0
      return [tone.hue * 360, saturation * 100, lightness * 100].map { String(Int($0.rounded())) }
    }
  }

  func parse(_ fields: [String]) -> DesktopTypographyPickerTone? {
    guard fields.count == channels.count else { return nil }
    let values = fields.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    switch self {
    case .hex:
      let hex = values[0].hasPrefix("#") ? String(values[0].dropFirst()) : values[0]
      guard [3, 6].contains(hex.count), hex.utf8.allSatisfy({
        (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
      }) else { return nil }
      let expanded = hex.count == 3 ? hex.map { String(repeating: $0, count: 2) }.joined() : hex
      guard let number = UInt32(expanded, radix: 16) else { return nil }
      return .init(.init(red: Double(number >> 16) / 255, green: Double(number >> 8 & 255) / 255,
        blue: Double(number & 255) / 255))
    case .rgb, .hsl:
      let numbers = values.compactMap { Double($0) }
      let limits: [Double] = self == .rgb ? [255, 255, 255] : [360, 100, 100]
      guard numbers.count == 3, zip(numbers, limits).allSatisfy({ (0...$1).contains($0) }) else { return nil }
      let channels = zip(numbers, limits).map(/)
      if self == .rgb { return .init(.init(red: channels[0], green: channels[1], blue: channels[2])) }
      let lightness = channels[2]
      let brightness = lightness + channels[1] * min(lightness, 1 - lightness)
      return .init(hue: channels[0], saturation: brightness > 0 ? 2 * (1 - lightness / brightness) : 0,
        brightness: brightness)
    }
  }
}
