import AppKit
import Testing
@testable import CreatWall

@Test @MainActor func workspaceOnlyOffersAutomaticPresentationBeforeItsFirstSave() throws {
  let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: directory) }

  let first = Store(directory: directory)
  #expect(first.isFirstLaunch)
  first.save()
  let existing = Store(directory: directory)
  #expect(existing.data.settings.showAtLaunch)
  #expect(!existing.isFirstLaunch)

  try Data("unreadable workspace".utf8).write(to: existing.url)
  let damaged = Store(directory: directory)
  #expect(!damaged.isFirstLaunch)
  #expect(damaged.error != nil)
}

@Test @MainActor func reopeningFromMacOSLeavesTheWorkbenchClosed() {
  let delegate = AppDelegate()
  #expect(!delegate.applicationShouldHandleReopen(NSApplication.shared, hasVisibleWindows: false))
  #expect(delegate.window == nil)
}

@Test @MainActor func standaloneNotesCreateTasksWithoutChangingTheWorkbenchPage() throws {
  let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: directory) }
  let store = Store(directory: directory)
  store.addNote(text: "From the island")
  let noteID = try #require(store.selectedNote)
  store.noteToTask(noteID, showTasksInWorkbench: false)
  #expect(store.data.tasks.first?.title == "From the island")
  #expect(store.page == .home)
}
