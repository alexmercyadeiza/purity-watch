import XCTest
@testable import PurityStatus
import PurityCore

final class ServiceCatalogTests: XCTestCase {
    func testEveryExtraRuleIsVisibleExactlyOnce() throws {
        let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let text = try String(contentsOf: project.appendingPathComponent("Config/restricted-services.txt"), encoding: .utf8)
        let inventory = try DomainPolicy(text: text)
        let displayed = ServiceCatalog.all.flatMap(\.domains)
        XCTAssertEqual(Set(displayed), Set(inventory.domains))
        XCTAssertEqual(displayed.count, Set(displayed).count)
        XCTAssertEqual(ServiceCatalog.all.count, Set(ServiceCatalog.all.map(\.id)).count)
    }
    func testUnlockYouTubeIncludesDeliveryDomainsButNotOtherServices() throws {
        let policy = try AdditionalServicePolicy(services: Dictionary(uniqueKeysWithValues:
            ServiceCatalog.optional.map { ($0.id, $0.domains) }))
        for host in ["www.youtube.com", "youtu.be", "www.youtube-nocookie.com", "rr1.googlevideo.com", "i.ytimg.com"] {
            XCTAssertEqual(policy.blockedService(for: host, unlocked: []), "youtube")
            XCTAssertNil(policy.blockedService(for: host, unlocked: ["youtube"]))
        }
        XCTAssertEqual(policy.blockedService(for: "www.reddit.com", unlocked: ["youtube"]), "reddit")
        for host in ["notyoutube.com", "youtube.com.evil.example", "www.google.com", "search.brave.com", "www.apple.com"] {
            XCTAssertNil(policy.blockedService(for: host, unlocked: []))
        }
    }
    func testUnlockCannotOverrideAdultOrBypassRules() throws {
        let adult = try WebRestrictionPolicy(domainRules: "adult.example\nnsfw.youtube.com\n" + ServiceCatalog.permanentDomains.joined(separator: "\n"), exactHosts: "")
        let optional = try AdditionalServicePolicy(services: Dictionary(uniqueKeysWithValues:
            ServiceCatalog.optional.map { ($0.id, $0.domains) }))
        for host in ["adult.example", "nsfw.youtube.com", "rule34.xxx", "www.proxysite.com"] {
            XCTAssertNotNil(adult.matchingRule(for: host))
            XCTAssertNil(optional.blockedService(for: host, unlocked: ServiceCatalog.optionalIDs))
        }
        XCTAssertFalse(ServiceCatalog.optionalIDs.contains("adult-services"))
        XCTAssertFalse(ServiceCatalog.optionalIDs.contains("proxysite"))
    }
}
