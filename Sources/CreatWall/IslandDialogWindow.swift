import AppKit
import SwiftUI

// Large sheets can make AppKit move a top-edge panel to fit both windows.
// Island dialogs therefore have no parent/sheet relationship with the island.
@MainActor final class IslandDialogWindow: NSObject, ObservableObject, NSWindowDelegate {
  private(set) var window: NSWindow?
  private var onClose: (() -> Void)?
  func show<Content: View>(title: String, id: String, size: CGSize,
                          onClose: @escaping () -> Void, @ViewBuilder content: (@escaping () -> Void) -> Content) {
    close()
    let screen = NSApp.keyWindow?.screen ?? NSScreen.main
    let available = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1000, height: 800)
    let window = NSWindow(contentRect: CGRect(origin: .zero,
      size: CGSize(width: size.width, height: min(size.height, available.height - 60))),
      styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.identifier = .init("CreatWall.IslandDialog." + id)
    window.title = title
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    window.appearance = NSAppearance(named: .aqua)
    window.level = .statusBar
    window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
    window.delegate = self
    window.contentView = NSHostingView(rootView: content { [weak self] in self?.close() }
      .foregroundStyle(Color.primary).environment(\.colorScheme, .light).appLanguage()
      .buttonStyle(PillButtonStyle()))
    window.setFrameOrigin(CGPoint(x: available.midX - window.frame.width / 2,
                                  y: available.midY - window.frame.height / 2))
    self.window = window
    self.onClose = onClose
    window.makeKeyAndOrderFront(nil)
  }
  func close() { window?.close() }
  func windowWillClose(_ notification: Notification) {
    window?.contentView = nil
    window = nil
    let callback = onClose
    onClose = nil
    callback?()
  }
}

struct IslandFolderEditor: View {
  @ObservedObject var store: Store
  let close: () -> Void
  @State private var name = ""
  @FocusState private var focused: Bool
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text(L("新建文件夹")).font(.headline)
      TextField(L("名称"), text: $name).textFieldStyle(SoftFieldStyle()).focused($focused)
      HStack {
        Button(L("取消"), action: close).keyboardShortcut(.cancelAction)
        Spacer()
        Button(L("创建")) {
          store.data.folders.append(AppFolder(name: name.trimmingCharacters(in: .whitespacesAndNewlines), apps: []))
          close()
        }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          .buttonStyle(PillButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
      }
    }.padding(20).onAppear { focused = true }
  }
}
