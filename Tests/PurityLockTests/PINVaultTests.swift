import XCTest
import Security
@testable import PurityLock

private final class MemoryStorage: PINStorage {
    var data: Data?
    var failWrites = false
    func read() throws -> Data? { data }
    func create(_ data: Data) throws {
        if self.data != nil { throw PINError.alreadySet }
        try update(data)
    }
    func update(_ data: Data) throws {
        if failWrites { throw PINError.storage(-1) }
        self.data = data
    }
}
final class PINVaultTests: XCTestCase {
    func testKeychainRoundTripAcrossVaultInstances() throws {
        let service = "dev.puritywatch.tests.\(UUID().uuidString)"
        defer {
            SecItemDelete([kSecClass as String: kSecClassGenericPassword,
                           kSecAttrService as String: service] as CFDictionary)
        }
        let vault = PINVault(storage: KeychainPINStorage(service: service))
        XCTAssertFalse(try vault.isConfigured())
        try vault.setPIN("0042")
        let restarted = PINVault(storage: KeychainPINStorage(service: service))
        XCTAssertTrue(try restarted.isConfigured())
        XCTAssertThrowsError(try restarted.verify("1234"))
        try restarted.verify("0042")
        try KeychainPINStorage(service: service).removeAfterMigration()
        XCTAssertFalse(try restarted.isConfigured())
    }
    func testPBKDF2KnownSHA256Vector() throws {
        let digest = try PINVault.derive("password", salt: Data("salt".utf8), rounds: 1)
        XCTAssertEqual(digest.map { String(format: "%02x", $0) }.joined(),
            "120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b")
    }
    func testSetupRejectsInvalidAndCannotOverwrite() throws {
        let storage = MemoryStorage(), vault = PINVault(storage: MemoryStorage())
        for pin in ["", "123", "12345", "１２３４", "12a4", " 123"] { XCTAssertThrowsError(try vault.setPIN(pin)) }
        let configured = PINVault(storage: storage)
        try configured.setPIN("0042")
        XCTAssertThrowsError(try configured.setPIN("1234"))
        try configured.verify("0042")
        XCTAssertThrowsError(try configured.verify("1234"))
    }
    func testLockoutSurvivesNewVaultAndCorrectPINCannotSkipIt() throws {
        let storage = MemoryStorage(), now = Date(timeIntervalSince1970: 1_000_000)
        let vault = PINVault(storage: storage)
        try vault.setPIN("0042")
        for _ in 0..<5 { XCTAssertThrowsError(try vault.verify("0000", now: now)) }
        let restarted = PINVault(storage: storage)
        XCTAssertThrowsError(try restarted.verify("0042", now: now.addingTimeInterval(59)))
        try restarted.verify("0042", now: now.addingTimeInterval(61))
        // A successful authentication resets the failure counter.
        XCTAssertThrowsError(try restarted.verify("0000", now: now.addingTimeInterval(62)))
        try restarted.verify("0042", now: now.addingTimeInterval(63))
    }
    func testRetryDelayIncreasesAndCaps() throws {
        let storage = MemoryStorage()
        let v = PINVault(storage: storage)
        try v.setPIN("0042")
        var now = Date(timeIntervalSince1970: 1_000_000)
        for attempt in 1...12 {
            do { try v.verify("0000", now: now); XCTFail("Wrong PIN accepted") }
            catch PINError.locked(let deadline) {
                XCTAssertEqual(deadline.timeIntervalSince(now), min(900, 60 * pow(2, Double(attempt - 5))))
                now = deadline.addingTimeInterval(1)
            } catch PINError.incorrect { XCTAssertLessThan(attempt, 5) }
        }
    }
    func testCorruptionAndWriteFailureNeverAuthorize() throws {
        let storage = MemoryStorage(), v = PINVault(storage: MemoryStorage())
        XCTAssertThrowsError(try v.verify("0042"))
        let vault = PINVault(storage: storage)
        try vault.setPIN("0042")
        storage.failWrites = true
        XCTAssertThrowsError(try vault.verify("0042"))
        storage.failWrites = false
        storage.data = Data("broken".utf8)
        XCTAssertThrowsError(try vault.isConfigured())
        XCTAssertThrowsError(try vault.setPIN("0000"))
        XCTAssertThrowsError(try vault.verify("0042"))
    }
    func testSamePINUsesUniqueSalt() throws {
        let a = MemoryStorage(), b = MemoryStorage()
        try PINVault(storage: a).setPIN("0042")
        try PINVault(storage: b).setPIN("0042")
        XCTAssertNotEqual(a.data, b.data)
    }
}
