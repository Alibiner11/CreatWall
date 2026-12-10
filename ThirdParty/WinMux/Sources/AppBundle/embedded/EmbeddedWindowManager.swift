import AppKit
import Common
import Combine

@MainActor
struct EmbeddedRuntimeEffects {
    var hasAccessibility: (Bool) -> Bool
    var start: () async throws -> Void
    var showSidebar: () -> Void
    var quiesce: () async -> Void
    var restore: () async throws -> Void
    var finish: () async -> Void
    var acquireOwnership: () throws -> Void = {}
    var releaseOwnership: () -> Void = {}
    var prepare: () throws -> Void = {}
}

/// In-process library entry point. Creating this object does not enumerate
/// windows, request permissions, install event monitors or touch files.
@MainActor
public final class EmbeddedWindowManager: ObservableObject {
    public enum State: Equatable { case stopped, starting, running, stopping, recoveryRequired }
    @Published public private(set) var state: State = .stopped
    @Published public private(set) var isEnabled = false
    public var isReadOnly: Bool { serverArgs.isReadOnly }
    // Retain the active owner until cleanup; dropping a host reference must not
    // permit a second engine or prevent expiration cleanup.
    private static var owner: EmbeddedWindowManager?
    private let effects: EmbeddedRuntimeEffects
    private var startup: Task<Void, Error>?
    private var expiration: Task<Void, Never>?
    private var grant: WindowManagementGrant?
    private var ownsNamespace = false

    /// An optional process scope supports controlled integration tests with real windows.
    public convenience init(managedProcessIDs: Set<Int32>? = nil) {
        self.init(effects: .live(managedProcessIDs: managedProcessIDs))
    }
    init(effects: EmbeddedRuntimeEffects) { self.effects = effects }

    public func start(grant: WindowManagementGrant, requestAccessibility: Bool = false) async throws {
        guard grant.isValid() else { throw EmbeddedWindowManagementError.accessRequired }
        guard state == .stopped else { throw EmbeddedWindowManagementError.transitionInProgress }
        guard Self.owner == nil || Self.owner === self else {
            throw EmbeddedWindowManagementError.anotherInstanceIsRunning
        }
        guard effects.hasAccessibility(requestAccessibility) else {
            throw EmbeddedWindowManagementError.accessibilityRequired
        }
        // Reject competing hosts before any journal/config/model work or cleanup.
        try effects.acquireOwnership()
        ownsNamespace = true
        do {
            try effects.prepare()
        } catch {
            effects.releaseOwnership()
            ownsNamespace = false
            state = error as? EmbeddedWindowManagementError == .recoveryRequired ? .recoveryRequired : .stopped
            throw error
        }
        Self.owner = self
        self.grant = grant
        EmbeddedMutationAccess.shared.authorize(grant)
        state = .starting
        let task = Task { try await effects.start() }
        startup = task
        do {
            try await withTaskCancellationHandler {
                try await task.value
            } onCancel: { task.cancel() }
            try Task.checkCancellation()
            guard state == .starting else { throw CancellationError() }
            guard grant.isValid() else { throw EmbeddedWindowManagementError.accessRequired }
            startup = nil
            state = .running
            isEnabled = true
            scheduleExpiration(grant)
        } catch {
            startup = nil
            if state == .starting {
                try? await stop()
            }
            throw error
        }
    }

    /// The host calls this after a renewed, revoked or changed verified entitlement.
    public func updateGrant(_ newGrant: WindowManagementGrant?) async throws {
        guard state == .running else { throw EmbeddedWindowManagementError.notRunning }
        grant = newGrant
        EmbeddedMutationAccess.shared.authorize(newGrant)
        expiration?.cancel()
        guard let newGrant, newGrant.isValid() else { try await stop(); return }
        scheduleExpiration(newGrant)
    }

    public func showSidebar() throws {
        guard state == .running else { throw EmbeddedWindowManagementError.notRunning }
        guard grant?.isValid() == true else { throw EmbeddedWindowManagementError.accessRequired }
        guard effects.hasAccessibility(false) else {
            EmbeddedMutationAccess.shared.authorize(nil)
            Task { try? await self.stop() }
            throw EmbeddedWindowManagementError.accessibilityRequired
        }
        effects.showSidebar()
    }

    public func showCommandPalette() throws {
        try Self.validateNativeEnable()
        guard isEnabled else { throw EmbeddedWindowManagementError.notRunning }
        Task { @MainActor in
            guard self.state == .running, self.isEnabled,
                  EmbeddedMutationAccess.shared.permitsMutation() else { return }
            await SwitcherPalettePanel.shared.toggle()
        }
    }

    public func setEnabled(_ enabled: Bool) async throws {
        try Self.validateNativeEnable()
        let args = EnableCmdArgs(rawArgs: [], targetState: enabled ? .on : .off)
        _ = try await EnableCommand(args: args).run(.defaultEnv, CmdIo(stdin: .emptyStdin))
    }

    static func validateNativeEnable() throws {
        guard let owner, owner.state == .running else { throw EmbeddedWindowManagementError.notRunning }
        guard owner.grant?.isValid() == true else { throw EmbeddedWindowManagementError.accessRequired }
        guard owner.effects.hasAccessibility(false) else { throw EmbeddedWindowManagementError.accessibilityRequired }
    }

    static func nativeEnabledDidChange(_ enabled: Bool) { owner?.isEnabled = enabled }

    /// Never requires a grant: recovery remains available after expiry or revocation.
    public func stop() async throws {
        guard state != .stopped else { return }
        if state == .recoveryRequired {
            try await recoverWindows()
            return
        }
        guard ownsNamespace else { throw EmbeddedWindowManagementError.recoveryRequired }
        guard state != .stopping else { throw EmbeddedWindowManagementError.transitionInProgress }
        state = .stopping
        isEnabled = false
        EmbeddedMutationAccess.shared.authorize(nil)
        // Cleanup is an independent task: cancellation of the initiating UI/start
        // task must not cancel the AX barrier or interrupt restoration.
        let cleanup = Task { @MainActor in
            self.expiration?.cancel(); self.expiration = nil
            self.grant = nil
            EmbeddedMutationAccess.shared.authorize(nil)
            let pendingStartup = self.startup
            self.startup = nil
            pendingStartup?.cancel()
            _ = await pendingStartup?.result
            await self.effects.quiesce()
            do {
                try await self.effects.restore()
                await self.effects.finish()
                self.effects.releaseOwnership()
                self.ownsNamespace = false
                self.state = .stopped
                if Self.owner === self { Self.owner = nil }
            } catch {
                await self.effects.finish()
                self.effects.releaseOwnership()
                self.ownsNamespace = false
                self.state = .recoveryRequired
                throw error
            }
        }
        try await cleanup.value
    }

    /// Recovers a persisted journal after a process crash, even without a subscription.
    public func recoverWindows() async throws {
        guard state == .stopped || state == .recoveryRequired else {
            throw EmbeddedWindowManagementError.transitionInProgress
        }
        guard Self.owner == nil || Self.owner === self else {
            throw EmbeddedWindowManagementError.anotherInstanceIsRunning
        }
        guard effects.hasAccessibility(false) else {
            throw EmbeddedWindowManagementError.accessibilityRequired
        }
        try effects.acquireOwnership()
        ownsNamespace = true
        Self.owner = self
        state = .stopping
        do {
            try await effects.restore()
            await effects.finish()
            effects.releaseOwnership()
            ownsNamespace = false
            state = .stopped
            Self.owner = nil
        } catch {
            await effects.finish()
            effects.releaseOwnership()
            ownsNamespace = false
            state = .recoveryRequired
            throw error
        }
    }

    private func scheduleExpiration(_ grant: WindowManagementGrant) {
        expiration?.cancel()
        expiration = Task { [weak self] in
            // Recheck wall time after short waits so sleep and clock corrections
            // do not extend a subscription for the original full duration.
            while !Task.isCancelled, grant.isValid() {
                let seconds = min(30, max(0.001, grant.expiresAt.timeIntervalSinceNow))
                do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            }
            guard !Task.isCancelled, let self else { return }
            try? await self.stop()
        }
    }
}
