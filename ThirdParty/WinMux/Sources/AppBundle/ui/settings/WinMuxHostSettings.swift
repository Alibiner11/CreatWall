import AppKit
import MASShortcut

/// Host services reused by the embedded engine; no standalone login-agent cleanup.
@MainActor
public enum WinMuxHostSettings {
    public static var setStartAtLogin: ((Bool) throws -> Void)?
    public static var shortcutConflict: ((MASShortcut) -> String?)?
    public static var recordingChanged: ((Bool) -> Void)?
    private static var recordings: Set<UUID> = []
    static var isRecording: Bool { !recordings.isEmpty }

    public static func applyStartAtLogin(_ enabled: Bool) throws {
        guard let setStartAtLogin else {
            throw NSError(domain: "CreatWall.Login", code: 1,
                          userInfo: [NSLocalizedDescriptionKey:
                            "Launch at login is managed by the host application's settings."])
        }
        try setStartAtLogin(enabled)
    }

    public static func hasNativeBinding(_ shortcut: MASShortcut) -> Bool {
        config.modes.values.contains { mode in
            mode.bindings.values.contains { binding in
                masShortcut(from: binding.descriptionWithKeyNotation)?.isEqual(shortcut) == true
            }
        }
    }

    static func validateShortcuts(in candidate: Config) throws {
        for mode in candidate.modes.values {
            for binding in mode.bindings.values {
                if let shortcut = masShortcut(from: binding.descriptionWithKeyNotation),
                   let conflict = shortcutConflict?(shortcut) {
                    throw NSError(domain: "CreatWall.Shortcut", code: 1,
                                  userInfo: [NSLocalizedDescriptionKey: conflict])
                }
            }
        }
    }

    static func setRecording(_ recording: Bool, id: UUID) {
        let wasRecording = !recordings.isEmpty
        if recording { recordings.insert(id) } else { recordings.remove(id) }
        let isRecording = !recordings.isEmpty
        guard wasRecording != isRecording else { return }
        setHotkeysSuspended(isRecording)
        recordingChanged?(isRecording)
    }
}
