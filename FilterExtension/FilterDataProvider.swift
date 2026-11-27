import Foundation
import Network
import NetworkExtension
import os

final class FilterDataProvider: NEFilterDataProvider {
    private let policyLock = NSLock()
    private var updater: FeedUpdateEngine?
    private var policy: WebRestrictionPolicy?
    private var additionalPolicy: AdditionalServicePolicy?
    private var searchRouting: SafeSearchRouting?
    private let logger = Logger(subsystem: "dev.puritywatch.mac.filter", category: "enforcement")

    override func startFilter(completionHandler: @escaping (Error?) -> Void) {
        ProtectionService.shared.resume()
        do {
            guard let url = Bundle.main.url(forResource: "blocked-domains", withExtension: "txt") else {
                throw NSError(domain: "PurityWatch", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "Bundled domain list is missing."])
            }
            let seed = try DomainPolicy(text: String(contentsOf: url, encoding: .utf8))
            guard let expandedURL = Bundle.main.url(forResource: "nsfw-domains", withExtension: "txt") else {
                throw NSError(domain: "PurityWatch", code: 4, userInfo: [NSLocalizedDescriptionKey: "Expanded domain list is missing."])
            }
            guard let oisdURL = Bundle.main.url(forResource: "oisd-nsfw", withExtension: "txt") else {
                throw FeedFailure("Bundled OISD list is missing.")
            }
            let bundled = try [(AdultFeed.hagezi, expandedURL), (AdultFeed.oisd, oisdURL)].map { source, url in
                let parsed = try FeedParser.parse(Data(contentsOf: url), source: source)
                return FeedRecord(source: source, published: parsed.published, checked: .distantPast, domains: parsed.domains)
            }
            guard let serviceURL = Bundle.main.url(forResource: "restricted-services", withExtension: "txt"),
                  let searchURL = Bundle.main.url(forResource: "restricted-search-hosts", withExtension: "txt") else {
                throw NSError(domain: "PurityWatch", code: 5, userInfo: [NSLocalizedDescriptionKey: "Strict service policy is missing."])
            }
            let inventory = try DomainPolicy(text: String(contentsOf: serviceURL, encoding: .utf8))
            guard Set(inventory.domains) == Set(ServiceCatalog.all.flatMap(\.domains)) else {
                throw ServiceAccessFailure("Service inventory does not match the visible catalog.")
            }
            let serviceRules = ServiceCatalog.permanentDomains.joined(separator: "\n")
            let additional = try AdditionalServicePolicy(services: Dictionary(uniqueKeysWithValues:
                ServiceCatalog.optional.map { ($0.id, $0.domains) }))
            policyLock.withLock { additionalPolicy = additional }
            let searchRules = try String(contentsOf: searchURL, encoding: .utf8)
            guard let routingURL = Bundle.main.url(forResource: "safe-search-routing", withExtension: "json") else {
                throw NSError(domain: "PurityWatch", code: 6, userInfo: [NSLocalizedDescriptionKey: "SafeSearch routing policy is missing."])
            }
            let routing = try SafeSearchRouting(data: Data(contentsOf: routingURL))
            policyLock.withLock { searchRouting = routing }
            let engine = try FeedUpdateEngine(bundled: bundled, seed: seed.domains) { [weak self] domains in
                let next = try WebRestrictionPolicy(domainRules: domains.joined(separator: "\n") + "\n" + serviceRules,
                                                   exactHosts: searchRules)
                self?.policyLock.withLock { self?.policy = next }
            }
            updater = engine
            FeedService.shared.attach(engine)
            logger.notice("Loaded automatic HaGeZi + OISD updates and enforced SafeSearch (policy 16)")
            // Evaluate each connection in the provider; the policy is not limited
            // by the 1000-entry NEFilterSettings network-rule array.
            apply(NEFilterSettings(rules: [], defaultAction: .filterData),
                  completionHandler: { error in
                      if error == nil { engine.start() }
                      completionHandler(error)
                  })
        } catch {
            logger.error("Filter startup failed: \(error.localizedDescription, privacy: .public)")
            completionHandler(error)
        }
    }

    override func stopFilter(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        updater?.stop(); FeedService.shared.attach(nil); updater = nil
        completionHandler()
    }

    override func handleNewFlow(_ flow: NEFilterFlow) -> NEFilterNewFlowVerdict {
        guard policyLock.withLock({ policy != nil && searchRouting != nil && additionalPolicy != nil }) else { return .drop() }
        if ProtectionService.shared.isPaused { return .allow() }
        let hostname = (flow as? NEFilterSocketFlow)?.remoteHostname
        if let hostname {
            if shouldBlock(hostname, flow: flow) { return .drop() }
        }
        guard let socket = flow as? NEFilterSocketFlow else { return .allow() }
        if case let .hostPort(_, port) = socket.remoteFlowEndpoint, socket.socketProtocol == 17, port.rawValue == 443 {
            // Force all QUIC connections to fall back to inspectable TCP/TLS,
            // including connections with a supplied (potentially different) hostname.
            return .drop()
        }
        guard socket.socketProtocol == 6, flow.direction == .outbound else { return .allow() }
        return .filterDataVerdict(withFilterInbound: false, peekInboundBytes: 0,
                                  filterOutbound: true, peekOutboundBytes: 4096)
    }

    override func handleOutboundData(from flow: NEFilterFlow, readBytesStartOffset offset: Int, readBytes: Data) -> NEFilterDataVerdict {
        guard policyLock.withLock({ policy != nil && searchRouting != nil && additionalPolicy != nil }) else { return .drop() }
        if ProtectionService.shared.isPaused { return .allow() }
        guard offset == 0 else {
            logger.error("Rejected unexpected inspection offset: \(offset)")
            return .drop()
        }
        switch ConnectionHostname.inspect(readBytes) {
        case .hostname(let hostname):
            if shouldBlock(hostname, flow: flow) { return .drop() }
            return .allow()
        case .needMore:
            guard readBytes.count < 65536 else { return .drop() }
            return NEFilterDataVerdict(passBytes: 0, peekBytes: min(readBytes.count + 4096, 65536))
        case .malformed:
            logger.error("Rejected malformed initial connection header")
            return .drop()
        case .unrecognized: return .allow()
        }
    }

    private func shouldBlock(_ hostname: String, flow: NEFilterFlow) -> Bool {
        var address: String?
        if let socket = flow as? NEFilterSocketFlow,
           case let .hostPort(host, _) = socket.remoteFlowEndpoint {
            address = host.debugDescription
        }
        let (policy, searchRouting, additional) = policyLock.withLock { (self.policy, self.searchRouting, self.additionalPolicy) }
        switch searchRouting?.decision(for: hostname, remoteAddress: address) {
        case .blocked:
            logger.notice("Blocked unrestricted search route: \(hostname, privacy: .public)")
            return true
        case .allowed: return false
        default: break
        }
        if let rule = policy?.matchingRule(for: hostname) {
            logger.notice("Blocked hostname by rule: \(rule, privacy: .public)")
            return true
        }
        if let service = additional?.blockedService(for: hostname, unlocked: ProtectionService.shared.unlockedServices) {
            logger.notice("Blocked optional service: \(service, privacy: .public)")
            return true
        }
        return false
    }
}
