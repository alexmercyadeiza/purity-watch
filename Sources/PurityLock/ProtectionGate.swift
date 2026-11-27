import Foundation

/// Mutations are serialized; a separate tiny lock keeps packet decisions fast
/// while PBKDF2 verification and durable lockout writes run in the control path.
public final class ProtectionGate: @unchecked Sendable {
    private let vault: PINVault
    private let control = NSLock()
    private let state = NSLock()
    private var paused = false
    public init(storage: any PINStorage) { vault = PINVault(storage: storage) }
    public var isPaused: Bool { state.withLock { paused } }
    public func isConfigured() throws -> Bool { try control.withLock { try vault.isConfigured() } }
    public func importRecordOnce(_ record: Data) throws {
        try control.withLock { try vault.importRecordOnce(record) }
    }
    public func pause(pin: String, now: Date = Date()) throws {
        try control.withLock {
            try vault.verify(pin, now: now)
            state.withLock { paused = true }
        }
    }
    public func resume() {
        control.withLock { state.withLock { paused = false } }
    }
    public func authorize(pin: String, now: Date = Date(), action: () throws -> Void) throws {
        try control.withLock {
            try vault.verify(pin, now: now)
            try action()
        }
    }
    // Pauses deliberately do not survive extension restarts or Mac restarts.
}
