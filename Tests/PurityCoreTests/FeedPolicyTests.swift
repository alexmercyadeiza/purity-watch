import XCTest
@testable import PurityCore

final class FeedPolicyTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_795_737_600)
    private func fixture(_ source: AdultFeed, body: String = "example.com", count: Int = 1) -> Data {
        let text = source == .hagezi
            ? "# Title: HaGeZi's NSFW - blocks adult content!\n# Number of entries: \(count)\n# Last modified: 27 Nov 2026 08:54 UTC\n\(body)"
            : "[Adblock Plus]\n! Title: oisd nsfw\n! Entries: \(count)\n! Last modified: 2026-11-27T09:09:26+0000\n\(body)"
        return Data(text.utf8)
    }
    func testBothFormatsNormalizeAndDeduplicate() throws {
        let h = try FeedParser.parse(fixture(.hagezi, body: "EXAMPLE.COM\nexample.com\n"), source: .hagezi, minimumCount: 1)
        let o = try FeedParser.parse(fixture(.oisd, body: "||example.com^\n||EXAMPLE.COM^", count: 2), source: .oisd, minimumCount: 1)
        XCTAssertEqual(h.domains, ["example.com"])
        XCTAssertEqual(o.domains, h.domains)
    }
    func testRejectsHTMLTruncationUnsupportedRulesAndWrongFeed() {
        for data in [Data("<html>error</html>".utf8), fixture(.oisd, body: "||example.com^", count: 2),
                     fixture(.oisd, body: "@@||example.com^"), fixture(.oisd, body: "||com^"),
                     fixture(.oisd, body: "||example.com^$important"), fixture(.hagezi)] {
            XCTAssertThrowsError(try FeedParser.parse(data, source: .oisd, minimumCount: 1))
        }
        XCTAssertThrowsError(try FeedParser.parse(fixture(.hagezi), source: .hagezi))
    }
    func testRejectsRollbackAndMassRemoval() throws {
        let domains = (0..<10).map { "site\($0).test" }
        let old = FeedRecord(source: .hagezi, published: date, checked: date, domains: domains)
        let rollback = FeedRecord(source: .hagezi, published: date.addingTimeInterval(-1), checked: date, domains: domains)
        let removed = FeedRecord(source: .hagezi, published: date, checked: date, domains: Array(domains.prefix(6)))
        XCTAssertThrowsError(try FeedParser.validateReplacement(rollback, previous: old))
        XCTAssertThrowsError(try FeedParser.validateReplacement(removed, previous: old))
        let corrected = FeedRecord(source: .hagezi, published: date, checked: date, domains: Array(domains.prefix(8)))
        XCTAssertNoThrow(try FeedParser.validateReplacement(corrected, previous: old))
    }
    func testMergeRemovesOverlapAndCoveredSubdomainsEveryTime() {
        let a = ["example.com", "a.example.com", "other.test"]
        let b = ["example.com", "b.example.com", "notexample.com", "example.com.evil.test"]
        let merged = FeedSnapshot.mergedDomains([a, b])
        XCTAssertEqual(merged, ["example.com", "example.com.evil.test", "notexample.com", "other.test"])
        XCTAssertEqual(FeedSnapshot.mergedDomains([merged, merged]), merged)
        // If a parent is corrected/removed, retain child rules from the other feed.
        XCTAssertEqual(FeedSnapshot.mergedDomains([["a.example.com"], ["b.example.com"]]), ["a.example.com", "b.example.com"])
    }
    func testBundledFeedsAndCrashRecovery() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let h = try FeedParser.parse(Data(contentsOf: root.appendingPathComponent("ThirdParty/HaGeZi/nsfw-domains.txt")), source: .hagezi)
        let o = try FeedParser.parse(Data(contentsOf: root.appendingPathComponent("ThirdParty/OISD/oisd-nsfw.txt")), source: .oisd)
        let merged = FeedSnapshot.mergedDomains([h.domains, o.domains])
        XCTAssertLessThan(merged.count, h.domains.count + o.domains.count)
        let policy = try DomainPolicy(text: merged.joined(separator: "\n"))
        XCTAssertNotNil(policy.matchingRule(for: "www.pornhub.com"))
        for host in ["www.apple.com", "www.google.com", "safe.search.brave.com", "raw.githubusercontent.com", "nsfw.oisd.nl"] {
            XCTAssertNil(policy.matchingRule(for: host), host)
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FeedStore(directory: directory)
        let snapshot = FeedSnapshot(records: [h, o])
        try store.save(snapshot)
        try store.save(snapshot)
        try Data("corrupt".utf8).write(to: store.currentURL)
        XCTAssertEqual(try store.load().records.map(\.digest), snapshot.records.map(\.digest))
        try store.save(snapshot) // Recovery must not replace the valid backup with corrupt bytes.
        try Data("corrupt again".utf8).write(to: store.currentURL)
        XCTAssertEqual(try store.load().records.map(\.digest), snapshot.records.map(\.digest))
        let incomplete = FeedSnapshot(records: [h])
        XCTAssertThrowsError(try store.save(incomplete))
        XCTAssertEqual(try store.load().records.map(\.digest), snapshot.records.map(\.digest))
        print("Bundled feeds: HaGeZi=\(h.domains.count), OISD=\(o.domains.count), merged=\(merged.count)")
    }
    func testExplicitAdultTLDsWithoutAcceptingArbitraryTLDs() throws {
        let record = try FeedParser.parse(fixture(.oisd, body: "||xxx^"), source: .oisd, minimumCount: 1)
        let rules = FeedSnapshot.mergedDomains([record.domains, ["example.xxx", "normal.test"]])
        XCTAssertEqual(rules, ["normal.test", "xxx"])
        let policy = try DomainPolicy(text: rules.joined(separator: "\n"))
        XCTAssertNotNil(policy.matchingRule(for: "anything.xxx"))
        XCTAssertNil(policy.matchingRule(for: "xxx.example.com"))
        XCTAssertNil(policy.matchingRule(for: "examplexxx.com"))
        XCTAssertThrowsError(try DomainPolicy(text: "com"))
    }
    func testCacheDigestDetectsTampering() throws {
        let record = FeedRecord(source: .hagezi, published: date, checked: date, domains: ["example.com"])
        var json = String(data: try JSONEncoder().encode(record), encoding: .utf8)!
        json = json.replacingOccurrences(of: "example.com", with: "changed.com")
        let changed = try JSONDecoder().decode(FeedRecord.self, from: Data(json.utf8))
        XCTAssertThrowsError(try changed.validate(minimumCount: 1))
    }
}
