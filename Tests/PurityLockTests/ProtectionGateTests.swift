import XCTest
@testable import PurityLock

private final class GateMemoryStorage: PINStorage {
    var data: Data?
    var failWrites = false
    func read() throws -> Data? { data }
    func create(_ data: Data) throws {
        guard self.data == nil else { throw PINError.alreadySet }
        try update(data)
    }
    func update(_ data: Data) throws {
        if failWrites { throw PINError.corrupt }
        self.data = data
    }
}

final class ProtectionGateTests: XCTestCase {
    private func record(_ pin: String = "0042") throws -> Data {
        let vault = PINVault(storage: GateMemoryStorage())
        try vault.setPIN(pin)
        return try vault.migrationRecord()
    }
    func testMigrationCannotOverwriteAndWrongPINCannotPause() throws {
        let gate = ProtectionGate(storage: GateMemoryStorage())
        try gate.importRecordOnce(record())
        XCTAssertThrowsError(try gate.importRecordOnce(record("5678")))
        XCTAssertThrowsError(try gate.pause(pin: "5678"))
        XCTAssertFalse(gate.isPaused)
        try gate.pause(pin: "0042")
        XCTAssertTrue(gate.isPaused)
        gate.resume()
        XCTAssertFalse(gate.isPaused)
    }
    func testLockoutSurvivesServiceRestartButPauseDoesNot() throws {
        let storage = GateMemoryStorage()
        let gate = ProtectionGate(storage: storage)
        try gate.importRecordOnce(record())
        let now = Date()
        for _ in 0..<5 { XCTAssertThrowsError(try gate.pause(pin: "1111", now: now)) }
        let restarted = ProtectionGate(storage: storage)
        XCTAssertThrowsError(try restarted.pause(pin: "0042", now: now.addingTimeInterval(30)))
        XCTAssertFalse(restarted.isPaused)
        try restarted.pause(pin: "0042", now: now.addingTimeInterval(61))
        XCTAssertTrue(restarted.isPaused)
        XCTAssertFalse(ProtectionGate(storage: storage).isPaused)
    }
    func testMigrationPreservesExistingFailures() throws {
        let source = PINVault(storage: GateMemoryStorage())
        try source.setPIN("0042")
        let now = Date()
        for _ in 0..<5 { XCTAssertThrowsError(try source.verify("1111", now: now)) }
        let gate = ProtectionGate(storage: GateMemoryStorage())
        try gate.importRecordOnce(source.migrationRecord())
        XCTAssertThrowsError(try gate.pause(pin: "0042", now: now))
        XCTAssertFalse(gate.isPaused)
    }
    func testMissingCorruptOrUnwritableRecordCannotPause() throws {
        let storage = GateMemoryStorage(), gate = ProtectionGate(storage: GateMemoryStorage())
        XCTAssertThrowsError(try gate.pause(pin: "0042"))
        XCTAssertThrowsError(try gate.importRecordOnce(Data("bad".utf8)))
        XCTAssertFalse(gate.isPaused)
        let configured = ProtectionGate(storage: storage)
        try configured.importRecordOnce(record())
        storage.failWrites = true
        XCTAssertThrowsError(try configured.pause(pin: "0042"))
        XCTAssertFalse(configured.isPaused)
        storage.failWrites = false
        storage.data = Data("bad".utf8)
        XCTAssertThrowsError(try configured.pause(pin: "0042"))
        XCTAssertThrowsError(try configured.importRecordOnce(record()))
        XCTAssertFalse(configured.isPaused)
    }
    func testConcurrentAttemptsAreSerialized() throws {
        let gate = ProtectionGate(storage: GateMemoryStorage())
        try gate.importRecordOnce(record())
        let now = Date()
        DispatchQueue.concurrentPerform(iterations: 10) { _ in
            do { try gate.pause(pin: "1111", now: now); XCTFail("Wrong PIN accepted") }
            catch {}
        }
        XCTAssertThrowsError(try gate.pause(pin: "0042", now: now.addingTimeInterval(10)))
        XCTAssertFalse(gate.isPaused)
    }
    func testFileStoragePersistsAndRejectsBroadPermissions() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = try ProtectedPINStorage(directory: directory)
        let gate = ProtectionGate(storage: storage)
        try gate.importRecordOnce(record())
        try gate.pause(pin: "0042")
        let restarted = ProtectionGate(storage: try ProtectedPINStorage(directory: directory))
        XCTAssertTrue(try restarted.isConfigured())
        XCTAssertFalse(restarted.isPaused)
        try restarted.pause(pin: "0042")
        let file = directory.appendingPathComponent("pin.json")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        XCTAssertThrowsError(try storage.read())
        XCTAssertThrowsError(try storage.update(record()))
    }
    func testFileStorageRejectsSymlink() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = try ProtectedPINStorage(directory: directory)
        let target = directory.appendingPathComponent("target.json")
        try record().write(to: target)
        try FileManager.default.createSymbolicLink(at: directory.appendingPathComponent("pin.json"), withDestinationURL: target)
        XCTAssertThrowsError(try storage.read())
        XCTAssertThrowsError(try storage.create(record()))
    }
}
