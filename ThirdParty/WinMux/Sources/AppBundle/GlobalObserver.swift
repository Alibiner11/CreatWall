import AppKit
import Common
import HotKey

enum GlobalObserver {
    @MainActor private static var isInitialized = false
    @MainActor private static var notificationObserverTokens: [NSObjectProtocol] = []
    @MainActor private static var tabWindowKeyObserver: NSObjectProtocol?
    @MainActor private static var eventMonitorTokens: [Any] = []

    private static func onNotif(_ notification: Notification) {
        // Third line of defence against lock screen window. See: closedWindowsCache
        // Second and third lines of defence are technically needed only to avoid potential flickering
        if (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == lockScreenAppBundleId {
            return
        }
        let notifName = notification.name.rawValue
        Task { @MainActor in
            if notifName == NSWorkspace.activeSpaceDidChangeNotification.rawValue {
                WindowTabHandoffBackdropController.shared.discardAll()
            } else if notifName == NSWorkspace.didWakeNotification.rawValue {
                WindowTabHandoffBackdropController.shared.didWake()
            }
            if !TrayMenuModel.shared.isEnabled { return }
            if notifName == NSWorkspace.didActivateApplicationNotification.rawValue {
                scheduleRefreshSession(.globalObserver(notifName), optimisticallyPreLayoutWorkspaces: true)
            } else {
                scheduleRefreshSession(.globalObserver(notifName))
            }
        }
    }

    private static func onHideApp(_ notification: Notification) {
        let notifName = notification.name.rawValue
        Task { @MainActor in
            guard let token: RunSessionGuard = .isServerEnabled else { return }
            try await runLightSession(.globalObserver(notifName), token) {
                if config.automaticallyUnhideMacosHiddenApps {
                    if let w = prevFocus?.windowOrNil,
                       w.macAppUnsafe.nsApp.isHidden,
                       // "Hide others" (cmd-alt-h) -> don't force focus
                       // "Hide app" (cmd-h) -> force focus
                       MacApp.allAppsMap.values.count(where: { $0.nsApp.isHidden }) == 1
                    {
                        // Force focus
                        _ = w.focusWindow()
                        w.nativeFocus()
                    }
                    for app in MacApp.allAppsMap.values {
                        app.nsApp.unhide()
                    }
                }
            }
        }
    }

    // NSEvent monitor callbacks arrive on the main thread. Running their bodies synchronously
    // instead of spawning a Task avoids an allocation + run-loop hop per input event — pointer
    // events fire at 60-120Hz, so the Task-per-event pattern adds constant latency and churn.
    private static func runOnMainActor(_ body: @escaping @MainActor () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated(body)
        } else {
            Task { @MainActor in body() }
        }
    }

    private static func onKeyDown(_ event: NSEvent) {
        runOnMainActor {
            noteTapBindingKeyDown()
        }
    }

    private static func onFlagsChanged(_ event: NSEvent) {
        let keyCode = event.keyCode
        let modifierFlags = event.modifierFlags
        runOnMainActor {
            noteTapBindingFlagsChanged(keyCode: keyCode, modifierFlags: modifierFlags)
            WindowMouseInteractionDriver.shared.armCapturedWindowDragIfNeeded(
                modifiers: CGEventFlags(rawValue: UInt64(modifierFlags.rawValue))
            )
        }
    }

    private static func onPointerActivity(_ event: NSEvent) {
        guard EmbeddedMutationAccess.shared.permitsMutation() else { return }
        let isLeftMouseDownEvent = event.type == .leftMouseDown
        let timestamp = event.timestamp
        let point = (isLeftMouseDownEvent ? event.cgEvent?.location : nil) ?? mouseLocation
        runOnMainActor {
            MousePointerTracker.shared.note(point: point, timestamp: timestamp)
            if isLeftMouseDownEvent {
                let driver = WindowMouseInteractionDriver.shared
                if config.forceTiling {
                    driver.cancelTabGroupMoveIfPresent()
                    Task { @MainActor in await driver.capturePendingResizeCandidate() }
                } else {
                    driver.captureFreeMoveStart(at: point)
                    driver.armCapturedWindowDragIfNeeded(modifiers: currentSessionModifierFlags())
                }
            }
            WorkspaceSidebarPanel.trapCursorForVisiblePanelsIfNeeded()
            WorkspaceSidebarPanel.noteHoverPointerActivityForVisiblePanels(timestamp: timestamp)
            noteTapBindingKeyDown()
        }
    }

    @MainActor
    static func initObserver() {
        guard !isInitialized else { return }
        isInitialized = true
        DoubleSidedWindowGesture.shared.sync()

        let nc = NSWorkspace.shared.notificationCenter
        notificationObserverTokens.append(nc.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main, using: onNotif))
        notificationObserverTokens.append(nc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main, using: onNotif))
        notificationObserverTokens.append(nc.addObserver(forName: NSWorkspace.didHideApplicationNotification, object: nil, queue: .main, using: onHideApp))
        notificationObserverTokens.append(nc.addObserver(forName: NSWorkspace.didUnhideApplicationNotification, object: nil, queue: .main, using: onNotif))
        notificationObserverTokens.append(nc.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main, using: onNotif))
        notificationObserverTokens.append(nc.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in
            runOnMainActor { WindowTabHandoffBackdropController.shared.willSleep() }
        })
        notificationObserverTokens.append(nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main, using: onNotif))
        notificationObserverTokens.append(nc.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main, using: onNotif))
        notificationObserverTokens.append(nc.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main, using: onNotif))
        tabWindowKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main,
        ) { _ in
            runOnMainActor {
                WindowTabStripPanelController.shared.refreshStacking()
            }
        }

        retainEventMonitor(NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { event in
            // todo reduce number of refreshSession in the callback
            //  resetManipulatedWithMouseIfPossible might call its own refreshSession
            //  The end of the callback calls refreshSession
            let releasePoint = event.cgEvent?.location ?? mouseLocation
            let releaseModifiers = CGEventFlags(rawValue: UInt64(event.modifierFlags.rawValue))
            runOnMainActor {
                let driver = WindowMouseInteractionDriver.shared
                let generation = driver.interactionGeneration
                _ = Task { @MainActor in
                    guard driver.interactionGeneration == generation else { return }
                    finishWorkspaceSidebarDragAfterGlobalMouseUp()
                    guard let token: RunSessionGuard = .isServerEnabled else { return }
                    let resetGeneration = driver.interactionGeneration
                    let didReset = try await resetManipulatedWithMouseIfPossible(
                        generation: resetGeneration, releasePoint: releasePoint, releaseModifiers: releaseModifiers
                    )
                    guard didReset || driver.interactionGeneration == resetGeneration else { return }
                    // Drag-end releases the sidebar expansion locks without any pointer movement;
                    // hover must be re-evaluated for a stationary cursor.
                    WorkspaceSidebarPanel.scheduleHoverRecheckForVisiblePanels()
                    let clickedMonitor = releasePoint.monitorApproximation
                    switch true {
                        // Detect clicks on desktop of different monitors
                        case clickedMonitor.activeWorkspace != focus.workspace:
                            guard !nativeDesktopPresentationBlocksRefresh() else { return }
                            _ = try await runLightSession(.globalObserverLeftMouseUp, token) {
                                clickedMonitor.activeWorkspace.focusWorkspace()
                            }
                        // Detect close button clicks for unfocused windows. Yes, kAXUIElementDestroyedNotification is that unreliable
                        //  And trigger new window detection that could be delayed due to mouseDown event
                        default:
                            scheduleRefreshSession(.globalObserverLeftMouseUp)
                    }
                }
            }
        })

        retainEventMonitor(NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged) { event in
            let timestamp = event.timestamp
            let point = normalizeAppKitScreenPoint(NSEvent.mouseLocation)
            runOnMainActor {
                MousePointerTracker.shared.note(point: point, timestamp: timestamp)
                let driver = WindowMouseInteractionDriver.shared
                if isLeftMouseButtonDown, driver.moveSession == nil {
                    if driver.trackCapturedNativeTabGroupDrag() {
                        // Pointer events can lead the first WindowServer position.
                        driver.startDisplayLoop()
                    } else {
                        driver.armCapturedWindowDragIfNeeded(modifiers: currentSessionModifierFlags())
                    }
                }
                WorkspaceSidebarPanel.trapCursorForVisiblePanelsIfNeeded()
                refreshPendingWindowDragIntentFromGlobalMouseDrag()
            }
        })

        let pointerActivityMask: NSEvent.EventTypeMask = [
            .mouseMoved,
            .leftMouseDown, .rightMouseDown, .otherMouseDown,
            .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
            .scrollWheel,
        ]
        retainEventMonitor(NSEvent.addGlobalMonitorForEvents(matching: pointerActivityMask, handler: onPointerActivity))
        retainEventMonitor(NSEvent.addLocalMonitorForEvents(matching: pointerActivityMask) { event in
            onPointerActivity(event)
            return event
        })

        retainEventMonitor(NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: onFlagsChanged))
        retainEventMonitor(NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
            onFlagsChanged(event)
            return event
        })

        retainEventMonitor(NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: onKeyDown))
        retainEventMonitor(NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard RunSessionGuard.isServerEnabled != nil else { return event }
            onKeyDown(event)
            // Check if this key matches a recently-pressed prefix (sequence binding)
            if handleSequenceKeyDown(event: event) {
                return nil // consume the event
            }
            // If this is a sequence prefix key (e.g. Escape), arm the sequence detector
            if let prefix = Key(carbonKeyCode: UInt32(event.keyCode)),
               sequenceBindingsPrefixKeys.contains(prefix) {
                noteSequencePrefixKeyPressed(prefix)
            }
            return event
        })
    }

    @MainActor
    static func stopObserver() {
        stopNativeDesktopPresentationWatch()
        DoubleSidedWindowGesture.shared.uninstall()
        for token in notificationObserverTokens { NSWorkspace.shared.notificationCenter.removeObserver(token) }
        if let tabWindowKeyObserver {
            NotificationCenter.default.removeObserver(tabWindowKeyObserver)
        }
        tabWindowKeyObserver = nil
        for token in eventMonitorTokens { NSEvent.removeMonitor(token) }
        notificationObserverTokens = []
        eventMonitorTokens = []
        isInitialized = false
    }

    @MainActor private static func retainEventMonitor(_ monitor: Any?) {
        guard let monitor else { return }
        eventMonitorTokens.append(monitor)
    }
}
