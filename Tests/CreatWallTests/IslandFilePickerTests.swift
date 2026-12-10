import AppKit
import CoreGraphics
import XCTest
@testable import CreatWall
@testable import AppBundle

@MainActor
final class IslandFilePickerTests: XCTestCase {
  // SwiftPM runs this XCTest in a separate process from the SwiftUI/Swift Testing suite,
  // keeping NSApplication activation-policy changes scoped to this modal test.
  func testFileAndPhotoPickersStayAboveIslandAndRestoreLevelsOnCancel() throws {
    let app = NSApplication.shared
    let policy = app.activationPolicy()
    app.setActivationPolicy(.accessory)
    defer { app.setActivationPolicy(policy) }
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store = Store(directory: directory)
    defer { try? FileManager.default.removeItem(at: directory) }
    let island = IslandPanel(contentRect: NSRect(x: 200, y: 450, width: 450, height: 160),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    island.isReleasedWhenClosed = false
    island.acceptsFocus = true
    island.level = .statusBar
    island.orderFrontRegardless()
    let number = island.windowNumber
    let sidebar = NSPanelHud()
    sidebar.identifier = NSUserInterfaceItemIdentifier("WinMux.workspaceSidebar.picker-test")
    sidebar.setFrame(NSRect(x: 0, y: 0, width: 480, height: 900), display: false)
    sidebar.applyWorkspaceSidebarLayer(stayOnTop: true)
    sidebar.orderFrontRegardless()
    let photoManager = NSPanel(contentRect: NSRect(x: 300, y: 250, width: 420, height: 300),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    photoManager.isReleasedWhenClosed = false
    photoManager.identifier = .init("CreatWall.PhotoManager")
    photoManager.level = .popUpMenu
    photoManager.orderFrontRegardless()
    let dialog = NSPanel(contentRect: NSRect(x: 300, y: 250, width: 500, height: 600),
      styleMask: [.titled, .closable], backing: .buffered, defer: false)
    dialog.isReleasedWhenClosed = false
    dialog.identifier = .init("CreatWall.IslandDialog.todo")
    dialog.level = .statusBar
    dialog.orderFrontRegardless()
    let sidebarLevel = sidebar.level
    defer { dialog.close(); photoManager.close(); sidebar.close(); island.close() }
    for photo in [false, true] {
      for aboveIsland in [true, false] {
      var observed: (pickerLevel: Int, islandLevel: Int, pickerIndex: Int?, islandIndex: Int?, multiple: Bool, directories: Bool, sidebarLevel: Int, sidebarIndex: Int?)?
      let observation = Timer(timeInterval: 0.7, repeats: false) { _ in
        guard let picker = app.modalWindow as? NSOpenPanel else { app.abortModal(); return }
        let route = "photo=\(photo) aboveIsland=\(aboveIsland)"
        XCTAssertEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier, ProcessInfo.processInfo.processIdentifier, route)
        XCTAssertTrue(app.isActive, route)
        XCTAssertTrue(picker.isKeyWindow, route)
        XCTAssertLessThan(dialog.level.rawValue, picker.level.rawValue)
        XCTAssertLessThan(photoManager.level.rawValue, picker.level.rawValue)
        // A live sidebar refresh must not put the overlay back over the picker.
        sidebar.applyWorkspaceSidebarLayer(stayOnTop: true)
        let rows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        let ids = rows.compactMap { $0[kCGWindowNumber as String] as? Int }
        observed = (picker.level.rawValue, island.level.rawValue, ids.firstIndex(of: picker.windowNumber), ids.firstIndex(of: number), picker.allowsMultipleSelection, picker.canChooseDirectories, sidebar.level.rawValue, ids.firstIndex(of: sidebar.windowNumber))
        picker.cancel(nil)
      }
      RunLoop.main.add(observation, forMode: .modalPanel)
      defer { observation.invalidate() }
      if photo { store.choosePhotos(aboveIsland: aboveIsland) }
      else { store.chooseFiles(aboveIsland: aboveIsland) }
      let result = try XCTUnwrap(observed)
      print("picker photo=\(photo) level=\(result.pickerLevel) island=\(result.islandLevel)")
      XCTAssertGreaterThan(result.pickerLevel, result.islandLevel)
      XCTAssertLessThan(try XCTUnwrap(result.pickerIndex), try XCTUnwrap(result.islandIndex))
      XCTAssertGreaterThan(result.pickerLevel, result.sidebarLevel)
      XCTAssertLessThan(try XCTUnwrap(result.pickerIndex), try XCTUnwrap(result.sidebarIndex))
      XCTAssertEqual(dialog.level, .statusBar)
      XCTAssertEqual(photoManager.level, .popUpMenu)
      XCTAssertEqual(sidebar.level, sidebarLevel)
      XCTAssertTrue(result.multiple)
      XCTAssertEqual(result.directories, !photo)
      XCTAssertEqual(island.level, .statusBar)
      XCTAssertTrue(island.isVisible)
      XCTAssertNil(app.modalWindow)
      XCTAssertTrue(store.data.shelf.isEmpty && store.data.photos.isEmpty)
      }
    }
  }
}
