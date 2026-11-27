import Foundation
import Security
import Darwin

/// The system extension supplies a directory in its root-owned sandbox.
/// Tests use a private temporary directory owned by the current test process.
public final class ProtectedPINStorage: PINStorage {
    private let directory: URL
    private let filename: String
    private var url: URL { directory.appendingPathComponent(filename) }
    public init(directory: URL, filename: String = "pin.json") throws {
        guard ["pin.json", "services.json"].contains(filename) else { throw PINError.corrupt }
        self.directory = directory
        self.filename = filename
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        try validate(directory, directory: true)
    }
    private func validate(_ url: URL, directory: Bool = false) throws {
        var info = stat()
        guard lstat(url.path, &info) == 0,
              info.st_uid == geteuid(), info.st_mode & 0o077 == 0,
              info.st_mode & S_IFMT == (directory ? S_IFDIR : S_IFREG) else {
            throw PINError.storage(errSecIO)
        }
    }
    public func read() throws -> Data? {
        try validate(directory, directory: true)
        var info = stat()
        if lstat(url.path, &info) != 0 {
            if errno == ENOENT { return nil }
            throw PINError.storage(errSecIO)
        }
        try validate(url)
        guard info.st_size <= 4096 else { throw PINError.corrupt }
        return try Data(contentsOf: url)
    }
    public func create(_ data: Data) throws {
        try validate(directory, directory: true)
        guard try read() == nil else { throw PINError.alreadySet }
        try write(data, replacing: false)
    }
    public func update(_ data: Data) throws {
        guard try read() != nil else { throw PINError.missing }
        try write(data, replacing: true)
    }
    private func write(_ data: Data, replacing: Bool) throws {
        guard data.count <= 4096 else { throw PINError.corrupt }
        let temporary = directory.appendingPathComponent(UUID().uuidString + ".tmp")
        defer { try? FileManager.default.removeItem(at: temporary) }
        try data.write(to: temporary, options: .withoutOverwriting)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temporary.path)
        let handle = try FileHandle(forWritingTo: temporary)
        try handle.synchronize()
        try handle.close()
        if replacing {
            guard rename(temporary.path, url.path) == 0 else { throw PINError.storage(errSecIO) }
        } else {
            // link is exclusive: never overwrite an existing authoritative record.
            guard link(temporary.path, url.path) == 0 else { throw PINError.storage(errSecIO) }
        }
        try validate(url)
    }
}
