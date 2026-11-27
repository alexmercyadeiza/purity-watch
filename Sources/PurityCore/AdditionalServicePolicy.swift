import Foundation

/// Additional service exceptions never override the independent adult policy.
public struct AdditionalServicePolicy: Sendable {
    private let policies: [(id: String, policy: DomainPolicy)]
    public init(services: [String: [String]]) throws {
        policies = try services.sorted { $0.key < $1.key }.map {
            (id: $0.key, policy: try DomainPolicy(text: $0.value.joined(separator: "\n")))
        }
    }
    public func blockedService(for hostname: String, unlocked: Set<String>) -> String? {
        policies.first { !unlocked.contains($0.id) && $0.policy.matchingRule(for: hostname) != nil }?.id
    }
}
