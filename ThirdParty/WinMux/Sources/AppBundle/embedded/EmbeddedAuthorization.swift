import Foundation

/// The host verifies purchases or trial eligibility before supplying this grant.
/// This type deliberately performs no payment or receipt verification.
public struct WindowManagementGrant: Equatable, Sendable {
    public let expiresAt: Date
    public init(expiresAt: Date) { self.expiresAt = expiresAt }
    public func isValid(at date: Date = .now) -> Bool { expiresAt > date }
}

public enum EmbeddedWindowManagementError: Error, Equatable {
    case accessRequired
    case accessibilityRequired
    case transitionInProgress
    case anotherInstanceIsRunning
    case recoveryRequired
    case notRunning
}

/// AX writes run on per-application threads. Check at the write boundary as well
/// as the UI entry point, so a queued write cannot outlive its grant.
final class EmbeddedMutationAccess: @unchecked Sendable {
    static let shared = EmbeddedMutationAccess()
    private let lock = NSLock()
    private var grant: WindowManagementGrant?
    func authorize(_ grant: WindowManagementGrant?) {
        lock.lock(); defer { lock.unlock() }
        self.grant = grant
    }
    func permitsMutation(at date: Date = .now) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return grant?.isValid(at: date) == true
    }
}
