import AppKit
import Combine
import SwiftUI
import Testing
@testable import CreatWall

@Suite(.serialized) @MainActor
struct IslandInteractionTests {
  func fixture() throws -> (IslandController, Store, UserDefaults, String) {
    _ = NSApplication.shared
    let store = Store(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    store.data.settings.widgets = [.notes]
    store.data.settings.hoverExpand = true
    store.data.settings.hoverDelay = 0.04
    store.data.settings.autoCollapse = true
    store.data.notes = [NoteItem(text: "Saved note")]
    let suite = "CreatWall.IslandInteraction.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    let model = AppModel(store: store, weather: Weather(defaults: defaults, automaticallyRefresh: false))
    let screen = try #require(NSScreen.screens.first)
    return (IslandController(model: model, screen: screen, present: false), store, defaults, suite)
  }
  func dispose(_ controller: IslandController, _ store: Store, _ defaults: UserDefaults, _ suite: String) {
    controller.close()
    defaults.removePersistentDomain(forName: suite)
    try? FileManager.default.removeItem(at: store.url.deletingLastPathComponent())
  }
  @Test func trackedMenuFreezesHoverPublicationsAcrossIslandBoundary() throws {
    let (controller, store, defaults, suite) = try fixture()
    defer { dispose(controller, store, defaults, suite) }
    controller.expand()
    controller.enter(true)
    let menu = NSMenu()
    NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: menu)
    #expect(controller.protecting)
    var publications = 0
    let observation = controller.objectWillChange.sink { publications += 1 }
    defer { observation.cancel() }
    for _ in 0..<4 { controller.enter(false); controller.enter(true) }
    #expect(publications == 0)
    #expect(controller.hovered)
    #expect(controller.mode == .expanded)
    NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: menu)
    controller.enter(false)
    #expect(!controller.hovered)
  }
  @Test func nestedNativeMenusKeepTheirHostProtectedAfterPointerExit() throws {
    let (controller, store, defaults, suite) = try fixture()
    defer { dispose(controller, store, defaults, suite) }
    controller.expand()
    controller.enter(true)
    let root = NSMenu(), child = NSMenu(), unrelated = NSMenu()
    let center = NotificationCenter.default
    center.post(name: NSMenu.didBeginTrackingNotification, object: root)
    #expect(controller.protecting)
    controller.enter(false)
    center.post(name: NSMenu.didBeginTrackingNotification, object: child)
    center.post(name: NSMenu.didEndTrackingNotification, object: root)
    #expect(controller.protecting)
    center.post(name: NSMenu.didEndTrackingNotification, object: unrelated)
    #expect(controller.protecting)
    controller.collapse()
    #expect(controller.mode == .expanded)
    center.post(name: NSMenu.didEndTrackingNotification, object: child)
    #expect(!controller.protecting)
    controller.collapse()
    #expect(controller.mode == .compact)
  }
  @Test func menuFromProtectedPopoverKeepsHostAliveWhenPopoverReleasesFocus() throws {
    let (controller, store, defaults, suite) = try fixture()
    defer { dispose(controller, store, defaults, suite) }
    controller.expand()
    controller.protect(true, expandedContent: true)
    let menu = NSMenu()
    NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: menu)
    controller.protect(false, expandedContent: true)
    #expect(controller.protecting)
    controller.collapse()
    #expect(controller.mode == .expanded)
    NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: menu)
    #expect(!controller.protecting)
  }
  @Test func editorResizesAndEscapeClosesEditingBeforeCollapsing() throws {
    let (controller, store, defaults, suite) = try fixture()
    defer { dispose(controller, store, defaults, suite) }
    controller.expand()
    let normal = controller.contentHeight
    controller.arrangingWidgets = true
    #expect(controller.protecting)
    #expect(controller.contentHeight == normal + IslandWidgetEditorLayout.controlsHeight)
    let escape = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
      windowNumber: controller.panel.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
    #expect(controller.handleKeyDown(escape) == nil)
    #expect(!controller.arrangingWidgets)
    #expect(controller.mode == .expanded)
    #expect(controller.contentHeight == normal)
    controller.showingPhotos = true
    #expect(controller.protecting)
    controller.dismissActivitiesForExternalInteraction()
    #expect(!controller.showingPhotos)
    #expect(!controller.protecting)
  }
  @Test func finishingProtectedInteractionAfterMouseExitResumesCollapse() async throws {
    let (controller, store, defaults, suite) = try fixture()
    defer { dispose(controller, store, defaults, suite) }
    controller.expand()
    controller.enter(true)
    controller.protect(true, expandedContent: true)
    controller.enter(false)
    try await Task.sleep(for: .milliseconds(850))
    #expect(controller.mode == .expanded)
    controller.protect(false, expandedContent: true)
    try await Task.sleep(for: .milliseconds(850))
    #expect(controller.mode == .compact)
  }
  @Test func cancelledHoverDoesNotExpandAndManualCollapseOverridesPin() async throws {
    let (controller, store, defaults, suite) = try fixture()
    defer { dispose(controller, store, defaults, suite) }
    controller.enter(true)
    controller.enter(false)
    try await Task.sleep(for: .milliseconds(120))
    #expect(controller.mode == .compact)
    controller.expand()
    controller.pinned = true
    controller.collapse(manual: true)
    #expect(controller.mode == .compact && !controller.pinned)
    controller.close()
    controller.enter(true)
    controller.expand()
    try await Task.sleep(for: .milliseconds(120))
    #expect(controller.mode == .compact)
  }
  @Test func duplicateHoverEntryDoesNotRestartTheOpeningDelay() async throws {
    let (controller, store, defaults, suite) = try fixture()
    defer { dispose(controller, store, defaults, suite) }
    controller.enter(true)
    try await Task.sleep(for: .milliseconds(25))
    controller.enter(true)
    try await Task.sleep(for: .milliseconds(25))
    #expect(controller.mode == .expanded)
  }
  @Test func interruptedAnimationsSettleOnTheLatestCompactFrame() async throws {
    let (controller, store, defaults, suite) = try fixture()
    defer { dispose(controller, store, defaults, suite) }
    for _ in 0..<3 {
      controller.expand()
      try await Task.sleep(for: .milliseconds(60))
      controller.collapse(manual: true)
      try await Task.sleep(for: .milliseconds(60))
    }
    try await Task.sleep(for: .milliseconds(600))
    #expect(controller.mode == .compact)
    #expect(abs(controller.panel.frame.width - IslandGeometry(screen: controller.screen).compactWidth) < 0.1)
  }
  @Test func endingNoteEditingCommitsMarkedInput() throws {
    let (controller, store, defaults, suite) = try fixture()
    defer { dispose(controller, store, defaults, suite) }
    let note = store.data.notes[0]
    let owner = RichEditor(note: store.noteBinding(for: note), compact: true)
    let coordinator = RichEditor.Coordinator(owner)
    let editor = NSTextView()
    coordinator.editor = editor
    editor.setMarkedText("中文草稿", selectedRange: NSRange(location: 4, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
    #expect(editor.hasMarkedText())
    coordinator.finishEditing(nil)
    #expect(!editor.hasMarkedText())
    #expect(store.data.notes[0].text == "中文草稿")
    #expect(store.data.notes[0].rtf != nil)
  }
  @Test func mouseExitEndsNoteEditingAndPreservesText() async throws {
    let (controller, store, defaults, suite) = try fixture()
    defer { dispose(controller, store, defaults, suite) }
    controller.expand()
    controller.panel.contentView?.layoutSubtreeIfNeeded()
    try await Task.sleep(for: .milliseconds(100))
    func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    let surface = try #require(controller.panel.contentView)
    let editor = try #require(descendants(surface).compactMap { $0 as? NSTextView }.first)
    let coordinator = try #require(editor.delegate as? RichEditor.Coordinator)
    coordinator.focusEditor()
    editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
    editor.insertText(" 中文草稿", replacementRange: editor.selectedRange())
    try await Task.sleep(for: .milliseconds(80))
    controller.enter(true)
    controller.enter(false)
    try await Task.sleep(for: .milliseconds(850))
    #expect(controller.mode == .compact)
    #expect(store.data.notes[0].text.contains("中文草稿"))
    #expect(controller.panel.firstResponder !== editor)
  }
  @Test func escapeClosesStatusPopoverBeforeIslandAndReachesProtectedEditors() throws {
    let (controller, store, defaults, suite) = try fixture()
    defer { dispose(controller, store, defaults, suite) }
    controller.expand()
    controller.protect(true, expandedContent: true)
    let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: controller.panel.windowNumber,
      context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
    #expect(controller.handleKeyDown(event) === event)
    #expect(controller.mode == .expanded)
    controller.protect(false, expandedContent: true)
    controller.showingActivities = true
    #expect(controller.handleKeyDown(event) == nil)
    #expect(!controller.showingActivities && controller.mode == .expanded)
    #expect(controller.handleKeyDown(event) == nil)
  }

  @Test func externalInteractionDismissesStatusWhilePreservingPinnedIsland() throws {
    let (controller, store, defaults, suite) = try fixture()
    defer { dispose(controller, store, defaults, suite) }
    controller.expand()
    controller.pinned = true
    controller.showingActivities = true
    controller.dismissActivitiesForExternalInteraction()
    #expect(!controller.showingActivities)
    #expect(controller.mode == .expanded && controller.pinned)
    controller.dismissActivitiesForExternalInteraction()
    #expect(controller.mode == .expanded)
  }

}
