import Common
import Darwin
import Foundation
import Testing
@testable import AppBundle

@Suite(.serialized) @MainActor
struct NamespaceOwnershipTests {
    private var grant: WindowManagementGrant { .init(expiresAt: .now.addingTimeInterval(60)) }

    private func requireRoot() throws {
        #expect(ProcessInfo.processInfo.environment["CREATWALL_WINDOW_MANAGEMENT_TEST_ROOT"] != nil)
        guard ProcessInfo.processInfo.environment["CREATWALL_WINDOW_MANAGEMENT_TEST_ROOT"] != nil else {
            throw EmbeddedWindowManagementError.notRunning
        }
    }

    private func lockIsAvailable() -> Bool {
        let fd = open(socketPath + ".lock", O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { return false }
        flock(fd, LOCK_UN)
        return true
    }

    private func competingOwner() throws -> Process {
        let child = Process()
        let ready = Pipe()
        child.executableURL = URL(filePath: "/usr/bin/python3")
        child.arguments = ["-c", "import fcntl,sys,time; f=open(sys.argv[1],'a'); fcntl.flock(f,fcntl.LOCK_EX|fcntl.LOCK_NB); sys.stdout.write('R'); sys.stdout.flush(); time.sleep(30)", socketPath + ".lock"]
        child.standardOutput = ready
        try child.run()
        ready.fileHandleForWriting.closeFile()
        #expect(ready.fileHandleForReading.readData(ofLength: 1) == Data("R".utf8))
        return child
    }

    @Test func competingProcessRejectsStartAndRecoveryBeforeAnyStateAccess() async throws {
        try requireRoot()
        let journal = embeddedJournalURL()
        let frozen = embeddedStateDirectory().appendingPathComponent("window-state.json")
        let settings = generatedConfigUrl()
        let urls = [journal, frozen, settings]
        let saved = urls.map { try? Data(contentsOf: $0) }
        defer {
            for (url, data) in zip(urls, saved) {
                if let data { try? data.write(to: url) } else { try? FileManager.default.removeItem(at: url) }
            }
        }
        let sentinel = Data("ownership sentinel - must never be parsed".utf8)
        for url in urls { try sentinel.write(to: url) }
        let child = try competingOwner()
        defer { child.terminate(); child.waitUntilExit() }
        var effects = EmbeddedRuntimeEffects.live(managedProcessIDs: [])
        effects.hasAccessibility = { _ in true }
        let manager = EmbeddedWindowManager(effects: effects)
        do { try await manager.start(grant: grant); Issue.record("Competing start succeeded") }
        catch { #expect(error as? EmbeddedWindowManagementError == .anotherInstanceIsRunning) }
        #expect(manager.state == .stopped)
        do { try await manager.recoverWindows(); Issue.record("Competing recovery succeeded") }
        catch { #expect(error as? EmbeddedWindowManagementError == .anotherInstanceIsRunning) }
        #expect(manager.state == .stopped)
        for url in urls { #expect(try Data(contentsOf: url) == sentinel) }
    }

    @Test func preexistingJournalRequiresExplicitRecoveryAndFailedPreflightIsInert() async throws {
        try requireRoot()
        let journal = embeddedJournalURL()
        let frozen = embeddedStateDirectory().appendingPathComponent("window-state.json")
        let settings = generatedConfigUrl()
        let urls = [journal, frozen, settings]
        let saved = urls.map { try? Data(contentsOf: $0) }
        defer {
            for (url, data) in zip(urls, saved) {
                if let data { try? data.write(to: url) } else { try? FileManager.default.removeItem(at: url) }
            }
        }
        let frame = EmbeddedWindowFrame(pid: 123, windowID: 7, bundleID: "fixture", launchDate: .distantPast,
                                        x: 0, y: 0, width: 100, height: 100)
        let journalData = try JSONEncoder().encode([frame.key: frame])
        try journalData.write(to: journal)
        try Data("frozen sentinel".utf8).write(to: frozen)
        try? FileManager.default.removeItem(at: settings)
        var effects = EmbeddedRuntimeEffects.live(managedProcessIDs: [])
        effects.hasAccessibility = { _ in true }
        let manager = EmbeddedWindowManager(effects: effects)
        do { try await manager.start(grant: grant); Issue.record("Preexisting journal was accepted") }
        catch { #expect(error as? EmbeddedWindowManagementError == .recoveryRequired) }
        #expect(manager.state == .recoveryRequired)
        do { try await manager.stop(); Issue.record("Stop silently consumed pending recovery") }
        catch { #expect(error as? EmbeddedWindowManagementError == .recoveryRequired) }
        #expect(manager.state == .recoveryRequired)
        #expect(try Data(contentsOf: journal) == journalData)
        #expect(try Data(contentsOf: frozen) == Data("frozen sentinel".utf8))
        #expect(!FileManager.default.fileExists(atPath: settings.path))
        #expect(EmbeddedRestorationJournal.shared.snapshot().isEmpty)
        #expect(lockIsAvailable())
        // Explicit recovery's real namespace + scope, without any actual AX calls.
        // PID 123 is outside the empty authorized fixture scope and must be retained.
        effects.restore = {
            try EmbeddedRestorationJournal.shared.open(at: journal)
            try recoverEmbeddedWindowFrames()
        }
        let recovery = EmbeddedWindowManager(effects: effects)
        do { try await recovery.recoverWindows(); Issue.record("Out-of-scope journal was consumed") }
        catch { #expect(error as? EmbeddedWindowManagementError == .recoveryRequired) }
        #expect(try Data(contentsOf: journal) == journalData)
        #expect(lockIsAvailable())
        // Release the in-process recovery owner with a successful empty fixture recovery.
        try Data("{}".utf8).write(to: journal)
        try await recovery.recoverWindows()
        #expect(recovery.state == .stopped)
    }

    @Test func leaseRemainsHeldThroughListenerStopRestorationAndFinish() async throws {
        try requireRoot()
        var events: [String] = []
        let effects = EmbeddedRuntimeEffects(
            hasAccessibility: { _ in true }, start: {}, showSidebar: {},
            quiesce: { stopUnixSocketServer(); #expect(!lockIsAvailable()); events.append("quiesce") },
            restore: { #expect(!lockIsAvailable()); events.append("restore"); await Task.yield(); #expect(!lockIsAvailable()) },
            finish: { #expect(!lockIsAvailable()); events.append("finish") },
            acquireOwnership: { try acquireEmbeddedRuntimeOwnership() },
            releaseOwnership: { events.append("release"); releaseEmbeddedRuntimeOwnership() }
        )
        let manager = EmbeddedWindowManager(effects: effects)
        try await manager.start(grant: grant)
        try await manager.stop()
        #expect(events == ["quiesce", "restore", "finish", "release"])
        #expect(lockIsAvailable())
        events = []
        try await manager.recoverWindows()
        #expect(events == ["restore", "finish", "release"])
        #expect(lockIsAvailable())
    }
}
