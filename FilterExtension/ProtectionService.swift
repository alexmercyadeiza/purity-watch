import Foundation
import Security

final class ProtectionService {
    static let shared = ProtectionService()
    private let queue = DispatchQueue(label: "dev.puritywatch.protection")
    private let gate: ProtectionGate?
    private let services: ServiceAccess?
    private let startupError: String?
    private init() {
        do {
            guard geteuid() == 0 else { throw PINError.storage(errSecAuthFailed) }
            let directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                appropriateFor: nil, create: true).appendingPathComponent("PurityWatch/Protection", isDirectory: true)
            let gate = ProtectionGate(storage: try ProtectedPINStorage(directory: directory))
            let serviceStorage = try ProtectedPINStorage(directory: directory, filename: "services.json")
            self.gate = gate
            services = ServiceAccess(storage: serviceStorage, gate: gate, knownIDs: ServiceCatalog.optionalIDs)
            startupError = nil
        } catch { gate = nil; services = nil; startupError = "Protected PIN storage is unavailable. Pausing is locked." }
    }
    var unlockedServices: Set<String> { services?.unlockedIDs ?? [] }
    var isPaused: Bool { gate?.isPaused ?? false }
    func resume() { gate?.resume() }
    func status(_ reply: @escaping (Data) -> Void) {
        queue.async {
            let status: ProtectionStatus
            do {
                let configured = try self.gate?.isConfigured() ?? false
                if !configured { self.resume() }
                status = ProtectionStatus(configured: configured, paused: self.isPaused, error: self.startupError,
                    unlockedServices: self.unlockedServices.sorted(), serviceError: self.services?.error)
            } catch {
                self.resume()
                status = ProtectionStatus(configured: false, paused: false,
                    error: "Protected PIN storage could not be verified. Pausing is locked.")
            }
            reply((try? JSONEncoder().encode(status)) ?? Data())
        }
    }
    func importRecord(_ data: Data, reply: @escaping (String?) -> Void) {
        queue.async {
            do {
                guard let gate = self.gate else { throw PINError.storage(errSecIO) }
                try gate.importRecordOnce(data)
                reply(nil)
            } catch { reply(error.localizedDescription) }
        }
    }
    func pause(_ pin: String, reply: @escaping (String?) -> Void) {
        queue.async {
            do {
                guard let gate = self.gate else { throw PINError.storage(errSecIO) }
                try gate.pause(pin: pin)
                reply(nil)
            } catch { reply(error.localizedDescription) }
        }
    }
    func setServiceBlocked(_ serviceID: String, blocked: Bool, pin: String, reply: @escaping (String?) -> Void) {
        queue.async {
            do {
                guard let services = self.services else { throw PINError.storage(errSecIO) }
                try services.setBlocked(blocked, serviceID: serviceID, pin: pin)
                reply(nil)
            } catch { reply(error.localizedDescription) }
        }
    }
    func resume(reply: @escaping () -> Void) {
        queue.async { self.resume(); reply() }
    }
}
