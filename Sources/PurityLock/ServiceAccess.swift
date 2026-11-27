import Foundation

public struct ServiceAccessFailure: LocalizedError {
    public let errorDescription: String?
    public init(_ message: String) { errorDescription = message }
}

/// Stores only service IDs, never domains supplied by an IPC client.
/// A missing record means the original strict defaults: every service blocked.
public final class ServiceAccess: @unchecked Sendable {
    private struct Record: Codable { let version: Int; let unlocked: [String] }
    private let storage: any PINStorage
    private let gate: ProtectionGate
    private let knownIDs: Set<String>
    private let control = NSLock()
    private let state = NSLock()
    private var unlocked = Set<String>()
    private var storageError: String?

    public init(storage: any PINStorage, gate: ProtectionGate, knownIDs: Set<String>) {
        self.storage = storage; self.gate = gate; self.knownIDs = knownIDs
        do {
            if let data = try storage.read() {
                let record = try JSONDecoder().decode(Record.self, from: data)
                guard record.version == 1, Set(record.unlocked).count == record.unlocked.count,
                      Set(record.unlocked).isSubset(of: knownIDs) else { throw PINError.corrupt }
                unlocked = Set(record.unlocked)
            }
        } catch { storageError = "Service settings could not be read. Extra service blocks remain on." }
    }
    public var unlockedIDs: Set<String> { state.withLock { unlocked } }
    public var error: String? { state.withLock { storageError } }

    public func setBlocked(_ blocked: Bool, serviceID: String, pin: String, now: Date = Date()) throws {
        try control.withLock {
            guard knownIDs.contains(serviceID) else { throw ServiceAccessFailure("Unknown or non-optional service.") }
            if let error { throw ServiceAccessFailure(error) }
            let save = {
                var next = self.unlockedIDs
                if blocked { next.remove(serviceID) } else { next.insert(serviceID) }
                let data = try JSONEncoder().encode(Record(version: 1, unlocked: next.sorted()))
                if try self.storage.read() == nil { try self.storage.create(data) }
                else { try self.storage.update(data) }
                // Publish only after durable storage succeeds.
                self.state.withLock { self.unlocked = next }
            }
            if blocked { try save() }
            else { try gate.authorize(pin: pin, now: now, action: save) }
        }
    }
}
