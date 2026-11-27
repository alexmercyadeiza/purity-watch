import XCTest
@testable import PurityCore

final class WebRestrictionPolicyTests: XCTestCase {
    private var project: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }
    private func shippedPolicy() throws -> WebRestrictionPolicy {
        let services = try String(contentsOf: project.appendingPathComponent("Config/restricted-services.txt"), encoding: .utf8)
        let exact = try String(contentsOf: project.appendingPathComponent("Config/restricted-search-hosts.txt"), encoding: .utf8)
        return try WebRestrictionPolicy(domainRules: services, exactHosts: exact)
    }
    func testSearchPreviewsAndMixedContentHostsAreRestricted() throws {
        let p = try shippedPolicy()
        for host in ["www.bing.com", "th.bing.com", "safe.duckduckgo.com",
                     "www.reddit.com", "i.redd.it", "pbs.twimg.com", "i.pinimg.com", "i.imgur.com",
                     "www.youtube.com", "rr1.googlevideo.com", "www.instagram.com"] {
            XCTAssertNotNil(p.matchingRule(for: host), host)
        }
    }
    func testExactSearchRulesPreserveUnrelatedServicesAndBoundaries() throws {
        let p = try shippedPolicy()
        for host in ["search.brave.com", "imgs.search.brave.com", "cdn.search.brave.com", "www.google.com", "images.google.de",
                     "encrypted-tbn0.gstatic.com", "accounts.google.com", "docs.google.com", "drive.google.com", "mail.google.com",
                     "fonts.gstatic.com", "www.apple.com", "notreddit.com", "reddit.com.example.org",
                     "search.brave.com.example.org", "www.google.com.example.org"] {
            XCTAssertNil(p.matchingRule(for: host), host)
        }
        XCTAssertNil(p.matchingRule(for: "WWW.GOOGLE.COM."))
    }
    func testInvalidPolicyIsRejected() {
        XCTAssertThrowsError(try WebRestrictionPolicy(domainRules: "https://example.com", exactHosts: ""))
        XCTAssertThrowsError(try WebRestrictionPolicy(domainRules: "example.com", exactHosts: "*.google.com"))
    }
}
