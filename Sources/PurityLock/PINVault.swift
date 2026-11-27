import Foundation
import Security
import CommonCrypto

public protocol PINStorage {
    func read() throws -> Data?
    func create(_ data: Data) throws
    func update(_ data: Data) throws
}

public enum PINError: LocalizedError {
    case invalidFormat, alreadySet, missing, incorrect, locked(Date), corrupt, storage(OSStatus)
    public var errorDescription: String? {
        switch self {
        case .invalidFormat: return "Enter exactly four digits (0–9)."
        case .alreadySet: return "A PIN is already set. It cannot be replaced without verification."
        case .missing: return "Set your PIN first."
        case .incorrect: return "Incorrect PIN. Protection stays on."
        case .locked(let date): return "Too many attempts. Try again after \(date.formatted(date: .omitted, time: .standard)). Protection stays on."
        case .corrupt: return "The PIN record could not be read. Deactivation is locked."
        case .storage(let code): return "Keychain is unavailable (\(code)). Deactivation is locked."
        }
    }
}

public struct KeychainPINStorage: PINStorage {
    private let service: String
    public init(service: String = "dev.puritywatch.mac.pin") { self.service = service }
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service, kSecAttrAccount as String: "protection-pin-v1"]
    }
    public func read() throws -> Data? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let result = SecItemCopyMatching(q as CFDictionary, &value)
        if result == errSecItemNotFound { return nil }
        guard result == errSecSuccess else { throw PINError.storage(result) }
        guard let data = value as? Data else { throw PINError.corrupt }
        return data
    }
    public func create(_ data: Data) throws {
        var q = query
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let result = SecItemAdd(q as CFDictionary, nil)
        if result == errSecDuplicateItem { throw PINError.alreadySet }
        guard result == errSecSuccess else { throw PINError.storage(result) }
    }
    /// Called by the app only after the authenticated provider confirms its
    /// durable authoritative record. Avoid leaving a user-owned verifier behind.
    public func removeAfterMigration() throws {
        let result = SecItemDelete(query as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else { throw PINError.storage(result) }
    }
    public func update(_ data: Data) throws {
        let result = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        guard result == errSecSuccess else { throw PINError.storage(result) }
    }
}

/// All verification failures and lockout deadlines are persisted before returning.
/// No plaintext PIN, default PIN, reset shortcut, or session-wide unlock is stored.
public final class PINVault {
    private struct Record: Codable {
        var version = 1
        var salt: Data
        var digest: Data
        var failures = 0
        var lockedUntil: Date?
    }
    private let storage: any PINStorage
    public init(storage: any PINStorage = KeychainPINStorage()) { self.storage = storage }
    public static func valid(_ pin: String) -> Bool {
        pin.utf8.count == 4 && pin.utf8.allSatisfy { (48...57).contains($0) }
    }
    private func record() throws -> Record? {
        guard let data = try storage.read() else { return nil }
        guard let r = try? JSONDecoder().decode(Record.self, from: data),
              r.version == 1, r.salt.count == 32, r.digest.count == 32, r.failures >= 0, r.failures <= 30 else {
            throw PINError.corrupt
        }
        return r
    }
    /// Used only for one-time, authenticated app-to-provider migration.
    /// Never log this verifier or expose it through the provider's IPC interface.
    public func migrationRecord() throws -> Data {
        guard let r = try record() else { throw PINError.missing }
        return try JSONEncoder().encode(r)
    }
    public func importRecordOnce(_ data: Data) throws {
        guard data.count <= 4096,
              let r = try? JSONDecoder().decode(Record.self, from: data),
              r.version == 1, r.salt.count == 32, r.digest.count == 32,
              (0...30).contains(r.failures) else { throw PINError.corrupt }
        guard try record() == nil else { throw PINError.alreadySet }
        try storage.create(JSONEncoder().encode(r))
    }
    public func isConfigured() throws -> Bool { try record() != nil }
    public func setPIN(_ pin: String) throws {
        guard Self.valid(pin) else { throw PINError.invalidFormat }
        guard try record() == nil else { throw PINError.alreadySet }
        var salt = Data(count: 32)
        let result = salt.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, $0.count, $0.baseAddress!) }
        guard result == errSecSuccess else { throw PINError.storage(result) }
        let r = Record(salt: salt, digest: try Self.derive(pin, salt: salt))
        try storage.create(JSONEncoder().encode(r))
    }
    public func verify(_ pin: String, now: Date = Date()) throws {
        guard var r = try record() else { throw PINError.missing }
        if let deadline = r.lockedUntil, now < deadline { throw PINError.locked(deadline) }
        guard Self.valid(pin) else { throw PINError.invalidFormat }
        let candidate = try Self.derive(pin, salt: r.salt)
        let difference = zip(candidate, r.digest).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) }
        if difference == 0 {
            r.failures = 0
            r.lockedUntil = nil
            try storage.update(JSONEncoder().encode(r))
            return
        }
        r.failures = min(r.failures + 1, 30)
        if r.failures >= 5 {
            r.lockedUntil = now.addingTimeInterval(min(900, 60 * pow(2, Double(r.failures - 5))))
        }
        try storage.update(JSONEncoder().encode(r))
        if let deadline = r.lockedUntil { throw PINError.locked(deadline) }
        throw PINError.incorrect
    }
    static func derive(_ pin: String, salt: Data, rounds: UInt32 = 120_000) throws -> Data {
        var output = Data(count: 32)
        let result = output.withUnsafeMutableBytes { out in
            salt.withUnsafeBytes { saltBytes in
                pin.withCString { password in
                    CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), password, pin.utf8.count,
                        saltBytes.bindMemory(to: UInt8.self).baseAddress!, salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds,
                        out.bindMemory(to: UInt8.self).baseAddress!, out.count)
                }
            }
        }
        guard result == kCCSuccess else { throw PINError.corrupt }
        return output
    }
}
