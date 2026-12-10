import AppKit
import SwiftUI
import Testing
@testable import CreatWall

@Suite(.serialized) @MainActor
struct ScrollPageLayoutTests {
  private func scrolls(_ view: NSView) -> [NSScrollView] {
    (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrolls)
  }
  @Test func pageAndNestedDialogViewportsKeepFullWidthAfterSystemStyleChanges() async throws {
    _ = NSApplication.shared
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = Store(directory: root)
    store.data.settings.windowManagementEnabled = false
    store.data.settings.autoCollapse = false
    let suite = "CreatWall.ScrollPages.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let model = AppModel(store: store, weather: Weather(defaults: defaults, automaticallyRefresh: false))
    let host = NSHostingView(rootView: AnyView(EmptyView()))
    let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 1000, height: 745),
      styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = host
    window.orderFront(nil)
    defer { window.close() }
    var covered = 0
    func verify(_ label: String) throws {
      host.layoutSubtreeIfNeeded()
      let views = scrolls(host)
      for scroll in views {
        guard scroll.bounds.width > 0, scroll.bounds.height > 0 else { continue }
        scroll.scrollerStyle = .legacy
        scroll.tile()
        #expect(scroll.scrollerStyle == .overlay, "\(label)")
        #expect(abs(scroll.contentSize.width - scroll.bounds.width) < 0.5, "\(label)")
        #expect(abs(scroll.contentSize.height - scroll.bounds.height) < 0.5, "\(label)")
        covered += 1
      }
      print("SCROLL_PAGE \(label) nativeScrolls=\(views.count)")
    }
    // UNUserNotificationCenter requires an actual app bundle; that page is
    // checked in the signed QA app instead of SwiftPM's unbundled test runner.
    for page in Page.allCases where page != .notifications {
      store.page = page
      host.rootView = AnyView(Workspace(store: store, model: model).appLanguage())
      // Mount the native scroll views before yielding for their overlay policies.
      host.layoutSubtreeIfNeeded()
      try await Task.sleep(for: .milliseconds(120))
      try verify(page.rawValue)
    }
    var task = TaskItem(title: "Scroll form regression")
    task.due = Date()
    let nested: [(String, AnyView, CGSize)] = [
      ("taskEditor", AnyView(TaskEditor(store: store, task: task, isNew: true).environment(\.colorScheme, .light)), CGSize(width: 500, height: 600)),
      ("quickLaunchPicker", AnyView(QuickLaunchPicker(store: store, catalog: model.apps, isPresented: .constant(true))), CGSize(width: 380, height: 400)),
      ("islandShortcutPicker", AnyView(IslandShortcutPicker(store: store, shortcuts: model.shortcuts)), CGSize(width: 380, height: 400)),
      ("islandPhotoManager", AnyView(IslandPhotoManager(store: store, add: {})), CGSize(width: 412, height: 400))
    ]
    for (name, view, size) in nested {
      window.setContentSize(size)
      host.rootView = view
      try await Task.sleep(for: .milliseconds(120))
      try verify(name)
    }
    #expect(covered > Page.allCases.count)
  }
  @Test func scrollPolicyDoesNotRetainDismissedNativeViews() {
    weak var released: NSScrollView?
    autoreleasepool {
      let scroll = NSScrollView()
      scroll.hasVerticalScroller = true
      ScrollChrome.apply(to: scroll)
      released = scroll
    }
    #expect(released == nil)
  }
}
