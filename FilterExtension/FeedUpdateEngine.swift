import Foundation
import os

/// All mutable update state belongs to this queue, separate from flow decisions.
final class FeedUpdateEngine {
    private let queue = DispatchQueue(label: "dev.puritywatch.feeds", qos: .utility)
    private let store: FeedStore
    private let statusLock = NSLock()
    private var statusData = Data()
    private var records: [FeedRecord]
    private let seed: [String]
    private let apply: ([String]) throws -> Void
    private var timer: DispatchSourceTimer?
    private var downloader: FeedDownloader?
    private var errors: [AdultFeed: String] = [:]
    private var retries: [AdultFeed: Date] = [:]
    private var storageError: String?
    private var count = 0
    private var running = false
    private var updating = false
    private var lastManual = Date.distantPast
    private let logger = Logger(subsystem: "dev.puritywatch.mac.filter", category: "updates")

    init(bundled: [FeedRecord], seed: [String], apply: @escaping ([String]) throws -> Void) throws {
        self.seed = seed; self.apply = apply
        let directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                     appropriateFor: nil, create: true)
            .appendingPathComponent("PurityWatch/Feeds", isDirectory: true)
        store = FeedStore(directory: directory)
        records = bundled
        if let saved = try? store.load() {
            // Never roll back a newer bundled feed on application upgrade.
            records = bundled.map { base in
                let cached = saved.records.first { $0.source == base.source }!
                return cached.published >= base.published ? cached : base
            }
        } else if FileManager.default.fileExists(atPath: store.currentURL.path) {
            storageError = "Saved lists could not be read. Bundled protection is active while updates retry."
        }
        let merged = FeedSnapshot.mergedDomains(records.map(\.domains) + [seed])
        try apply(merged); count = merged.count
        publishStatus()
        logger.notice("Loaded \(merged.count) merged adult rules; feed cache: \(directory.path, privacy: .public)")
    }

    func start() {
        queue.async {
            self.running = true
            self.publishStatus()
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now(), repeating: 15 * 60, leeway: .seconds(30))
            self.configureTimer(timer)
            self.timer = timer; timer.resume()
        }
    }
    private func configureTimer(_ timer: DispatchSourceTimer) {
        timer.setEventHandler { [weak self] in self?.check(force: false) }
    }
    func stop() {
        queue.async {
            self.running = false; self.timer?.cancel(); self.timer = nil
            self.downloader?.cancel(); self.downloader = nil
            self.publishStatus()
        }
    }
    func checkNow() {
        queue.async {
            guard Date().timeIntervalSince(self.lastManual) >= 300, !self.updating else { return }
            self.lastManual = Date(); self.check(force: true)
        }
    }
    private func due(_ record: FeedRecord) -> Date {
        retries[record.source] ?? record.checked.addingTimeInterval(24 * 60 * 60)
    }
    private func check(force: Bool) {
        guard running, !updating else { return }
        let feeds = records.filter { force || due($0) <= Date() }.map(\.source)
        guard !feeds.isEmpty else { return }
        updating = true
        fetch(feeds)
    }
    private func fetch(_ remaining: [AdultFeed]) {
        guard running, let source = remaining.first else { updating = false; publishStatus(); return }
        publishStatus()
        logger.notice("Checking \(source.title, privacy: .public) feed")
        let download = FeedDownloader(source: source) { [weak self] result in
            guard let self else { return }
            self.queue.async {
                guard self.running else { self.updating = false; return }
                do {
                    let candidate = try FeedParser.parse(result.get(), source: source)
                    let previous = self.records.first { $0.source == source }!
                    try FeedParser.validateReplacement(candidate, previous: previous)
                    let replacement = self.records.map { $0.source == source ? candidate : $0 }
                    let merged = FeedSnapshot.mergedDomains(replacement.map(\.domains) + [self.seed])
                    // Persist before publishing. A failed write never replaces live rules.
                    try self.store.save(FeedSnapshot(records: replacement))
                    try self.apply(merged)
                    self.records = replacement; self.count = merged.count
                    self.errors[source] = nil; self.retries[source] = nil; self.storageError = nil
                    self.logger.notice("Applied \(source.title, privacy: .public): \(candidate.domains.count) source entries, \(merged.count) unique effective adult rules")
                } catch {
                    self.errors[source] = error.localizedDescription
                    self.retries[source] = Date().addingTimeInterval(3600)
                    self.logger.error("Update retained previous \(source.title, privacy: .public) list: \(error.localizedDescription, privacy: .public)")
                }
                self.downloader = nil
                self.fetch(Array(remaining.dropFirst()))
            }
        }
        downloader = download; download.start()
    }
    private func publishStatus() {
        let status = FeedStatus(running: running, updating: updating, mergedCount: count,
            sources: records.map {
                FeedStatus.Source(name: $0.source.title, count: $0.domains.count, published: $0.published,
                    checked: $0.checked > Date(timeIntervalSince1970: 0) ? $0.checked : nil,
                    error: errors[$0.source])
            }, nextCheck: records.map { due($0) }.min(),
            manualCheckAvailableAt: lastManual.addingTimeInterval(300), storageError: storageError)
        let data = (try? JSONEncoder().encode(status)) ?? Data()
        statusLock.withLock { statusData = data }
    }
    func status(_ reply: @escaping (Data) -> Void) {
        reply(statusLock.withLock { statusData })
    }
}

final class FeedService: NSObject, FeedServiceProtocol, NSXPCListenerDelegate {
    static let shared = FeedService()
    private let lock = NSLock()
    private var engine: FeedUpdateEngine?
    private let listener = NSXPCListener(machServiceName: FeedIPC.service)
    func start() {
        listener.delegate = self
        listener.setConnectionCodeSigningRequirement(FeedIPC.requirement("dev.puritywatch.mac"))
        listener.resume()
    }
    func attach(_ engine: FeedUpdateEngine?) { lock.withLock { self.engine = engine } }
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: FeedServiceProtocol.self)
        connection.exportedObject = self
        connection.resume()
        return true
    }
    func status(reply: @escaping (Data) -> Void) {
        guard let engine = lock.withLock({ engine }) else { reply(Data()); return }
        engine.status(reply)
    }
    func protectionStatus(reply: @escaping (Data) -> Void) { ProtectionService.shared.status(reply) }
    func importPINRecord(_ record: Data, reply: @escaping (String?) -> Void) {
        ProtectionService.shared.importRecord(record, reply: reply)
    }
    func pauseProtection(_ pin: String, reply: @escaping (String?) -> Void) {
        ProtectionService.shared.pause(pin, reply: reply)
    }
    func setServiceBlocked(_ serviceID: String, blocked: Bool, pin: String, reply: @escaping (String?) -> Void) {
        ProtectionService.shared.setServiceBlocked(serviceID, blocked: blocked, pin: pin, reply: reply)
    }
    func resumeProtection(reply: @escaping () -> Void) { ProtectionService.shared.resume(reply: reply) }
    func checkNow(reply: @escaping () -> Void) { lock.withLock { engine }?.checkNow(); reply() }
}
