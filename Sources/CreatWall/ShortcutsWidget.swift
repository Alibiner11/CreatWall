import SwiftUI

struct ShortcutsWidget: View {
  @ObservedObject var store: Store
  @ObservedObject var shortcuts: Shortcuts
  var onRun: (String) -> Void
  var onAdd: () -> Void

  var body: some View {
    VStack(spacing: 6) {
      ForEach(Array(store.data.pinnedShortcuts.prefix(2)), id: \.self) { name in
        Button { onRun(name) } label: {
          pill(name, symbol: "bolt.fill")
        }.help(name).accessibilityLabel(name).disabled(shortcuts.running != nil)
          .contextMenu {
            Button(L("移除"), systemImage: "minus.circle") {
              store.setPinnedShortcuts(store.data.pinnedShortcuts.filter { $0 != name })
            }
            Button(L("快捷指令"), systemImage: "slider.horizontal.3", action: onAdd)
          }
      }
      Button(action: onAdd) { pill(L("添加"), symbol: "plus") }
        .accessibilityLabel(L("添加快捷指令")).accessibilityIdentifier("shortcuts.add")
    }.buttonStyle(ShortcutWidgetStyle()).padding(IslandWidgetMetrics.inset).frame(width: 138, height: 112)
      .onAppear {
        store.initializeShortcutDefaults(from: shortcuts.names)
        if store.data.settings.shortcutDefaultsInitialized != true && shortcuts.names.isEmpty && !shortcuts.busy {
          shortcuts.list()
        }
      }
      .onReceive(shortcuts.$names) { store.initializeShortcutDefaults(from: $0) }
  }

  private func pill(_ title: String, symbol: String) -> some View {
    HStack(spacing: 6) {
      Image(systemName: symbol).font(.system(size: 9, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
        .accessibilityHidden(true)
      Text(title).font(.system(size: 10, weight: .semibold)).lineLimit(1).foregroundStyle(.white)
    }.padding(.horizontal, 10).frame(width: 122, height: 28)
      .background(.white.opacity(0.055), in: Capsule())
  }
}
