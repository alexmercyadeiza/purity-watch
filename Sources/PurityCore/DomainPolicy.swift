import Foundation

public enum PolicyError: Error, CustomStringConvertible {
    case invalidDomain(String)
    public var description: String {
        switch self { case .invalidDomain(let value): "Invalid domain: \(value)" }
    }
}

/// Rules are DNS names, never URLs, IP addresses or wildcards. A rule includes subdomains.
public struct DomainPolicy: Sendable {
    public let domains: [String]
    private let domainSet: Set<String>
    public init(text: String) throws {
        var rules = Set<String>()
        for line in text.components(separatedBy: .newlines) {
            let value = line.components(separatedBy: "#")[0].trimmingCharacters(in: .whitespaces)
            if value.isEmpty { continue }
            guard let domain = Self.normalizeRule(value) else { throw PolicyError.invalidDomain(value) }
            rules.insert(domain)
        }
        domains = rules.sorted()
        domainSet = rules
    }

    public func matchingRule(for hostname: String) -> String? {
        guard var candidate = Self.normalize(hostname) else { return nil }
        while true {
            if domainSet.contains(candidate) { return candidate }
            guard let dot = candidate.firstIndex(of: ".") else { return nil }
            candidate = String(candidate[candidate.index(after: dot)...])
        }
    }

    /// OISD explicitly blocks four adult-oriented top-level domains. Never
    /// accept arbitrary single-label rules (such as com) from an upstream feed.
    public static func normalizeRule(_ input: String) -> String? {
        let lower = input.lowercased()
        if ["adult", "porn", "sex", "xxx"].contains(lower) { return lower }
        return normalize(input)
    }

    public static func normalize(_ input: String) -> String? {
        var host = input.lowercased()
        if host.hasSuffix(".") { host.removeLast() }
        guard host.utf8.count <= 253, host.unicodeScalars.allSatisfy({ $0.isASCII }) else { return nil }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, labels.last!.contains(where: { $0.isLetter }) else { return nil }
        for label in labels {
            guard !label.isEmpty, label.utf8.count <= 63,
                  label.first != "-", label.last != "-",
                  label.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 })
            else { return nil }
        }
        return host
    }
}
