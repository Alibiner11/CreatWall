import Foundation

public enum EmbeddedLocalization {
    public static let preferenceKey = "CreatWall.AppLanguage"

    private static let bundles = Dictionary(uniqueKeysWithValues: Set(Bundle.main.localizations).compactMap { code in
        Bundle.main.url(forResource: code, withExtension: "lproj")
            .flatMap(Bundle.init(url:)).map { (code, $0) }
    })

    static func locale(for selection: String) -> Locale {
        if !selection.isEmpty { return Locale(identifier: selection) }
        return Locale.current
    }

    static var stringsBundle: Bundle {
        let selection = UserDefaults.standard.string(forKey: preferenceKey) ?? ""
        return bundles[selection] ?? Bundle.main
    }

    @MainActor
    public static func refreshInterface() {
        guard TrayMenuModel.shared.isEnabled, config.workspaceSidebar.enabled else { return }
        Task { @MainActor in await updateWorkspaceSidebarModel() }
    }
}

/// The host bundles the sidebar catalog alongside its other native localizations.
/// User-provided project names and window titles are never passed through here.
func WM(_ key: String) -> String {
    EmbeddedLocalization.stringsBundle.localizedString(forKey: key, value: key, table: nil)
}
