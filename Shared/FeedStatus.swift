import Foundation

@objc(PurityWatchFeedService) protocol FeedServiceProtocol {
    func status(reply: @escaping (Data) -> Void)
    func protectionStatus(reply: @escaping (Data) -> Void)
    func importPINRecord(_ record: Data, reply: @escaping (String?) -> Void)
    func pauseProtection(_ pin: String, reply: @escaping (String?) -> Void)
    func setServiceBlocked(_ serviceID: String, blocked: Bool, pin: String, reply: @escaping (String?) -> Void)
    func resumeProtection(reply: @escaping () -> Void)
    func checkNow(reply: @escaping () -> Void)
}

struct FeedStatus: Codable {
    struct Source: Codable {
        let name: String
        let count: Int
        let published: Date
        let checked: Date?
        let error: String?
    }
    let running: Bool
    let updating: Bool
    let mergedCount: Int
    let sources: [Source]
    let nextCheck: Date?
    let manualCheckAvailableAt: Date
    let storageError: String?
}

enum FeedIPC {
    // Distinct names prevent old/new extension jobs competing for the same
    // launchd endpoint during replacement. Resolve the signed bundle's value.
    static let service: String = {
        let bundle: Bundle
        if Bundle.main.bundleIdentifier == "dev.puritywatch.mac.filter" { bundle = .main }
        else {
            let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Library/SystemExtensions/dev.puritywatch.mac.filter.systemextension")
            guard let embedded = Bundle(url: url) else { preconditionFailure("Missing embedded filter") }
            bundle = embedded
        }
        guard let info = bundle.object(forInfoDictionaryKey: "NetworkExtension") as? [String: Any],
              let name = info["NEMachServiceName"] as? String else { preconditionFailure("Missing feed status service") }
        return name
    }()
    static func requirement(_ identifier: String) -> String {
        guard let team = Bundle.main.object(forInfoDictionaryKey: "PurityWatchSigningTeam") as? String,
              team.count == 10, team.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) }) else {
            preconditionFailure("Build with a valid DEVELOPMENT_TEAM")
        }
        return "anchor apple generic and identifier \"\(identifier)\" and certificate leaf[subject.OU] = \"\(team)\""
    }
}

struct ProtectionStatus: Codable {
    let configured: Bool
    let paused: Bool
    let error: String?
    var unlockedServices: [String] = []
    var serviceError: String? = nil
}
