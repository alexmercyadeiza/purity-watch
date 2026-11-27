import XCTest
@testable import PurityCore

final class ConnectionHostnameTests: XCTestCase {
    func hello(_ hostname: String) -> [UInt8] {
        func n(_ x: Int) -> [UInt8] { [UInt8(x >> 8), UInt8(x & 255)] }
        let name = Array(hostname.utf8)
        let entry: [UInt8] = [0] + n(name.count) + name
        let sni = n(entry.count) + entry
        let ext: [UInt8] = [0,0] + n(sni.count) + sni
        let body: [UInt8] = [3,3] + Array(repeating: 0, count: 32) + [0,0,2,0x13,1,1,0] + n(ext.count) + ext
        return [1,0] + n(body.count) + body
    }
    func record(_ h: [UInt8]) -> [UInt8] { [22,3,1,UInt8(h.count >> 8),UInt8(h.count & 255)] + h }
    func testSNIAndEveryPartialPrefix() {
        let bytes = record(hello("video.example.com"))
        XCTAssertEqual(ConnectionHostname.inspect(Data(bytes)), .hostname("video.example.com"))
        for i in 0..<bytes.count { XCTAssertEqual(ConnectionHostname.inspect(Data(bytes.prefix(i))), .needMore, "prefix \(i)") }
    }
    func testMultipleTLSRecords() {
        let h = hello("example.com")
        XCTAssertEqual(ConnectionHostname.inspect(Data(record(Array(h.prefix(15))) + record(Array(h.dropFirst(15))))), .hostname("example.com"))
    }
    func testHTTPAndConnect() {
        XCTAssertEqual(ConnectionHostname.inspect(Data("GET / HTTP/1.1\r\nHost: example.com:80\r\n\r\n".utf8)), .hostname("example.com"))
        XCTAssertEqual(ConnectionHostname.inspect(Data("CONNECT example.com:443 HTTP/1.1\r\n\r\n".utf8)), .hostname("example.com"))
        XCTAssertEqual(ConnectionHostname.inspect(Data("GET / HTTP/1.1\r\n".utf8)), .needMore)
        XCTAssertEqual(ConnectionHostname.inspect(Data("SSH-2.0-test".utf8)), .unrecognized)
    }
    func testMalformedLengthsAndEmptyHost() {
        XCTAssertEqual(ConnectionHostname.inspect(Data([22,3,1,255,255])), .malformed)
        XCTAssertEqual(ConnectionHostname.inspect(Data("GET / HTTP/1.1\r\nHost:\r\n\r\n".utf8)), .malformed)
        var h = hello("example.com"); h[38] = 255
        XCTAssertEqual(ConnectionHostname.inspect(Data(record(h))), .malformed)
    }
    func testRandomInputDoesNotCrash() {
        var state: UInt64 = 42
        for size in 0..<512 {
            var b = [UInt8]()
            for _ in 0..<size { state = state &* 6364136223846793005 &+ 1; b.append(UInt8(truncatingIfNeeded: state >> 32)) }
            if size > 0 { b[0] = 22 }
            _ = ConnectionHostname.inspect(Data(b))
        }
    }
}
