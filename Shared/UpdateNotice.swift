import Foundation
import CryptoKit

struct UpdateNotice: Equatable {
    let revision: String
    let title: String
    let body: String

    static func completed(_ status: FeedStatus) -> UpdateNotice? {
        guard status.running, !status.updating,
              status.sources.contains(where: { $0.checked != nil || $0.error != nil }) else { return nil }
        let ordered = status.sources.sorted { $0.name < $1.name }
        let signature = ordered.map {
            "\($0.name)|\($0.checked?.timeIntervalSinceReferenceDate ?? -1)|\($0.error ?? "")"
        }.joined(separator: "\n") + "|\(status.mergedCount)|\(status.storageError ?? "")"
        let revision = SHA256.hash(data: Data(signature.utf8)).map { String(format: "%02x", $0) }.joined()
        let failed = ordered.filter { $0.error != nil }.map(\.name)
        if !failed.isEmpty || status.storageError != nil {
            let detail = failed.isEmpty ? "The saved lists need attention." : "\(failed.joined(separator: " and ")) could not update."
            return UpdateNotice(revision: revision, title: "Purity Watch update needs attention",
                body: "\(detail) Previous working rules remain active; automatic retries will continue.")
        }
        guard ordered.allSatisfy({ $0.checked != nil }) else { return nil }
        return UpdateNotice(revision: revision, title: "Purity Watch lists refreshed",
            body: "HaGeZi and OISD checked successfully. \(status.mergedCount.formatted()) unique blocking rules are active.")
    }
}
