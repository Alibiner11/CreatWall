import AppKit
import Testing

@testable import CreatWall

@Test @MainActor func shelfOpenResolvesFilesAndFoldersAndRetainsShelfEntries() throws {
  let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: directory) }
  let store = Store(directory: directory)
  let file = directory.appendingPathComponent("read.txt")
  try "Open regression".write(to: file, atomically: true, encoding: .utf8)
  let folder = directory.appendingPathComponent("folder", isDirectory: true)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  store.addFiles([file, folder])
  let pane = FilesPane(store: store, compact: true)
  var opened: [URL] = []
  for item in store.data.shelf {
    #expect(pane.openFile(item) { opened.append($0); return true })
  }
  #expect(opened.map { $0.resolvingSymlinksInPath().path } == [file, folder].map { $0.resolvingSymlinksInPath().path })
  #expect(store.data.shelf.count == 2)
  var broken = store.data.shelf[0]
  broken.bookmark = Data()
  #expect(!pane.openFile(broken) { opened.append($0); return true })
  #expect(opened.count == 2)
}

@Test @MainActor func islandFilePreviewUsesAnIndependentWindowAndReleasesOnClose() throws {
  let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: directory) }
  let store = Store(directory: directory)
  let file = directory.appendingPathComponent("preview.txt")
  try "File preview regression".write(to: file, atomically: true, encoding: .utf8)
  store.addFiles([file])
  let item = try #require(store.data.shelf.first)
  let controller = ShelfPreviewWindow()
  defer { controller.close() }
  var closeCount = 0
  controller.show(item: item, store: store, screen: NSScreen.main) { closeCount += 1 }
  let window = try #require(controller.window)
  #expect(window.sheetParent == nil)
  #expect(window.parent == nil)
  #expect(window.identifier?.rawValue == "CreatWall.FilePreview")
  #expect(window.contentView != nil)
  window.performClose(nil)
  #expect(controller.window == nil)
  #expect(window.contentView == nil)
  #expect(closeCount == 1)
  controller.close()
  #expect(closeCount == 1)
}

@Test func shelfNamesFitOneLineWithThreeLiteralDots() {
  let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12, weight: .medium)]
  for width: CGFloat in [90, 112, 160] {
    for name in ["ui-island-files-20261123", "这是一个非常长的文件暂存名称用于检查单行显示.pdf", "👨‍👩‍👧‍👦📁家庭相册备份文件夹20261123", "WWWWWWWWWWWWWWWWWWWWWWWW"] {
      let result = FilesPane.displayName(name, width: width)
      #expect(!result.contains("…"))
      if (name as NSString).size(withAttributes: attributes).width > width {
        #expect(result.hasSuffix("..."))
        #expect(name.hasPrefix(String(result.dropLast(3))))
      } else {
        #expect(result == name)
      }
      #expect((result as NSString).size(withAttributes: attributes).width <= width)
    }
  }
  #expect(FilesPane.displayName("图片", width: 90) == "图片")
  #expect(FilesPane.displayName("a\nb\tc", width: 90) == "a b c")
  #expect(FilesPane.displayName("", width: 90).isEmpty)
  #expect(FilesPane.displayName("long name", width: 1).isEmpty)
}
