import Foundation
import PurityCore

let arguments = Array(CommandLine.arguments.dropFirst())
guard arguments.count >= 2 else {
    print("Usage: purity-check <domain-list.txt> <hostname> [hostname ...]")
    exit(2)
}
do {
    let policy = try DomainPolicy(text: String(contentsOfFile: arguments[0], encoding: .utf8))
    for host in arguments.dropFirst() {
        if let rule = policy.matchingRule(for: host) {
            print("BLOCK \(host) (rule: \(rule))")
        } else {
            print("NO MATCH \(host) — this is not a safety classification")
        }
    }
} catch {
    fputs("\(error)\n", stderr)
    exit(1)
}
