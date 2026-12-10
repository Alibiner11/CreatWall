import AppKit
import Common
import QuartzCore

@MainActor
final class WindowTabHandoffBackdropController {
    static let shared = WindowTabHandoffBackdropController()

    enum ClosurePresentation: Equatable {
        case none, underneath, aboveClosedOwner
    }

    private struct Preparation: Equatable {
        let ownerId: UInt32
        let candidateId: UInt32
        let slot: Rect
    }

    private struct Closure {
        let successorId: UInt32
        let previousForeground: Int32?
        let keepsTabGroup: Bool
        var expectedFrame: Rect
        var nativeFocusConfirmed: Bool
        var finalPlacement: Rect? = nil
        var finalPlacementPending = false
    }

    private struct Entry {
        let preparation: Preparation
        let workspace: Workspace
        let panel: WindowTabHandoffBackdropPanel?
        var closing: Closure? = nil
    }

    private var entries: [ObjectIdentifier: Entry] = [:]
    private var lastCapturePermission: Bool?
    private var sleeping = false

    var hasEntries: Bool { !entries.isEmpty }
    var isAwaitingClose: Bool { entries.values.contains { $0.closing != nil } }

    func windowNumber(for group: TilingContainer) -> Int? {
        entries[ObjectIdentifier(group)]?.panel?.windowNumber
    }

    var windowNumbers: Set<Int> { Set(entries.values.compactMap { $0.panel?.windowNumber }) }

    func refresh(logicalStrips: [WindowTabStripViewModel], presented: [WindowTabStripViewModel], windows: [[String: Any]]) {
        guard !isUnitTest, !sleeping else { return }
        let activeIds = Set(logicalStrips.map(\.id))
        for (id, entry) in entries where !entry.workspace.isVisible || (entry.closing == nil && !activeIds.contains(id)) {
            discard(id)
        }
        let frames = windowTabChromeWindowFrames(windows)
        let order = windowTabChromeWindowOrder(windows)[NSWindow.Level.normal.rawValue] ?? []
        let opaque = Set(windows.compactMap { info -> UInt32? in
            guard (info[kCGWindowAlpha as String] as? Double ?? 0) >= 0.999 else { return nil }
            return info[kCGWindowNumber as String] as? UInt32
        })
        let traceWindow = presented.compactMap { $0.activeWindowId.flatMap(Window.get(byId:)) }.first ??
            entries.values.compactMap { Window.get(byId: $0.closing?.successorId ?? $0.preparation.ownerId) }.first
        guard !entries.isEmpty || traceWindow != nil, canCapture(for: traceWindow) else { return }
        for (id, entry) in entries where entry.closing == nil {
            let ownerId = entry.preparation.ownerId
            guard let owner = Window.get(byId: ownerId), let frame = frames[ownerId], order.contains(Int(ownerId)),
                  owner.nodeWorkspace === entry.workspace, owner.participatesInWorkspaceFocus,
                  let group = owner.nearestWindowTabGroup, ObjectIdentifier(group) == id, group.tabActiveWindow === owner,
                  !opaque.contains(ownerId) || tabContentFramesMatch(frame, entry.preparation.slot) else {
                discard(id)
                continue
            }
        }
        for (id, entry) in entries {
            guard let closing = entry.closing, let panel = entry.panel else { continue }
            guard let successor = Window.get(byId: closing.successorId), successor.nodeWorkspace === entry.workspace,
                  successor.participatesInWorkspaceFocus, focus.windowOrNil === successor else {
                discard(id)
                continue
            }
            if let group = successor.nearestWindowTabGroup {
                guard ObjectIdentifier(group) == id, group.tabActiveWindow === successor else {
                    discard(id)
                    continue
                }
            } else if closing.keepsTabGroup {
                discard(id)
                continue
            }
            let foreground = NSWorkspace.shared.frontmostApplication?.processIdentifier
            if foreground != closing.previousForeground, foreground != successor.app.pid {
                discard(id)
                continue
            }
            if !closing.finalPlacementPending, let frame = frames[closing.successorId],
               let nativeIndex = order.firstIndex(of: Int(closing.successorId)),
               let panelIndex = order.firstIndex(of: panel.windowNumber),
               canWithdrawTabBackdrop(frame: frame, expected: closing.expectedFrame,
                                      isFocused: closing.nativeFocusConfirmed && foreground == successor.app.pid,
                                      isOpaque: opaque.contains(closing.successorId), isAboveBackdrop: nativeIndex < panelIndex) {
                debugTabHandoff(pid: successor.app.pid, "backdrop covered target=\(closing.successorId) panel=\(panel.windowNumber)")
                discard(id)
            }
        }

        for strip in presented {
            guard entries[strip.id]?.closing == nil, let ownerId = strip.activeWindowId, opaque.contains(ownerId),
                  let owner = Window.get(byId: ownerId), let group = owner.nearestWindowTabGroup, group.tabActiveWindow === owner,
                  WindowMouseInteractionDriver.shared.tabGroupMove?.group !== group,
                  let workspace = owner.nodeWorkspace, workspace.isVisible, let slot = frames[ownerId],
                  let ownerIndex = order.firstIndex(of: Int(ownerId)) else { continue }
            guard let candidate = group.tabClosureSuccessor(of: owner, snapshot: captureRefreshSessionFocusSnapshot()),
                  candidate.parent === group else {
                discard(strip.id)
                continue
            }
            let preparation = Preparation(ownerId: ownerId, candidateId: candidate.windowId, slot: slot)
            if entries[strip.id]?.preparation != preparation {
                discard(strip.id)
                let image = captureBody(candidate.windowId)
                let panel = image.map { WindowTabHandoffBackdropPanel(groupId: strip.id, frame: slot, image: $0) }
                entries[strip.id] = Entry(preparation: preparation, workspace: workspace, panel: panel)
                debugTabHandoff(pid: owner.app.pid, "backdrop prepare owner=\(ownerId) candidate=\(candidate.windowId) imageAvailable=\(image != nil) panel=\(String(describing: panel?.windowNumber))")
            }
            guard let panel = entries[strip.id]?.panel else { continue }
            if !panel.isVisible || order.indices.contains(ownerIndex + 1) == false || order[ownerIndex + 1] != panel.windowNumber {
                panel.order(.below, relativeTo: Int(ownerId))
                debugTabHandoff(pid: owner.app.pid, "backdrop ordered owner=\(ownerId) candidate=\(candidate.windowId) panel=\(panel.windowNumber)")
            }
        }
    }

    func beginClosure(
        group: TilingContainer, owner: Window, successor: Window, nativeFocusConfirmed: Bool, nativeClosureConfirmed: Bool,
        focusContext: TabNativeFocusContext,
    ) -> ClosurePresentation {
        let id = ObjectIdentifier(group)
        guard var entry = entries[id], entry.preparation.ownerId == owner.windowId, let panel = entry.panel,
              successor.parent === group, entry.workspace.isVisible, canCapture(for: successor) else { return .none }
        let image = captureBody(successor.windowId)
        guard focusContext.permitsForeground(target: successor.app.pid) else {
            discard(id)
            return .none
        }
        if let image {
            panel.setImage(image)
        } else if entry.preparation.candidateId != successor.windowId {
            discard(id)
            return .none
        }
        entry.closing = Closure(
            successorId: successor.windowId,
            previousForeground: focusContext.sourcePid,
            keepsTabGroup: group.usesWindowTabBehavior,
            expectedFrame: entry.preparation.slot,
            nativeFocusConfirmed: nativeFocusConfirmed,
        )
        entries[id] = entry
        let lifted = nativeClosureConfirmed && windowServerStillDraws(owner: owner, over: entry.preparation.slot)
        if lifted {
            panel.order(.above, relativeTo: Int(owner.windowId))
            debugTabHandoff(pid: successor.app.pid, "backdrop aboveClosedOwner owner=\(owner.windowId) target=\(successor.windowId) panel=\(panel.windowNumber)")
        }
        debugTabHandoff(pid: successor.app.pid, "backdrop closing owner=\(owner.windowId) target=\(successor.windowId) panel=\(panel.windowNumber) refreshedImage=\(image != nil)")
        let successorId = successor.windowId
        let successorPid = successor.app.pid
        // A translucent, unresponsive, or unexpectedly reordered successor may never confirm a
        // covered slot. Abandon that failed handoff once, without polling or capturing again.
        Task { @MainActor [weak panel] in
            try? await Task.sleep(for: .seconds(2))
            guard let panel, let current = entries[id], current.panel === panel,
                  current.closing?.successorId == successorId else { return }
            debugTabHandoff(pid: successorPid, "backdrop abandoned target=\(successorId) panel=\(panel.windowNumber)")
            discard(id)
        }
        return lifted ? .aboveClosedOwner : .underneath
    }

    func nativeFocusFinished(groupId: ObjectIdentifier, ownerId: UInt32, successorId: UInt32, success: Bool) {
        guard let entry = entries[groupId], entry.preparation.ownerId == ownerId,
              entry.closing?.successorId == successorId else { return }
        if success {
            scheduleRefreshSession(.onTabSwitched)
        } else {
            discard(groupId)
        }
    }

    func observeNativeFocus(_ window: Window?) {
        for (id, entry) in entries {
            if let closing = entry.closing {
                entries[id]?.closing?.nativeFocusConfirmed = window?.windowId == closing.successorId
            }
        }
    }

    func setFinalFrame(for window: Window, _ frame: Rect) {
        guard frame.width > 1, frame.height > 1, window.nearestWindowTabGroup?.usesWindowTabBehavior != true,
              let (id, entry) = entries.first(where: { $0.value.closing?.successorId == window.windowId }),
              entry.closing?.finalPlacement != frame else { return }
        entries[id]?.closing?.finalPlacement = frame
        entries[id]?.closing?.finalPlacementPending = true
        let preparation = entry.preparation
        // The AX read queues after the existing final layout write. This is one observation of
        // that operation, including a clamped frame, rather than a test of the requested rect.
        Task { @MainActor [weak window] in
            let observed = try? await window?.getAxRect()
            guard let current = entries[id], current.preparation == preparation,
                  current.closing?.successorId == window?.windowId, current.closing?.finalPlacement == frame else { return }
            let oldSlot = CGRect(origin: current.preparation.slot.topLeftCorner, size: current.preparation.slot.size)
            guard let observed, CGRect(origin: observed.topLeftCorner, size: observed.size).intersects(oldSlot) else {
                discard(id)
                return
            }
            entries[id]?.closing?.expectedFrame = observed
            entries[id]?.closing?.finalPlacementPending = false
            scheduleRefreshSession(.onTabSwitched)
        }
    }

    func discardClosingSuccessor(_ id: UInt32) {
        for (groupId, entry) in entries where entry.closing?.successorId == id { discard(groupId) }
    }

    func discardOwner(_ id: UInt32) {
        for (groupId, entry) in entries where entry.preparation.ownerId == id && entry.closing == nil { discard(groupId) }
    }

    func withdrawPreparedBackdrop(for group: TilingContainer, owner: Window) -> UInt32? {
        let id = ObjectIdentifier(group)
        guard let entry = entries[id], entry.closing == nil, entry.preparation.ownerId == owner.windowId else { return nil }
        let windowNumber = entry.panel.flatMap { UInt32(exactly: $0.windowNumber) }
        entry.panel?.alphaValue = 0
        discard(id)
        debugTabHandoff(pid: owner.app.pid, "backdrop withdrawn for move owner=\(owner.windowId) panel=\(String(describing: windowNumber))")
        return windowNumber
    }

    func discardInvisibleWorkspaces() {
        for (id, entry) in entries where !entry.workspace.isVisible { discard(id) }
    }

    func discardAll() {
        for entry in entries.values { entry.panel?.orderOut(nil) }
        entries.removeAll()
    }

    func willSleep() {
        sleeping = true
        discardAll()
    }

    func didWake() { sleeping = false }

    private func canCapture(for window: Window?) -> Bool {
        let permitted = CGPreflightScreenCaptureAccess()
        if let window, lastCapturePermission != permitted {
            debugTabHandoff(pid: window.app.pid, "backdrop screenCaptureAllowed=\(permitted)")
            lastCapturePermission = permitted
        }
        if !permitted { discardAll() }
        return permitted
    }

    private func captureBody(_ id: UInt32) -> CGImage? {
        guard let image = captureWindowTabSurface(id, resolution: .bestResolution), image.width > 1, image.height > 1 else { return nil }
        return image
    }

    private func windowServerStillDraws(owner: Window, over slot: Rect) -> Bool {
        guard let windows = windowTabChromeWindows(), windows.contains(where: { info in
            (info[kCGWindowNumber as String] as? UInt32) == owner.windowId &&
                (info[kCGWindowOwnerPID as String] as? Int32) == owner.app.pid &&
                (info[kCGWindowLayer as String] as? Int) == NSWindow.Level.normal.rawValue &&
                (info[kCGWindowAlpha as String] as? Double ?? 0) > 0
        }), let frame = windowTabChromeWindowFrames(windows)[owner.windowId] else { return false }
        return CGRect(origin: frame.topLeftCorner, size: frame.size).intersects(CGRect(origin: slot.topLeftCorner, size: slot.size))
    }

    private func discard(_ id: ObjectIdentifier) {
        entries.removeValue(forKey: id)?.panel?.orderOut(nil)
    }
}

func canWithdrawTabBackdrop(frame: Rect, expected: Rect, isFocused: Bool, isOpaque: Bool, isAboveBackdrop: Bool) -> Bool {
    isFocused && isOpaque && isAboveBackdrop && frame.minX <= expected.minX + 1 && frame.minY <= expected.minY + 1 &&
        frame.maxX >= expected.maxX - 1 && frame.maxY >= expected.maxY - 1
}

@MainActor
private final class WindowTabHandoffBackdropPanel: NSPanelHud {
    private let body = NSView()

    init(groupId: ObjectIdentifier, frame: Rect, image: CGImage) {
        super.init()
        identifier = NSUserInterfaceItemIdentifier(windowTabHandoffBackdropPrefix + String(groupId.hashValue))
        level = .normal
        collectionBehavior = [.moveToActiveSpace, .ignoresCycle, .transient]
        hasShadow = false
        isFloatingPanel = false
        isExcludedFromWindowsMenu = true
        ignoresMouseEvents = true
        animationBehavior = .none
        body.wantsLayer = true
        body.layer?.contentsGravity = .resize
        contentView = body
        setImage(image)
        setWindowTabChromePanelFrame(frame.toAppKitScreenRect.alignedToBackingPixels(), on: self)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func setImage(_ image: CGImage) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body.layer?.contents = image
        CATransaction.commit()
    }
}
