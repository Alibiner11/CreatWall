import AppKit
import Common

struct EmbeddedWindowFrame: Codable, Equatable {
    let pid: Int32
    let windowID: UInt32
    let bundleID: String?
    let launchDate: Date?
    let x: Double
    let y: Double
    let width: Double
    let height: Double
    var key: String { "\(pid):\(windowID)" }
}

/// The first frame is persisted before its first mutation. Failed persistence
/// prevents that mutation; failed recovery retains the entry for another attempt.
final class EmbeddedRestorationJournal: @unchecked Sendable {
    static let shared = EmbeddedRestorationJournal()
    private let lock = NSLock()
    private var url: URL?
    private var frames: [String: EmbeddedWindowFrame] = [:]

    func open(at url: URL) throws {
        lock.lock(); defer { lock.unlock() }
        self.url = nil
        let loaded = FileManager.default.fileExists(atPath: url.path)
            ? try JSONDecoder().decode([String: EmbeddedWindowFrame].self, from: Data(contentsOf: url)) : [:]
        self.url = url
        self.frames = loaded
    }
    func close() {
        lock.lock(); defer { lock.unlock() }
        url = nil
        frames = [:]
    }
    func snapshot() -> [EmbeddedWindowFrame] {
        lock.lock(); defer { lock.unlock() }
        return Array(frames.values)
    }
    func record(_ frame: EmbeddedWindowFrame) throws {
        lock.lock(); defer { lock.unlock() }
        guard let url else { throw EmbeddedWindowManagementError.notRunning }
        guard frames[frame.key] == nil else { return }
        var next = frames
        next[frame.key] = frame
        try save(next, at: url)
        frames = next
    }
    func remove(_ key: String) throws {
        lock.lock(); defer { lock.unlock() }
        guard let url else { throw EmbeddedWindowManagementError.notRunning }
        var next = frames
        next.removeValue(forKey: key)
        try save(next, at: url)
        frames = next
    }
    private func save(_ next: [String: EmbeddedWindowFrame], at url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(next).write(to: url, options: .atomic)
    }
    func captureBeforeMutation(_ window: AXUIElement) throws {
        var pid: pid_t = 0
        guard AXUIElementGetPid(window, &pid) == .success,
              let id = window.containingWindowId(),
              let position = window.get(Ax.topLeftCornerAttr),
              let size = window.get(Ax.sizeAttr)
        else { throw EmbeddedWindowManagementError.recoveryRequired }
        let app = NSRunningApplication(processIdentifier: pid)
        try record(EmbeddedWindowFrame(pid: pid, windowID: id, bundleID: app?.bundleIdentifier,
                                      launchDate: app?.launchDate, x: position.x, y: position.y,
                                      width: size.width, height: size.height))
    }
}

// Preserve the original geometry while its display is connected, including spanning/oversized windows.
func embeddedRecoveryRect(_ original: CGRect, displays: [CGRect]) -> CGRect {
    guard !displays.contains(where: { $0.intersects(original) }), let display = displays.first else { return original }
    var reachable = original
    reachable.origin.x = min(max(original.minX, display.minX), max(display.minX, display.maxX - original.width))
    reachable.origin.y = min(max(original.minY, display.minY), max(display.minY, display.maxY - original.height))
    return reachable
}

func restoreEmbeddedFrame(_ target: CGRect, read: () -> CGRect?,
                          setSize: (CGSize) -> Void, setPosition: (CGPoint) -> Void, displays: [CGRect] = []) -> Bool {
    func sizeMatches(_ frame: CGRect) -> Bool {
        abs(frame.width - target.width) < 2 && abs(frame.height - target.height) < 2
    }
    func positionMatches(_ frame: CGRect) -> Bool {
        abs(frame.minX - target.minX) < 2 && abs(frame.minY - target.minY) < 2
    }
    guard let initial = read() else { return false }
    // Fixed-size apps can reject an AX size setter even when already at the correct size.
    if !sizeMatches(initial) { setSize(target.size) }
    if let current = read(), !positionMatches(current) { setPosition(target.origin) }
    // Moving between displays may cause the app to constrain its size.
    if let current = read(), !sizeMatches(current) { setSize(target.size) }
    guard let actual = read() else { return false }
    if sizeMatches(actual) && positionMatches(actual) { return true }
    // Some apps accept AX writes but constrain a resize at the display edge.
    // Only after exact recovery fails, keep the original size and move it fully
    // into an intersecting display that can contain it, then verify again.
    let candidates = displays.filter { $0.intersects(target) && $0.width >= target.width && $0.height >= target.height }
    guard let display = candidates.max(by: {
        $0.intersection(target).width * $0.intersection(target).height < $1.intersection(target).width * $1.intersection(target).height
    }) else { return false }
    var contained = target
    contained.origin.x = min(max(target.minX, display.minX), display.maxX - target.width)
    contained.origin.y = min(max(target.minY, display.minY), display.maxY - target.height)
    guard contained != target else { return false }
    return restoreEmbeddedFrame(contained, read: read, setSize: setSize, setPosition: setPosition)
}

@MainActor
func recoverEmbeddedWindowFrames() throws {
    var failed = false
    for frame in EmbeddedRestorationJournal.shared.snapshot() {
        // Recovery bypasses normal mutation grants, but never the host's process scope.
        if let scope = embeddedManagedProcessIDs, !scope.contains(frame.pid) {
            failed = true
            continue
        }
        guard let app = NSRunningApplication(processIdentifier: frame.pid),
              app.bundleIdentifier == frame.bundleID, app.launchDate == frame.launchDate
        else { try EmbeddedRestorationJournal.shared.remove(frame.key); continue }
        let axApp = AXUIElementCreateApplication(frame.pid)
        AXUIElementSetMessagingTimeout(axApp, 0.3)
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXWindowsAttribute as CFString, &raw) == .success,
              let windows = raw as? [AXUIElement]
        else { failed = true; continue }
        guard let window = windows.first(where: { $0.containingWindowId() == frame.windowID }) else {
            try EmbeddedRestorationJournal.shared.remove(frame.key)
            continue
        }
        // Recovery needs the same animation suppression as normal frame writes.
        // Otherwise an animated resize can overwrite the immediately-following
        // position write even though both AX setters report success.
        let hadEnhancedUI = axApp.get(Ax.enhancedUserInterfaceAttr) == true
        if hadEnhancedUI {
            AXUIElementSetAttributeValue(axApp, Ax.enhancedUserInterfaceAttr.key as CFString, kCFBooleanFalse)
        }
        defer {
            if hadEnhancedUI {
                AXUIElementSetAttributeValue(axApp, Ax.enhancedUserInterfaceAttr.key as CFString, kCFBooleanTrue)
            }
        }
        // Restore through raw AX writes, independent of expired normal-operation access.
        // Clamp into an existing visible display when an old display was unplugged.
        let displays = NSScreen.screens.map { screen -> CGRect in
            let top = NSScreen.screens.first?.frame.maxY ?? 0
            let f = screen.visibleFrame
            return CGRect(x: f.minX, y: top - f.maxY, width: f.width, height: f.height)
        }
        let original = CGRect(x: frame.x, y: frame.y, width: frame.width, height: frame.height)
        let rect = embeddedRecoveryRect(original, displays: displays)
        let restored = restoreEmbeddedFrame(rect, read: {
            guard let point = window.get(Ax.topLeftCornerAttr), let size = window.get(Ax.sizeAttr) else { return nil }
            debugFocusLog("recovery.read id=\(frame.windowID) actual=\(CGRect(origin: point, size: size)) target=\(rect)")
            return CGRect(origin: point, size: size)
        }, setSize: { value in
            var value = value
            if let size = AXValueCreate(.cgSize, &value) {
                let error = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, size)
                debugFocusLog("recovery.size id=\(frame.windowID) result=\(error.rawValue)")
            }
        }, setPosition: { value in
            var value = value
            if let position = AXValueCreate(.cgPoint, &value) {
                let error = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, position)
                debugFocusLog("recovery.position id=\(frame.windowID) result=\(error.rawValue)")
            }
        }, displays: displays)
        debugFocusLog("recovery.result id=\(frame.windowID) restored=\(restored)")
        // Readback, rather than the setter return code, proves that the app accepted its frame.
        if restored {
            try EmbeddedRestorationJournal.shared.remove(frame.key)
        } else { failed = true }
    }
    if failed { throw EmbeddedWindowManagementError.recoveryRequired }
}
