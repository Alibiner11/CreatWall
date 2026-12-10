import AppKit
import SwiftUI
import Testing
@testable import CreatWall

@Suite(.serialized) @MainActor
struct RichEditorFormattingTests {
  @Test func colorPickerPresentationReleasesProtectionOnClose() throws {
    let (store, window, _, _, coordinator) = try fixture("Color check", compact: true)
    defer { close(store, window) }
    var presentations: [Bool] = []
    coordinator.owner.onPresentationChange = { presentations.append($0) }
    coordinator.showColors(NSButton())
    #expect(presentations == [true])
    coordinator.releaseColors()
    #expect(presentations == [true, false])
  }

  func fixture(_ text: String, compact: Bool) throws -> (Store, NSWindow, NSTextView, [NSButton], RichEditor.Coordinator) {
    _ = NSApplication.shared
    let store = Store(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    let note = NoteItem(text: text)
    store.data.notes = [note]
    let host = NSHostingView(rootView: RichEditor(note: store.noteBinding(for: note), compact: compact))
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 220),
                          styleMask: .titled, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap { descendants($0) } }
    let views = descendants(host)
    let editor = try #require(views.compactMap { $0 as? NSTextView }.first)
    let buttons = views.compactMap { $0 as? NSButton }
    let coordinator = try #require(editor.delegate as? RichEditor.Coordinator)
    return (store, window, editor, buttons, coordinator)
  }
  func close(_ store: Store, _ window: NSWindow) {
    window.contentView = nil; window.close()
    try? FileManager.default.removeItem(at: store.url.deletingLastPathComponent())
  }

  @Test func openingPlainNoteDoesNotRewriteIt() async throws {
    let (store, window, _, _, _) = try fixture("Keep this plain note", compact: true)
    defer { close(store, window) }
    let original = store.data.notes[0].modified
    try await Task.sleep(for: .milliseconds(10))
    #expect(store.data.notes[0].rtf == nil)
    #expect(store.data.notes[0].modified == original)
  }

  @Test func compactButtonsApplySelectedFormattingAndShowState() throws {
    let (store, window, editor, buttons, _) = try fixture("Alpha Beta", compact: true)
    defer { close(store, window) }
    editor.setSelectedRange(NSRange(location: 0, length: 5))
    for tag in [0, 1, 2] {
      let button = try #require(buttons.first { $0.tag == tag && $0.action == #selector(RichEditor.Coordinator.format(_:)) })
      button.performClick(nil)
      #expect(button.state == .on)
    }
    let saved = try #require(Store(directory: store.url.deletingLastPathComponent()).data.notes.first?.rtf)
    let text = try #require(NSAttributedString(rtf: saved, documentAttributes: nil))
    let font = try #require(text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
    #expect(NSFontManager.shared.traits(of: font).contains([.boldFontMask, .italicFontMask]))
    #expect((text.attribute(.underlineStyle, at: 0, effectiveRange: nil) as? Int ?? 0) != 0)
    #expect(text.string == "Alpha Beta")
    editor.setSelectedRange(NSRange(location: 6, length: 4))
    for tag in [0, 1, 2] {
      #expect(buttons.first { $0.tag == tag && $0.action == #selector(RichEditor.Coordinator.format(_:)) }?.state == .off)
    }
  }

  @Test func caretFormattingAppliesToNextTypedText() throws {
    let (store, window, editor, buttons, _) = try fixture("", compact: true)
    defer { close(store, window) }
    for tag in [0, 1, 2] {
      try #require(buttons.first { $0.tag == tag && $0.action == #selector(RichEditor.Coordinator.format(_:)) }).performClick(nil)
    }
    editor.insertText("Typed", replacementRange: NSRange(location: 0, length: 0))
    let font = try #require(editor.textStorage?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
    #expect(NSFontManager.shared.traits(of: font).contains([.boldFontMask, .italicFontMask]))
    #expect((editor.textStorage?.attribute(.underlineStyle, at: 0, effectiveRange: nil) as? Int ?? 0) != 0)
  }

  @Test func bulletFormattingPreservesSelectedParagraphs() throws {
    let (store, window, editor, buttons, _) = try fixture("Alpha\nBeta", compact: false)
    defer { close(store, window) }
    editor.setSelectedRange(NSRange(location: 0, length: editor.string.utf16.count))
    let bullet = try #require(buttons.first { $0.tag == 3 })
    bullet.performClick(nil)
    #expect(editor.string == "• Alpha\n• Beta")
    #expect(bullet.state == .on)
    bullet.performClick(nil)
    #expect(editor.string == "Alpha\nBeta")
    #expect(bullet.state == .off)
  }

  @Test func formattingPreservesMixedFontSizesAndReportsMixedSelection() throws {
    let (store, window, editor, buttons, _) = try fixture("Small LARGE", compact: false)
    defer { close(store, window) }
    let storage = try #require(editor.textStorage)
    storage.addAttribute(.font, value: NSFont.systemFont(ofSize: 12), range: NSRange(location: 0, length: 6))
    storage.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: 20), range: NSRange(location: 6, length: 5))
    editor.setSelectedRange(NSRange(location: 0, length: storage.length))
    let bold = try #require(buttons.first { $0.tag == 0 && $0.action == #selector(RichEditor.Coordinator.format(_:)) })
    #expect(bold.state == .mixed)
    bold.performClick(nil)
    #expect(bold.state == .on)
    #expect((storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize == 12)
    #expect((storage.attribute(.font, at: 6, effectiveRange: nil) as? NSFont)?.pointSize == 20)
  }

  @Test func chineseFontWithoutItalicFaceUsesPersistentObliqueness() throws {
    let (store, window, editor, buttons, _) = try fixture("中文斜体", compact: true)
    defer { close(store, window) }
    let font = try #require(NSFont(name: "PingFangSC-Regular", size: 14))
    let range = NSRange(location: 0, length: editor.string.utf16.count)
    editor.textStorage?.addAttribute(.font, value: font, range: range)
    editor.setSelectedRange(range)
    let italic = try #require(buttons.first { $0.tag == 1 })
    italic.performClick(nil)
    #expect(italic.state == .on)
    let data = try #require(store.data.notes.first?.rtf)
    let restored = try #require(NSAttributedString(rtf: data, documentAttributes: nil))
    #expect((restored.attribute(.obliqueness, at: 0, effectiveRange: nil) as? NSNumber)?.doubleValue == 0.2)
    #expect((restored.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.familyName == font.familyName)
    italic.performClick(nil)
    #expect(italic.state == .off)
    #expect(editor.textStorage?.attribute(.obliqueness, at: 0, effectiveRange: nil) == nil)
  }

  @Test func highlightColorAndUndoRoundTripThroughSavedRTF() async throws {
    let (store, window, editor, buttons, coordinator) = try fixture("Color and highlight", compact: true)
    defer { close(store, window) }
    editor.setSelectedRange(NSRange(location: 0, length: 5))
    editor.undoManager?.removeAllActions()
    let highlight = try #require(buttons.first { $0.tag == 4 })
    highlight.performClick(nil)
    #expect(highlight.state == .on)
    #expect(editor.textStorage?.attribute(.backgroundColor, at: 0, effectiveRange: nil) is NSColor)
    editor.undoManager?.undo()
    let deadline = Date.now.addingTimeInterval(1)
    while highlight.state != .off && Date.now < deadline { try await Task.sleep(for: .milliseconds(1)) }
    #expect(highlight.state == .off)
    #expect(editor.textStorage?.attribute(.backgroundColor, at: 0, effectiveRange: nil) == nil)
    let undoneRTF = try #require(Store(directory: store.url.deletingLastPathComponent()).data.notes.first?.rtf)
    #expect(NSAttributedString(rtf: undoneRTF, documentAttributes: nil)?.attribute(.backgroundColor, at: 0, effectiveRange: nil) == nil)
    editor.setSelectedRange(NSRange(location: 0, length: 5))
    coordinator.applyColor(.systemBlue)
    let rtf = try #require(Store(directory: store.url.deletingLastPathComponent()).data.notes.first?.rtf)
    let restored = try #require(NSAttributedString(rtf: rtf, documentAttributes: nil))
    let color = try #require((restored.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor)?.usingColorSpace(.deviceRGB))
    #expect(color.blueComponent > color.redComponent)
  }

  @Test func listsContinueAndExitWithoutLosingTextAndBothLayoutsUseColorPicker() throws {
    let (store, window, editor, buttons, coordinator) = try fixture("• Alpha", compact: false)
    defer { close(store, window) }
    #expect(buttons.first { $0.tag == 5 }?.action == #selector(RichEditor.Coordinator.showColors(_:)))
    editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
    #expect(coordinator.textView(editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
    #expect(editor.string == "• Alpha\n• ")
    #expect(coordinator.textView(editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
    #expect(editor.string == "• Alpha\n")
  }
}
