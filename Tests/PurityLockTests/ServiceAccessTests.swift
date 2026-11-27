import XCTest
@testable import PurityLock

private final class ServiceTestStorage: PINStorage {
    var data: Data?
    var failWrites = false
    func read() throws -> Data? { data }
    func create(_ data: Data) throws {
        guard self.data == nil else { throw PINError.alreadySet }
        try update(data)
    }
    func update(_ data: Data) throws {
        if failWrites { throw PINError.storage(-1) }
        self.data = data
    }
}

final class ServiceAccessTests: XCTestCase {
    private func gate() throws -> ProtectionGate {
        let pin = ServiceTestStorage()
        try PINVault(storage: pin).setPIN("0042")
        return ProtectionGate(storage: pin)
    }
    func testUnlockIsScopedAndPersistsAcrossRestart() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = try ProtectedPINStorage(directory: root, filename: "services.json")
        let gate = try gate()
        let access = ServiceAccess(storage: storage, gate: gate, knownIDs: ["youtube", "reddit"])
        XCTAssertEqual(access.unlockedIDs, [])
        try access.setBlocked(false, serviceID: "youtube", pin: "0042")
        XCTAssertEqual(access.unlockedIDs, ["youtube"])
        XCTAssertFalse(gate.isPaused)
        let restarted = ServiceAccess(storage: try ProtectedPINStorage(directory: root, filename: "services.json"),
            gate: gate, knownIDs: ["youtube", "reddit"])
        XCTAssertEqual(restarted.unlockedIDs, ["youtube"])
        try restarted.setBlocked(true, serviceID: "youtube", pin: "")
        XCTAssertEqual(restarted.unlockedIDs, [])
    }
    func testPINRequiredForEveryUnlockAndSharedLockout() throws {
        let gate = try gate(), now = Date()
        let access = ServiceAccess(storage: ServiceTestStorage(), gate: gate, knownIDs: ["youtube", "reddit"])
        try access.setBlocked(false, serviceID: "youtube", pin: "0042", now: now)
        XCTAssertThrowsError(try access.setBlocked(false, serviceID: "reddit", pin: ""))
        for _ in 0..<5 { XCTAssertThrowsError(try access.setBlocked(false, serviceID: "reddit", pin: "1111", now: now)) }
        XCTAssertThrowsError(try gate.pause(pin: "0042", now: now.addingTimeInterval(1)))
        XCTAssertThrowsError(try access.setBlocked(false, serviceID: "reddit", pin: "0042", now: now.addingTimeInterval(1)))
        XCTAssertEqual(access.unlockedIDs, ["youtube"])
        // Increasing protection is allowed even during PIN lockout.
        try access.setBlocked(true, serviceID: "youtube", pin: "", now: now)
        XCTAssertEqual(access.unlockedIDs, [])
        try access.setBlocked(false, serviceID: "reddit", pin: "0042", now: now.addingTimeInterval(61))
        XCTAssertEqual(access.unlockedIDs, ["reddit"])
    }
    func testFailedWriteDoesNotChangeLiveChoice() throws {
        let storage = ServiceTestStorage()
        let access = ServiceAccess(storage: storage, gate: try gate(), knownIDs: ["youtube"])
        storage.failWrites = true
        XCTAssertThrowsError(try access.setBlocked(false, serviceID: "youtube", pin: "0042"))
        XCTAssertEqual(access.unlockedIDs, [])
        storage.failWrites = false
        try access.setBlocked(false, serviceID: "youtube", pin: "0042")
        storage.failWrites = true
        XCTAssertThrowsError(try access.setBlocked(true, serviceID: "youtube", pin: ""))
        XCTAssertEqual(access.unlockedIDs, ["youtube"])
    }
    func testUnknownServiceOrArbitraryDomainCannotBeUnlocked() throws {
        let storage = ServiceTestStorage()
        let access = ServiceAccess(storage: storage, gate: try gate(), knownIDs: ["youtube"])
        for id in ["adult-services", "porn.example", "*", "", "../pin.json"] {
            XCTAssertThrowsError(try access.setBlocked(false, serviceID: id, pin: "0042"))
        }
        XCTAssertNil(storage.data)
        XCTAssertEqual(access.unlockedIDs, [])
    }
    func testInvalidSavedSettingsFailClosed() throws {
        for record in ["broken", "{\"version\":2,\"unlocked\":[\"youtube\"]}",
                       "{\"version\":1,\"unlocked\":[\"arbitrary\"]}",
                       "{\"version\":1,\"unlocked\":[\"youtube\",\"youtube\"]}"] {
            let storage = ServiceTestStorage(); storage.data = Data(record.utf8)
            let access = ServiceAccess(storage: storage, gate: try gate(), knownIDs: ["youtube"])
            XCTAssertNotNil(access.error)
            XCTAssertEqual(access.unlockedIDs, [])
            XCTAssertThrowsError(try access.setBlocked(false, serviceID: "youtube", pin: "0042"))
        }
    }
}
