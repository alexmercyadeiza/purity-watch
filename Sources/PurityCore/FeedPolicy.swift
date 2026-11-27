import Foundation
import CryptoKit

public enum AdultFeed: String, Codable, CaseIterable, Sendable {
    case hagezi, oisd
    public var title: String { self == .hagezi ? "HaGeZi" : "OISD" }
    public var url: URL {
        URL(string: self == .hagezi
            ? "https://raw.githubusercontent.com/hagezi/dns-blocklists/main/wildcard/nsfw-onlydomains.txt"
            : "https://nsfw.oisd.nl/")!
    }
    public var minimumCount: Int { self == .hagezi ? 50_000 : 100_000 }
}

public struct FeedFailure: LocalizedError {
    public let reason: String
    public init(_ reason: String) { self.reason = reason }
    public var errorDescription: String? { reason }
}

public struct FeedRecord: Codable, Sendable {
    public let source: AdultFeed
    public let published: Date
    public let checked: Date
    public let domains: [String]
    public let digest: String

    public init(source: AdultFeed, published: Date, checked: Date, domains: [String]) {
        self.source = source; self.published = published; self.checked = checked
        self.domains = Array(Set(domains)).sorted()
        digest = Self.hash(self.domains)
    }
    public static func hash(_ domains: [String]) -> String {
        SHA256.hash(data: Data(domains.joined(separator: "\n").utf8)).map { String(format: "%02x", $0) }.joined()
    }
    public func validate(minimumCount: Int? = nil) throws {
        guard domains.count >= (minimumCount ?? source.minimumCount), domains.count <= 2_000_000,
              domains == Array(Set(domains)).sorted(),
              domains.allSatisfy({ DomainPolicy.normalizeRule($0) == $0 }),
              digest == Self.hash(domains), published <= Date().addingTimeInterval(172800),
              checked <= Date().addingTimeInterval(172800) else {
            throw FeedFailure("\(source.title) saved list failed integrity validation.")
        }
    }
}

public enum FeedParser {
    public static let maximumBytes = 64 * 1024 * 1024
    public static func parse(_ data: Data, source: AdultFeed, now: Date = Date(), minimumCount: Int? = nil) throws -> FeedRecord {
        guard data.count <= maximumBytes, let text = String(data: data, encoding: .utf8) else {
            throw FeedFailure("\(source.title) download is oversized or not UTF-8.")
        }
        var rules = Set<String>()
        var inputRuleCount = 0
        var count: Int?
        var published: Date?
        var expectedTitle = false
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "dd MMM yyyy HH:mm 'UTC'"
        let iso = ISO8601DateFormatter()
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if source == .hagezi && line.hasPrefix("#") {
                if line.hasPrefix("# Title: HaGeZi's NSFW") { expectedTitle = true }
                if line.hasPrefix("# Number of entries: ") { count = Int(line.dropFirst(21)) }
                if line.hasPrefix("# Last modified: ") { published = formatter.date(from: String(line.dropFirst(17))) }
                continue
            }
            if source == .oisd {
                if line == "[Adblock Plus]" { continue }
                if line.hasPrefix("!") {
                    if line == "! Title: oisd nsfw" { expectedTitle = true }
                    if line.hasPrefix("! Entries: ") { count = Int(line.dropFirst(11)) }
                    if line.hasPrefix("! Last modified: ") { published = iso.date(from: String(line.dropFirst(17))) }
                    continue
                }
            }
            let value: String
            if source == .oisd {
                guard line.hasPrefix("||"), line.hasSuffix("^") else {
                    throw FeedFailure("OISD contains an unsupported rule; previous list retained.")
                }
                value = String(line.dropFirst(2).dropLast())
            } else { value = line }
            guard let domain = DomainPolicy.normalizeRule(value) else {
                throw FeedFailure("\(source.title) contains an invalid domain; previous list retained.")
            }
            inputRuleCount += 1
            rules.insert(domain)
        }
        guard expectedTitle, let published, published <= now.addingTimeInterval(172800),
              (count == rules.count || count == inputRuleCount), rules.count >= (minimumCount ?? source.minimumCount), rules.count <= 2_000_000 else {
            throw FeedFailure("\(source.title) metadata or entry count failed validation; previous list retained.")
        }
        return FeedRecord(source: source, published: published, checked: now, domains: Array(rules))
    }

    public static func validateReplacement(_ candidate: FeedRecord, previous: FeedRecord) throws {
        guard candidate.source == previous.source, candidate.published >= previous.published else {
            throw FeedFailure("\(candidate.source.title) returned an older list; previous list retained.")
        }
        let old = Set(previous.domains)
        let removed = old.subtracting(candidate.domains).count
        guard Double(removed) <= Double(old.count) * 0.30,
              candidate.domains.count <= max(previous.domains.count * 2, candidate.source.minimumCount) else {
            throw FeedFailure("\(candidate.source.title) changed unusually much; previous list retained for review.")
        }
    }
}

public struct FeedSnapshot: Codable, Sendable {
    public let schema: Int
    public let records: [FeedRecord]
    public init(records: [FeedRecord]) { schema = 1; self.records = records }
    public func validate() throws {
        guard schema == 1, records.count == AdultFeed.allCases.count,
              Set(records.map(\.source)) == Set(AdultFeed.allCases) else { throw FeedFailure("Incomplete saved feed set.") }
        for record in records { try record.validate() }
    }
    /// Exact duplicates and redundant subdomains are removed after EVERY update.
    /// An ancestor only covers label-boundary descendants, never a suffix lookalike.
    public static func mergedDomains(_ lists: [[String]]) -> [String] {
        let all = Set(lists.flatMap { $0 })
        return all.filter { domain in
            var candidate = domain
            while let dot = candidate.firstIndex(of: ".") {
                candidate = String(candidate[candidate.index(after: dot)...])
                if all.contains(candidate) { return false }
            }
            return true
        }.sorted()
    }
}

public struct FeedStore {
    public let directory: URL
    public init(directory: URL) { self.directory = directory }
    public var currentURL: URL { directory.appendingPathComponent("feeds.json") }
    public var backupURL: URL { directory.appendingPathComponent("feeds.previous.json") }
    public func load() throws -> FeedSnapshot {
        var lastError: Error = FeedFailure("No downloaded lists saved yet.")
        for url in [currentURL, backupURL] {
            do {
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size <= FeedParser.maximumBytes * 2 else { throw FeedFailure("Saved feeds are oversized.") }
                let snapshot = try JSONDecoder().decode(FeedSnapshot.self, from: Data(contentsOf: url))
                try snapshot.validate()
                return snapshot
            } catch { lastError = error }
        }
        throw lastError
    }
    public func save(_ snapshot: FeedSnapshot) throws {
        try snapshot.validate()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        // Only promote a validated current file to backup. Never overwrite a good
        // backup with a corrupt current file after crash recovery.
        if let old = try? Data(contentsOf: currentURL),
           let valid = try? JSONDecoder().decode(FeedSnapshot.self, from: old),
           (try? valid.validate()) != nil {
            try old.write(to: backupURL, options: .atomic)
        }
        try JSONEncoder().encode(snapshot).write(to: currentURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: currentURL.path)
    }
}
