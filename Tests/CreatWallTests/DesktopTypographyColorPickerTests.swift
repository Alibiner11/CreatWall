import Testing
@testable import CreatWall

struct DesktopTypographyColorPickerTests {
  @Test func colorFormatsDescribeTheSameColor() throws {
    let tone = try #require(DesktopTypographyColorFormat.hex.parse(["#E66AA4"]))
    #expect(DesktopTypographyColorFormat.rgb.values(for: tone) == ["230", "106", "164"])
    #expect(DesktopTypographyColorFormat.hsl.values(for: tone) == ["332", "71", "66"])
    let teal = try #require(DesktopTypographyColorFormat.hsl.parse(["180", "100", "25"]))
    #expect(DesktopTypographyColorFormat.hex.values(for: teal) == ["#008080"])
    #expect(DesktopTypographyColorFormat.hex.next.next.next == .hex)
  }

  @Test func partialAndOutOfRangeInputNeverReplacesTheCurrentColor() throws {
    let shorthand = try #require(DesktopTypographyColorFormat.hex.parse([" #0F8 "]))
    #expect(DesktopTypographyColorFormat.hex.values(for: shorthand) == ["#00FF88"])
    for invalid in ["", "#E66A", "#+FF", "#12345G"] {
      #expect(DesktopTypographyColorFormat.hex.parse([invalid]) == nil)
    }
    #expect(DesktopTypographyColorFormat.rgb.parse(["255", "", "0"]) == nil)
    #expect(DesktopTypographyColorFormat.rgb.parse(["256", "0", "0"]) == nil)
    #expect(DesktopTypographyColorFormat.hsl.parse(["nan", "100", "50"]) == nil)
    #expect(DesktopTypographyColorFormat.hsl.parse(["360", "100", "50"])?.color == .init(red: 1, green: 0, blue: 0))
  }

  @Test func hueSurvivesChoosingAChromaticallyNeutralPoint() {
    var tone = DesktopTypographyPickerTone(.white, preservingHue: 0.5)
    tone.saturation = 1
    #expect(tone.color == .init(red: 0, green: 1, blue: 1))
    tone.brightness = 0
    #expect(tone.color == .init(red: 0, green: 0, blue: 0))
    #expect(tone.hue == 0.5 && tone.saturation == 1)
  }
}
