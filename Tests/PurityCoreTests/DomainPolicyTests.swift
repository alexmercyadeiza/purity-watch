import XCTest
@testable import PurityCore

final class DomainPolicyTests: XCTestCase {
    func testNormalizationAndComments() throws {
        let policy = try DomainPolicy(text: "# comment\nEXAMPLE.COM. # note\nexample.com\n")
        XCTAssertEqual(policy.domains, ["example.com"])
        XCTAssertEqual(policy.matchingRule(for: "CDN.Example.Com."), "example.com")
    }
    func testDomainBoundaries() throws {
        let policy = try DomainPolicy(text: "example.com")
        for domain in ["example.com", "www.example.com", "a.b.example.com"] {
            XCTAssertNotNil(policy.matchingRule(for: domain))
        }
        for domain in ["notexample.com", "example.com.evil.test", "example.org", "example.com.."] {
            XCTAssertNil(policy.matchingRule(for: domain))
        }
    }
    func testRejectsMalformedRulesInsteadOfSilentlyIgnoringThem() {
        for rule in ["https://example.com", "*.example.com", "a..com", "-a.com", "a-.com", "127.0.0.1", "a.com:443", "a.com/path", "a.com@b.com", "é.com", "com", String(repeating: "a", count: 64) + ".com"] {
            XCTAssertThrowsError(try DomainPolicy(text: rule), rule)
        }
    }
    func testSpecificRuleWins() throws {
        let policy = try DomainPolicy(text: "example.com\nvideo.example.com")
        XCTAssertEqual(policy.matchingRule(for: "cdn.video.example.com"), "video.example.com")
    }
    func testEmptyPolicy() throws {
        XCTAssertTrue(try DomainPolicy(text: "# empty").domains.isEmpty)
    }
}
