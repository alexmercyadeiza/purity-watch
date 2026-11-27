import XCTest
@testable import PurityCore

final class SafeSearchRoutingTests: XCTestCase {
    func policy() throws -> SafeSearchRouting {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try SafeSearchRouting(data: Data(contentsOf: root.appendingPathComponent("Config/safe-search-routing.json")))
    }
    func testGoogleAllowsSafeEndpointsButRejectsAlternativeDNSAndUnknownDestination() throws {
        let p = try policy()
        for host in ["www.google.com", "WWW.GOOGLE.COM.", "google.co.uk", "images.google.de", "www.google.com.ng"] {
            XCTAssertEqual(p.decision(for: host, remoteAddress: "216.239.38.120"), .allowed)
            XCTAssertEqual(p.decision(for: host, remoteAddress: "2001:4860:4802:32::78"), .allowed)
            XCTAssertEqual(p.decision(for: host, remoteAddress: "::ffff:216.239.38.120"), .allowed)
            XCTAssertEqual(p.decision(for: host, remoteAddress: "142.251.151.119"), .blocked)
            XCTAssertEqual(p.decision(for: host, remoteAddress: nil), .blocked)
            XCTAssertEqual(p.decision(for: host, remoteAddress: "www.google.com"), .blocked)
        }
    }
    func testBravePinsSearchWithoutPinningImageAndAssetSubdomains() throws {
        let p = try policy()
        XCTAssertEqual(p.decision(for: "search.brave.com", remoteAddress: "15.197.160.66"), .allowed)
        XCTAssertEqual(p.decision(for: "search.brave.com", remoteAddress: "3.33.205.124"), .allowed)
        XCTAssertEqual(p.decision(for: "search.brave.com", remoteAddress: "18.64.221.73"), .blocked)
        // Brave's force-safe IP redirects to safe.search.brave.com; that virtual
        // hostname must use its own DNS and certificate, not the redirector's IP.
        for host in ["safe.search.brave.com", "cdn.search.brave.com", "imgs.search.brave.com", "accounts.google.com", "docs.google.com", "www.google.com.example.org"] {
            XCTAssertEqual(p.decision(for: host, remoteAddress: "192.0.2.1"), .unmanaged)
        }
    }
    func testMalformedRoutingCannotLoad() {
        for json in ["{}", "{\"version\":1,\"groups\":[]}", "{\"version\":1,\"groups\":[{\"name\":\"bad\",\"hosts\":[\"www.google.com\"],\"addresses\":[\"not-an-ip\"]}]}"] {
            XCTAssertThrowsError(try SafeSearchRouting(data: Data(json.utf8)))
        }
    }
}
