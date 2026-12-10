import SwiftUI

// Dragging is relative to a fixed starting value; clicks select an absolute value.
// Preview feedback stays in memory, with persistence only at gesture completion.
enum SliderScale {
  static func draggedValue(from start: Double, translation: CGFloat, trackWidth: CGFloat,
                           in range: ClosedRange<Double>) -> Double {
    let next = start + Double(translation / max(1, trackWidth - 20)) * (range.upperBound - range.lowerBound)
    return min(range.upperBound, max(range.lowerBound, next))
  }

  static func snap(_ value: Double, in range: ClosedRange<Double>, step: Double) -> Double {
    let clamped = min(range.upperBound, max(range.lowerBound, value))
    let grid = min(range.upperBound, max(range.lowerBound,
      range.lowerBound + ((clamped - range.lowerBound) / step).rounded() * step))
    let closest = abs(clamped - range.upperBound) < abs(clamped - grid) ? range.upperBound : grid
    // Settings use decimal steps; normalize binary rounding before persistence.
    return (closest * 1_000_000).rounded() / 1_000_000
  }
}

struct SettingsSlider: View {
  @Binding var value: Double
  var range: ClosedRange<Double>
  var step: Double
  var label: String
  var showsTicks = true
  var readout: ((Double) -> String)? = nil
  var onPreview: ((Double?) -> Void)? = nil
  var updatesContinuously = false
  @Environment(\.isEnabled) private var enabled
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @GestureState private var dragging = false
  @State private var draft: Double?
  @State private var dragStart: Double?
  @State private var hovered = false
  @FocusState private var focused: Bool

  private var fraction: Double {
    min(1, max(0, ((draft ?? value) - range.lowerBound) / (range.upperBound - range.lowerBound)))
  }
  private var glide: Animation? {
    reduceMotion || dragging ? nil : .interpolatingSpring(stiffness: 700, damping: 50)
  }
  private func commit(_ next: Double) {
    guard enabled else { return }
    let snapped = SliderScale.snap(next, in: range, step: step)
    if value != snapped { value = snapped }
  }
  private func endPreview() {
    dragStart = nil
    draft = nil
    onPreview?(nil)
  }
  var body: some View {
    GeometryReader { geometry in
      let width = geometry.size.width
      let selected = enabled && (focused || dragging)
      let fillWidth = 10 + (width - 20) * fraction + 6
      let position = fraction
      let x = 10 + max(0, width - 20) * position
      let split = readout == nil ? 0.0 : min(1, max(0, (x - (width - 57)) / 6))
      let count = min(25, Int(((range.upperBound - range.lowerBound) / step + 0.000001).rounded(.down)))
      ZStack(alignment: .leading) {
        RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(hovered ? 0.075 : 0.055))
        // The mask exposes a fixed-size fill, preserving its rounded edge at all values.
        RoundedRectangle(cornerRadius: 6).fill(selected ? Style.blue : Color.primary.opacity(0.11))
          .padding(2)
          .mask(alignment: .leading) {
            Rectangle().frame(width: fillWidth)
          }
        if showsTicks && count > 0 && count <= 50 {
          ForEach(0...count, id: \.self) { i in
            let ratio = Double(i) / Double(count)
            let tickX = 10 + (width - 20) * ratio
            if readout == nil || tickX < width - 57 {
              Circle().fill(selected && tickX < fillWidth ? Color.white.opacity(0.35) : Color.primary.opacity(0.18)).frame(width: 2, height: 2)
                .position(x: tickX, y: 12)
            }
          }
        }
        ZStack {
          Capsule().frame(width: 3, height: dragging ? 18 : hovered ? 16 : 14).opacity(1 - split)
          Circle().frame(width: 3, height: 3).offset(y: -9 * split).opacity(split)
          Circle().frame(width: 3, height: 3).offset(y: 9 * split).opacity(split)
        }.foregroundStyle(selected ? Color.white : Color.primary.opacity(enabled ? 0.75 : 0.35))
          .frame(width: 3, height: 20).position(x: x, y: 12)
          .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.65), value: dragging)
      }
      .overlay {
        if let readout {
          let text = Text(readout(SliderScale.snap(draft ?? value, in: range, step: step)))
            .font(.system(size: 10, weight: .medium)).monospacedDigit().padding(.trailing, 9)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
          ZStack {
            text.foregroundStyle(.primary.opacity(0.7))
            if selected {
              text.foregroundStyle(.white).mask(alignment: .leading) {
                Rectangle().frame(width: fillWidth)
              }
            }
          }.allowsHitTesting(false).accessibilityHidden(true)
        }
      }
      .animation(glide, value: fraction)
      .contentShape(RoundedRectangle(cornerRadius: 7))
      .gesture(DragGesture(minimumDistance: 0)
        .updating($dragging) { _, state, _ in if enabled { state = true } }
        .onChanged { event in
          guard enabled else { return }
          focused = true
          if dragStart == nil { dragStart = value }
          let next = SliderScale.draggedValue(from: dragStart!, translation: event.translation.width,
                                             trackWidth: width, in: range)
          draft = next
          if updatesContinuously { commit(next) }
          onPreview?(SliderScale.snap(next, in: range, step: step))
        }
        .onEnded { event in
          guard enabled else { endPreview(); return }
          let next: Double
          let startFraction = ((dragStart ?? value) - range.lowerBound) / (range.upperBound - range.lowerBound)
          let startX = 10 + (width - 20) * startFraction
          if abs(event.translation.width) < 0.5 && abs(event.startLocation.x - startX) > 12 {
            let ratio = min(1, max(0, (event.location.x - 10) / max(1, width - 20)))
            next = range.lowerBound + Double(ratio) * (range.upperBound - range.lowerBound)
          } else {
            next = SliderScale.draggedValue(from: dragStart ?? value, translation: event.translation.width,
                                           trackWidth: width, in: range)
          }
          commit(next)
          endPreview()
        })
    }
    .frame(height: 24)
    .opacity(enabled ? 1 : 0.4)
    .onHover { hovered = $0 }
    .focusable(enabled).focused($focused).focusEffectDisabled()
    .onMoveCommand { move in
      switch move {
      case .left: commit(value - step)
      case .right: commit(value + step)
      case .up: commit(value + step)
      case .down: commit(value - step)
      @unknown default: break
      }
    }
    .onChange(of: dragging) { _, active in
      if !active && dragStart != nil { endPreview() }
    }
    .onDisappear { if dragStart != nil { endPreview() } }
    .environment(\.layoutDirection, .leftToRight)
    .accessibilityRepresentation {
      Slider(value: Binding(get: { SliderScale.snap(draft ?? value, in: range, step: step) }, set: { commit($0) }), in: range, step: step) { Text(label) }
    }
  }
}
