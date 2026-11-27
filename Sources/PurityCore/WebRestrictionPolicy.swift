import Foundation

/// Domain rules include subdomains; exact search-host rules intentionally do not.
/// For example, blocking www.google.com must not also block accounts.google.com.
public struct WebRestrictionPolicy: Sendable {
    private let domainPolicy: DomainPolicy
    private let exactHosts: Set<String>
    public init(domainRules: String, exactHosts: String) throws {
        domainPolicy = try DomainPolicy(text: domainRules)
        self.exactHosts = Set(try DomainPolicy(text: exactHosts).domains)
    }
    public func matchingRule(for hostname: String) -> String? {
        guard let normalized = DomainPolicy.normalize(hostname) else { return nil }
        if exactHosts.contains(normalized) { return normalized }
        return domainPolicy.matchingRule(for: normalized)
    }
}
