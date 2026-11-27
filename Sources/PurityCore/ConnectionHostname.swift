import Foundation

public enum HostnameInspection: Equatable {
    case hostname(String), needMore, unrecognized, malformed
}

/// Reads only initial HTTP headers or the unencrypted TLS ClientHello, never TLS payloads.
public enum ConnectionHostname {
    public static func inspect(_ data: Data) -> HostnameInspection {
        let b = Array(data)
        guard !b.isEmpty else { return .needMore }
        if b[0] == 22 { return tls(b) }
        guard let text = String(data: data, encoding: .utf8) else { return .unrecognized }
        let verbs = ["GET ", "POST ", "HEAD ", "PUT ", "DELETE ", "OPTIONS ", "CONNECT ", "PATCH "]
        guard verbs.contains(where: { text.hasPrefix($0) }) else {
            return verbs.contains(where: { $0.hasPrefix(text) }) ? .needMore : .unrecognized
        }
        guard text.contains("\r\n\r\n") else { return b.count < 65536 ? .needMore : .malformed }
        let lines = text.components(separatedBy: "\r\n")
        if text.hasPrefix("CONNECT "), let authority = lines[0].split(separator: " ").dropFirst().first {
            return .hostname(String(authority.split(separator: ":")[0]))
        }
        for line in lines.dropFirst() where line.lowercased().hasPrefix("host:") {
            let value = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            guard !value.isEmpty else { return .malformed }
            return .hostname(String(value.split(separator: ":")[0]))
        }
        return .unrecognized
    }

    private static func tls(_ b: [UInt8]) -> HostnameInspection {
        var handshake = [UInt8](), record = 0
        while record < b.count {
            guard b.count - record >= 5 else { return .needMore }
            guard b[record] == 22, b[record + 1] == 3 else { return .unrecognized }
            let count = Int(b[record + 3]) * 256 + Int(b[record + 4])
            guard count > 0, count <= 18432 else { return .malformed }
            guard b.count - record - 5 >= count else { return .needMore }
            handshake += b[(record + 5)..<(record + 5 + count)]
            record += 5 + count
            guard handshake.count >= 4 else { continue }
            guard handshake[0] == 1 else { return .unrecognized }
            let length = Int(handshake[1]) << 16 | Int(handshake[2]) << 8 | Int(handshake[3])
            guard length <= 65532 else { return .malformed }
            if handshake.count >= length + 4 {
                return clientHello(Array(handshake[4..<(length + 4)]))
            }
        }
        return .needMore
    }

    private static func clientHello(_ b: [UInt8]) -> HostnameInspection {
        func u16(_ p: Int) -> Int { Int(b[p]) * 256 + Int(b[p + 1]) }
        guard b.count >= 35 else { return .malformed }
        var p = 34
        let session = Int(b[p]); p += 1
        guard p + session + 2 <= b.count else { return .malformed }
        p += session
        let ciphers = u16(p); p += 2
        guard ciphers > 0, ciphers % 2 == 0, p + ciphers + 1 <= b.count else { return .malformed }
        p += ciphers
        let compression = Int(b[p]); p += 1
        guard p + compression <= b.count else { return .malformed }
        p += compression
        if p == b.count { return .unrecognized }
        guard p + 2 <= b.count else { return .malformed }
        let end = p + 2 + u16(p); p += 2
        guard end == b.count else { return .malformed }
        while p < end {
            guard p + 4 <= end else { return .malformed }
            let type = u16(p), length = u16(p + 2); p += 4
            guard p + length <= end else { return .malformed }
            if type == 0 {
                guard length >= 5, u16(p) == length - 2 else { return .malformed }
                let sniEnd = p + length; var q = p + 2
                while q < sniEnd {
                    guard q + 3 <= sniEnd else { return .malformed }
                    let kind = b[q], n = u16(q + 1); q += 3
                    guard n > 0, q + n <= sniEnd else { return .malformed }
                    if kind == 0 {
                        guard let hostname = String(bytes: b[q..<(q+n)], encoding: .ascii) else { return .malformed }
                        return .hostname(hostname)
                    }
                    q += n
                }
                return .unrecognized
            }
            p += length
        }
        return .unrecognized
    }
}
