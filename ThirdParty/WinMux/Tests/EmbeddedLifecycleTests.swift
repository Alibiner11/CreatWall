import Foundation
import Testing
import Common
import Network
@testable import AppBundle

@Suite(.serialized) @MainActor
struct EmbeddedLifecycleTests {
    @MainActor final class Probe {
        var events: [String] = []
        var permission = true
        var failRecovery = false
        var delayStartup = false
        var effects: EmbeddedRuntimeEffects {
            EmbeddedRuntimeEffects(
                hasAccessibility: { request in self.events.append("permission:\(request)"); return self.permission },
                start: {
                    self.events.append("start")
                    if self.delayStartup { try await Task.sleep(for: .seconds(10)) }
                },
                showSidebar: { self.events.append("show") },
                quiesce: {
                    #expect(!Task.isCancelled)
                    #expect(!EmbeddedMutationAccess.shared.permitsMutation())
                    self.events.append("quiesce")
                },
                restore: {
                    self.events.append("restore")
                    if self.failRecovery { throw EmbeddedWindowManagementError.recoveryRequired }
                },
                finish: { self.events.append("finish") }
            )
        }
    }
    var valid: WindowManagementGrant { .init(expiresAt: .now.addingTimeInterval(60)) }

    @Test func cancelledSocketStartupReleasesListenerAndOwnership() async throws {
        // Exercise Network.framework and the actual listener cancellation continuation.
        // The DEBUG test root is required; never bind the user's normal socket.
        guard ProcessInfo.processInfo.environment["CREATWALL_WINDOW_MANAGEMENT_TEST_ROOT"] != nil else {
            Issue.record("Socket regression requires isolated test root")
            return
        }
        let p = Probe()
        var effects = p.effects
        effects.acquireOwnership = { try acquireEmbeddedRuntimeOwnership() }
        effects.releaseOwnership = { releaseEmbeddedRuntimeOwnership() }
        effects.start = {
            withUnsafeCurrentTask { $0?.cancel() }
            try await startUnixSocketServer()
        }
        let manager = EmbeddedWindowManager(effects: effects)
        do {
            try await manager.start(grant: valid)
            Issue.record("Cancelled startup succeeded")
        } catch { #expect(error is CancellationError) }
        #expect(manager.state == .stopped)
        #expect(!FileManager.default.fileExists(atPath: Common.socketPath))
        try acquireEmbeddedRuntimeOwnership()
        defer { releaseEmbeddedRuntimeOwnership() }
        try await startUnixSocketServer()
        stopUnixSocketServer()
        #expect(!FileManager.default.fileExists(atPath: Common.socketPath))
    }

    @Test func socketRejectsExecAndClosesSubscribersOnStop() async throws {
        guard ProcessInfo.processInfo.environment["CREATWALL_WINDOW_MANAGEMENT_TEST_ROOT"] != nil else {
            Issue.record("Socket regression requires isolated test root")
            return
        }
        let previousEnabled = TrayMenuModel.shared.isEnabled
        try acquireEmbeddedRuntimeOwnership()
        defer {
            stopUnixSocketServer()
            releaseEmbeddedRuntimeOwnership()
            EmbeddedMutationAccess.shared.authorize(nil)
            TrayMenuModel.shared.isEnabled = previousEnabled
        }
        EmbeddedMutationAccess.shared.authorize(valid)
        TrayMenuModel.shared.isEnabled = true
        try await startUnixSocketServer()
        let client = NWConnection(to: .unix(path: socketPath), using: .tcp)
        defer { client.cancel() }
        #expect(await client.startBlocking().error == nil)
        let request = ClientRequest(args: ["exec-and-forget", "touch /tmp/should-never-run"], stdin: "", windowId: nil, workspace: nil)
        #expect(await client.writeAtomic(request).error == nil)
        let data = try await client.readNonAtomic().get()
        let answer = try JSONDecoder().decode(ServerAnswer.self, from: data)
        #expect(answer.exitCode == 1)
        // The native CLI parser rejects config-only exec before dispatch.
        #expect(answer.stderr == "Unrecognized subcommand 'exec-and-forget'")
        let subscribe = ClientRequest(args: ["subscribe", "mode-changed"], stdin: "", windowId: nil, workspace: nil)
        #expect(await client.writeAtomic(subscribe).error == nil)
        let event = try await client.readNonAtomic().get()
        #expect(try JSONDecoder().decode(ServerEvent.self, from: event).eventType == .modeChanged)
        stopUnixSocketServer()
        // Reading a closed peer must terminate, including orderly EOF without NWError.
        #expect(await client.readNonAtomic().failureOrNil != nil)
        #expect(!FileManager.default.fileExists(atPath: socketPath))
        try await startUnixSocketServer()
        stopUnixSocketServer()
    }

    @Test func nativePauseIsObservableAndRejectsExpiredAuthority() async throws {
        let previousConfig = config
        defer { config = previousConfig }
        config.workspaceSidebar.enabled = false
        config.windowTabs.enabled = false
        config.modes = [:]
        let p = Probe()
        var effects = p.effects
        effects.start = { TrayMenuModel.shared.isEnabled = true }
        let manager = EmbeddedWindowManager(effects: effects)
        try await manager.start(grant: valid)
        #expect(manager.isEnabled)
        try await manager.setEnabled(false)
        #expect(!manager.isEnabled)
        #expect(!TrayMenuModel.shared.isEnabled)
        try await manager.setEnabled(true)
        #expect(manager.isEnabled)
        #expect(TrayMenuModel.shared.isEnabled)
        p.permission = false
        do {
            try await manager.setEnabled(false)
            Issue.record("Native enable ignored revoked accessibility")
        } catch { #expect(error as? EmbeddedWindowManagementError == .accessibilityRequired) }
        try await manager.stop()
        #expect(!manager.isEnabled)
        #expect(throws: EmbeddedWindowManagementError.notRunning) {
            try EmbeddedWindowManager.validateNativeEnable()
        }
    }

    @Test func workspaceExecHookDoesNotOutliveGrantOrNativePause() async throws {
        let previousConfig = config
        let previousEnabled = TrayMenuModel.shared.isEnabled
        defer {
            config = previousConfig
            TrayMenuModel.shared.isEnabled = previousEnabled
            EmbeddedMutationAccess.shared.authorize(nil)
        }
        let marker = FileManager.default.temporaryDirectory.appendingPathComponent("cw-hook-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: marker) }
        config.execOnWorkspaceChange = ["/usr/bin/touch", marker.path]
        EmbeddedMutationAccess.shared.authorize(nil)
        TrayMenuModel.shared.isEnabled = true
        onWorkspaceChanged("before", "after")
        EmbeddedMutationAccess.shared.authorize(valid)
        TrayMenuModel.shared.isEnabled = false
        onWorkspaceChanged("before", "after")
        try await Task.sleep(for: .milliseconds(30))
        #expect(!FileManager.default.fileExists(atPath: marker.path))
        TrayMenuModel.shared.isEnabled = true
        onWorkspaceChanged("before", "after")
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: marker.path) {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(FileManager.default.fileExists(atPath: marker.path))
    }

    @Test func constructionAndDeniedGrantAreInert() async {
        let p = Probe()
        let manager = EmbeddedWindowManager(effects: p.effects)
        #expect(manager.state == .stopped)
        #expect(p.events.isEmpty)
        do {
            try await manager.start(grant: .init(expiresAt: .distantPast), requestAccessibility: true)
            Issue.record("An expired grant started the runtime")
        } catch { #expect(error as? EmbeddedWindowManagementError == .accessRequired) }
        #expect(p.events.isEmpty)
    }

    @Test func deniedSystemPermissionDoesNotStartOrTerminateAnything() async {
        let p = Probe(); p.permission = false
        let manager = EmbeddedWindowManager(effects: p.effects)
        do {
            try await manager.start(grant: valid)
            Issue.record("Denied AX permission started the runtime")
        } catch { #expect(error as? EmbeddedWindowManagementError == .accessibilityRequired) }
        #expect(p.events == ["permission:false"])
        #expect(manager.state == .stopped)
    }

    @Test func revocationRestoresBeforeReleasingResources() async throws {
        let p = Probe()
        let manager = EmbeddedWindowManager(effects: p.effects)
        try await manager.start(grant: valid)
        try manager.showSidebar()
        try await manager.updateGrant(nil)
        #expect(manager.state == .stopped)
        #expect(Array(p.events.suffix(3)) == ["quiesce", "restore", "finish"])
        #expect(!EmbeddedMutationAccess.shared.permitsMutation())
        #expect(throws: EmbeddedWindowManagementError.notRunning) { try manager.showSidebar() }
        // Repeated stop is inert; restart is defined after successful cleanup.
        let count = p.events.count
        try await manager.stop()
        #expect(p.events.count == count)
        try await manager.start(grant: valid)
        try await manager.stop()
    }

    @Test func retryingStopAfterRecoveryFailureReacquiresAndRestores() async throws {
        let p = Probe()
        let manager = EmbeddedWindowManager(effects: p.effects)
        try await manager.start(grant: valid)
        p.failRecovery = true
        do { try await manager.stop(); Issue.record("Failed recovery accepted") } catch {}
        #expect(manager.state == .recoveryRequired)
        p.failRecovery = false
        try await manager.stop()
        #expect(manager.state == .stopped)
        #expect(p.events.filter { $0 == "restore" }.count == 2)
    }

    @Test func recoveryRemainsAvailableWithoutAGrant() async throws {
        let p = Probe()
        let manager = EmbeddedWindowManager(effects: p.effects)
        try await manager.start(grant: valid)
        p.failRecovery = true
        do { try await manager.stop(); Issue.record("Failed recovery was accepted") }
        catch { #expect(manager.state == .recoveryRequired) }
        #expect(Array(p.events.suffix(3)) == ["quiesce", "restore", "finish"])
        p.failRecovery = false
        try await manager.recoverWindows()
        #expect(manager.state == .stopped)
        #expect(!EmbeddedMutationAccess.shared.permitsMutation())
    }

    @Test func stopCancelsAnInFlightStartup() async throws {
        let p = Probe(); p.delayStartup = true
        let manager = EmbeddedWindowManager(effects: p.effects)
        let task = Task { try await manager.start(grant: valid) }
        while !p.events.contains("start") { await Task.yield() }
        try await manager.stop()
        do { try await task.value; Issue.record("Cancelled startup succeeded") } catch { }
        #expect(manager.state == .stopped)
        #expect(p.events.filter { $0 == "restore" }.count == 1)
    }

    @Test func cancelledStarterStillCompletesUncancelledRecovery() async {
        let p = Probe(); p.delayStartup = true
        let manager = EmbeddedWindowManager(effects: p.effects)
        let task = Task { try await manager.start(grant: valid) }
        while !p.events.contains("start") { await Task.yield() }
        task.cancel()
        do { try await task.value; Issue.record("Cancelled startup succeeded") } catch { }
        #expect(manager.state == .stopped)
        #expect(Array(p.events.suffix(3)) == ["quiesce", "restore", "finish"])
    }

    @Test func expirationFencesWritesAndStopsTheRuntime() async throws {
        let p = Probe()
        let manager = EmbeddedWindowManager(effects: p.effects)
        try await manager.start(grant: valid)
        try await manager.updateGrant(.init(expiresAt: .now.addingTimeInterval(0.02)))
        let deadline = Date.now.addingTimeInterval(2)
        // Expiration first enters .stopping, then awaits restoration. Wait for the
        // final state rather than racing the independent cleanup task.
        while manager.state != .stopped && Date.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(manager.state == .stopped)
        #expect(!EmbeddedMutationAccess.shared.permitsMutation())
        #expect(Array(p.events.suffix(3)) == ["quiesce", "restore", "finish"])
        // Explicit cleanup also keeps a failed test from contaminating the singleton owner.
        try await manager.stop()
    }

    @Test func writeBoundaryChecksTheCurrentTimeRatherThanTimerDelivery() {
        let access = EmbeddedMutationAccess()
        let date = Date(timeIntervalSince1970: 100)
        access.authorize(.init(expiresAt: date))
        #expect(access.permitsMutation(at: date.addingTimeInterval(-1)))
        #expect(!access.permitsMutation(at: date))
        #expect(!access.permitsMutation(at: date.addingTimeInterval(1)))
        access.authorize(nil)
        #expect(!access.permitsMutation(at: .distantPast))
    }

    @Test func journalPreservesFirstFrameAndRejectsCorruption() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "recovery.json")
        let journal = EmbeddedRestorationJournal()
        try journal.open(at: url)
        let original = EmbeddedWindowFrame(pid: 123, windowID: 7, bundleID: "test", launchDate: .distantPast,
                                           x: 20, y: 30, width: 400, height: 300)
        try journal.record(original)
        let moved = EmbeddedWindowFrame(pid: 123, windowID: 7, bundleID: "test", launchDate: .distantPast,
                                        x: -9999, y: 30, width: 400, height: 300)
        try journal.record(moved)
        let reloaded = EmbeddedRestorationJournal()
        try reloaded.open(at: url)
        #expect(reloaded.snapshot() == [original])
        let corrupt = Data("broken".utf8)
        try corrupt.write(to: url)
        #expect(throws: (any Error).self) { try reloaded.open(at: url) }
        #expect(throws: EmbeddedWindowManagementError.notRunning) { try reloaded.record(original) }
        #expect(try Data(contentsOf: url) == corrupt)
    }
}
