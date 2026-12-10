import AppKit
import Common
import Combine
import MASShortcut
import SwiftUI

public enum WinMuxBooleanPreference: String, CaseIterable, Identifiable {
    case forceTiling = "force-tiling"
    case autoTile = "automatically-tile-new-windows"
    case shake = "enable-shake-to-toggle-tiling"
    case autoHide = "workspace-sidebar.auto-hide"
    case expanded = "workspace-sidebar.always-expanded"
    public var id: Self { self }
}

public enum WinMuxNumberPreference: String, CaseIterable, Identifiable {
    case width = "workspace-sidebar.width"
    case collapsedWidth = "workspace-sidebar.collapsed-width"
    case innerHorizontal = "gaps.inner.horizontal"
    case innerVertical = "gaps.inner.vertical"
    case outerLeft = "gaps.outer.left"
    case outerRight = "gaps.outer.right"
    case outerTop = "gaps.outer.top"
    case outerBottom = "gaps.outer.bottom"
    public var id: Self { self }
    public var range: ClosedRange<Int> {
        switch self {
            case .width: 120...480
            case .collapsedWidth: 28...120
            case .innerHorizontal, .innerVertical: 0...80
            default: 0...120
        }
    }
}

public struct WinMuxHostShortcut: Identifiable {
    public let id: String
    public let title: String
    let command: String
    init(id: String, title: String, command: String) {
        self.id = id
        self.title = title
        self.command = canonicalConfigCommandScript(command) ?? command
    }
}

/// Thin host form adapter. Parsing, binding syntax and activation remain native.
@MainActor
public final class WinMuxHostPreferences: ObservableObject {
    @Published public private(set) var text = ""
    @Published public private(set) var busy = false
    @Published public var error: String?
    @Published private var loaded = defaultConfig
    private let url: URL
    private let reload: (URL) async throws -> Bool
    private var configurationChanges: AnyCancellable?

    public convenience init() {
        self.init(url: preferredEditableConfigUrl(), reload: { try await reloadConfig(forceConfigUrl: $0) })
    }

    init(url: URL, reload: @escaping (URL) async throws -> Bool) {
        self.url = url
        self.reload = reload
        load()
        configurationChanges = ShortcutSettingsModel.shared.$settingsRevision.dropFirst().sink { [weak self] _ in
            // Live controls follow native reloads. Editor text and errors belong
            // to the user's draft and only change on explicit load/validate/save.
            self?.loaded = config
        }
    }

    public func load() {
        do {
            let source = try sourceText()
            text = source
            loaded = try validated(source)
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    private func sourceText() throws -> String {
        try String(contentsOf: FileManager.default.fileExists(atPath: url.path) ? url : defaultConfigUrl, encoding: .utf8)
    }

    public func bool(_ option: WinMuxBooleanPreference) -> Bool {
        switch option {
            case .forceTiling: loaded.forceTiling
            case .autoTile: loaded.forceTiling || loaded.automaticallyTileNewWindows
            case .shake: loaded.enableShakeToToggleTiling
            case .autoHide: loaded.workspaceSidebar.autoHide
            case .expanded: loaded.workspaceSidebar.alwaysExpanded
        }
    }

    public func number(_ option: WinMuxNumberPreference) -> Int {
        func constant(_ value: DynamicConfigValue<Int>) -> Int {
            switch value {
                case .constant(let number): number
                case .perMonitor(_, let fallback): fallback
            }
        }
        switch option {
            case .width: return loaded.workspaceSidebar.width
            case .collapsedWidth: return loaded.workspaceSidebar.collapsedWidth
            case .innerHorizontal: return constant(loaded.gaps.inner.horizontal)
            case .innerVertical: return constant(loaded.gaps.inner.vertical)
            case .outerLeft: return constant(loaded.gaps.outer.left)
            case .outerRight: return constant(loaded.gaps.outer.right)
            case .outerTop: return constant(loaded.gaps.outer.top)
            case .outerBottom: return constant(loaded.gaps.outer.bottom)
        }
    }

    public var orientation: String { loaded.defaultRootContainerOrientation.rawValue }
    public var windowDragLayoutTrigger: String { loaded.windowDragLayoutTrigger.rawValue }

    public func set(_ option: WinMuxBooleanPreference, to value: Bool) async {
        let section: String? = switch option {
            case .autoHide, .expanded: "workspace-sidebar"
            default: nil
        }
        await set(section: section, key: option.rawValue.components(separatedBy: ".").last!, value: value ? "true" : "false")
    }

    public func set(_ option: WinMuxNumberPreference, to value: Int) async {
        guard option.range.contains(value) else { return }
        let parts = option.rawValue.split(separator: ".", maxSplits: 1).map(String.init)
        await set(section: parts[0], key: parts[1], value: String(value))
    }

    public func setOrientation(_ value: String) async {
        guard ["auto", "horizontal", "vertical"].contains(value) else { return }
        await set(section: nil, key: "default-root-container-orientation", value: "'\(value)'")
    }

    public func setWindowDragLayoutTrigger(_ value: String) async {
        guard let trigger = WindowDragLayoutTrigger(rawValue: value) else { return }
        await set(section: nil, key: WindowDragLayoutTrigger.configKey, value: "'\(trigger.rawValue)'")
    }

    private func set(section: String?, key: String, value: String) async {
        do {
            let source = try sourceText()
            _ = await save(updateSettingsScalarConfig(in: source, section: section, key: key, renderedValue: value))
        } catch { self.error = error.localizedDescription }
    }

    public var shortcuts: [WinMuxHostShortcut] {
        let native = buildShortcutSections().flatMap(\.actions).map {
            WinMuxHostShortcut(id: $0.id, title: $0.title, command: $0.canonicalCommand)
        }
        let extra = [
            ("tiles", "Tile Windows", "layout tiling"),
            ("horizontal", "Horizontal Layout", "layout horizontal"),
            ("vertical", "Vertical Layout", "layout vertical"),
            ("balance", "Balance Windows", "balance-sizes"),
            ("grow", "Increase Window Size", "resize smart +50"),
            ("shrink", "Decrease Window Size", "resize smart -50"),
            ("minimize", "Minimize Window", "macos-native-minimize"),
            ("native-fullscreen", "macOS Fullscreen", "macos-native-fullscreen"),
            ("palette", "Search Windows", "palette"),
        ].map { WinMuxHostShortcut(id: $0.0, title: $0.1, command: $0.2) }
        return native + extra
    }

    public func shortcut(_ action: WinMuxHostShortcut) -> MASShortcut? {
        loaded.modes[mainModeId]?.bindings.values.first {
            $0.commands.prettyDescription == action.command
        }.flatMap { masShortcut(from: $0.descriptionWithKeyNotation) }
    }

    public func setShortcut(_ shortcut: MASShortcut?, for action: WinMuxHostShortcut) async {
        do {
            let source = try sourceText()
            let candidate = try validated(source)
            let shortcutNotation = shortcut.flatMap { notation(from: $0) }
            if shortcut != nil, shortcutNotation == nil { throw failure("不支持此快捷键。") }
            if let shortcutNotation,
               let existing = candidate.modes[mainModeId]?.bindings.values.first(where: { $0.descriptionWithKeyNotation == shortcutNotation }),
               existing.commands.prettyDescription != action.command {
                throw failure("此快捷键已分配给其他窗口操作。")
            }
            let assignments = shortcutNotation.map { [$0: action.command] } ?? [:]
            let updated = updateModeBindingConfig(in: source, managedCommands: [action.command], assignments: assignments)
            _ = await save(updated)
        } catch { self.error = error.localizedDescription }
    }

    private func failure(_ message: String) -> NSError {
        NSError(domain: "CreatWall.WindowSettings", code: 1, userInfo: [NSLocalizedDescriptionKey: WM(message)])
    }

    private func validated(_ source: String) throws -> Config {
        let parsed = parseConfig(source, retireDirectionalWindowShortcuts: true)
        guard parsed.errors.isEmpty else { throw failure(parsed.errors.map(\.description).joined(separator: "\n")) }
        let configuration = embeddedConfiguration(parsed.config)
        try WinMuxHostSettings.validateShortcuts(in: configuration)
        return configuration
    }

    public func validate(_ source: String) -> Bool {
        do { _ = try validated(source); error = nil; return true }
        catch { self.error = error.localizedDescription; return false }
    }

    /// Reads only the explicitly selected source. The result is a draft, never an applied config.
    public func importCandidate(from sourceURL: URL, aerospace: Bool) -> String? {
        do {
            let source = try String(contentsOf: sourceURL, encoding: .utf8)
            do {
                let candidate = aerospace ? try migrateAerospaceConfigForWinMux(source) : source
                _ = validate(candidate)
                return candidate
            } catch {
                self.error = error.localizedDescription
                return source
            }
        } catch { self.error = error.localizedDescription; return nil }
    }

    @discardableResult
    public func save(_ source: String) async -> Bool {
        guard !busy else { return false }
        busy = true
        defer { busy = false }
        let previousConfig = config
        let previousURL = configUrl
        let previousMode = activeMode
        var original: Data?
        var wroteFile = false
        do {
            let candidate = try validated(source)
            if candidate.startAtLogin != config.startAtLogin {
                try WinMuxHostSettings.applyStartAtLogin(candidate.startAtLogin)
            }
            original = FileManager.default.fileExists(atPath: url.path) ? try Data(contentsOf: url) : nil
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try source.write(to: url, atomically: true, encoding: .utf8)
            wroteFile = true
            guard try await reload(url) else { throw failure("无法应用窗口设置。") }
            loaded = candidate
            text = source
            error = nil
            return true
        } catch {
            let saveError = error
            if wroteFile {
                config = previousConfig
                configUrl = previousURL
                activeMode = previousMode
                resetHotKeys()
                var rollbackErrors: [String] = []
                do {
                    if let original { try original.write(to: url, options: .atomic) }
                    else { try FileManager.default.removeItem(at: url) }
                } catch { rollbackErrors.append(error.localizedDescription) }
                do {
                    if isWinMuxRuntimeReady, RunSessionGuard.isServerEnabled != nil {
                        try await activateMode(previousMode)
                        WorkspaceSidebarPanel.refreshAll()
                    }
                    syncConfigFileWatcher()
                } catch { rollbackErrors.append(error.localizedDescription) }
                if !rollbackErrors.isEmpty {
                    self.error = ([saveError.localizedDescription] + rollbackErrors).joined(separator: "\n")
                    return false
                }
            }
            self.error = saveError.localizedDescription
            return false
        }
    }
}
