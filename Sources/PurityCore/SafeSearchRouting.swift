import Foundation
import Network

public enum SearchRouteDecision: Equatable { case unmanaged, allowed, blocked }

/// Only managed search hostnames are pinned to verified SafeSearch server IPs.
/// This prevents alternate DNS or a direct-IP connection from reaching ordinary
/// search servers with the same TLS hostname. It does not classify page content.
public struct SafeSearchRouting: Sendable {
    private struct Configuration: Decodable {
        let version: Int
        let groups: [Group]
    }
    private struct Group: Decodable {
        let name: String
        let hosts: [String]
        let addresses: [String]
    }
    private let routes: [String: Set<Data>]
    public init(data: Data) throws {
        let config = try JSONDecoder().decode(Configuration.self, from: data)
        guard config.version == 1, !config.groups.isEmpty else { throw PolicyError.invalidDomain("SafeSearch configuration version") }
        var routes: [String: Set<Data>] = [:]
        for group in config.groups {
            let addresses = group.addresses.compactMap(Self.addressBytes)
            guard !group.hosts.isEmpty, !addresses.isEmpty, addresses.count == group.addresses.count else {
                throw PolicyError.invalidDomain("SafeSearch addresses for \(group.name)")
            }
            for value in group.hosts {
                guard let host = DomainPolicy.normalize(value), routes[host] == nil else {
                    throw PolicyError.invalidDomain(value)
                }
                routes[host] = Set(addresses)
            }
        }
        self.routes = routes
    }
    public func decision(for hostname: String, remoteAddress: String?) -> SearchRouteDecision {
        guard let host = DomainPolicy.normalize(hostname), let allowed = routes[host] else { return .unmanaged }
        guard let remoteAddress, let address = Self.addressBytes(remoteAddress) else { return .blocked }
        return allowed.contains(address) ? .allowed : .blocked
    }
    private static func addressBytes(_ text: String) -> Data? {
        if let v4 = IPv4Address(text) { return v4.rawValue }
        if let v6 = IPv6Address(text) {
            let bytes = Array(v6.rawValue)
            if bytes.prefix(10).allSatisfy({ $0 == 0 }), bytes[10] == 255, bytes[11] == 255 {
                return Data(bytes.suffix(4))
            }
            return v6.rawValue
        }
        return nil
    }
}
