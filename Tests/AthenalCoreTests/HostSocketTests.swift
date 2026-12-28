import Darwin
import Foundation
import XCTest
@testable import AthenalCore

final class HostSocketTests: XCTestCase {
    private func temporaryRoot() throws -> URL {
        let root = URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appendingPathComponent("athenal-socket-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    func testMigratingOwnedRuntimeDirectoryKeepsExistingListenerReachable() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let legacy = root.appendingPathComponent("legacy", isDirectory: true)
        let current = root.appendingPathComponent("current", isDirectory: true)
        try HostPaths.ensureRuntimeDirectory(at: legacy)
        let legacySocket = legacy.appendingPathComponent("session-host-v1.sock")
        let listener = try HostSocket.listen(at: legacySocket.path)
        defer { close(listener) }

        try HostPaths.ensureRuntimeDirectory(at: current, migratingLegacyAt: legacy)

        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: current.path))
        var info = stat()
        XCTAssertEqual(lstat(current.path, &info), 0)
        XCTAssertEqual(info.st_mode & mode_t(S_IFMT), mode_t(S_IFDIR))
        XCTAssertEqual(info.st_mode & 0o777, 0o700)

        let client = try HostSocket.connect(
            at: current.appendingPathComponent("session-host-v1.sock").path,
        )
        defer { close(client) }
        let accepted = try HostSocket.accept(from: listener)
        defer { close(accepted) }
        try HostSocket.writeAll(fd: accepted, data: Data("ok".utf8))
        var bytes = [UInt8](repeating: 0, count: 2)
        let count = bytes.withUnsafeMutableBytes { Darwin.read(client, $0.baseAddress, $0.count) }
        XCTAssertEqual(count, 2)
        XCTAssertEqual(Data(bytes), Data("ok".utf8))
    }

    func testRuntimeDirectoryRejectsSymlink() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let target = root.appendingPathComponent("target", isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let link = root.appendingPathComponent("runtime", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        XCTAssertThrowsError(try HostPaths.ensureRuntimeDirectory(at: link)) { error in
            guard case HostSocketError.unsafeRuntimeDirectory = error else {
                XCTFail("Expected an unsafe runtime directory error, got \(error)")
                return
            }
        }
    }

    func testUnsafeLegacyDirectoryIsNotMigrated() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let legacy = root.appendingPathComponent("legacy", isDirectory: true)
        let current = root.appendingPathComponent("current", isDirectory: true)
        try FileManager.default.createDirectory(
            at: legacy,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o777],
        )
        try HostPaths.ensureRuntimeDirectory(at: current, migratingLegacyAt: legacy)

        XCTAssertTrue(FileManager.default.fileExists(atPath: legacy.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: current.path))
        var info = stat()
        XCTAssertEqual(lstat(current.path, &info), 0)
        XCTAssertEqual(info.st_mode & 0o777, 0o700)
    }

    func testListenDoesNotReplaceAnActiveListener() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("host.sock").path
        let listener = try HostSocket.listen(at: path)
        defer { close(listener) }

        XCTAssertThrowsError(try HostSocket.listen(at: path)) { error in
            guard case HostSocketError.addressInUse = error else {
                XCTFail("Expected an address-in-use error, got \(error)")
                return
            }
        }
        let client = try HostSocket.connect(at: path)
        defer { close(client) }
        let accepted = try HostSocket.accept(from: listener)
        defer { close(accepted) }
    }

    func testListenReplacesAStaleSocket() throws {
        let root = try temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("host.sock").path
        close(try HostSocket.listen(at: path))

        let replacement = try HostSocket.listen(at: path)
        defer { close(replacement) }
        let client = try HostSocket.connect(at: path)
        defer { close(client) }
        let accepted = try HostSocket.accept(from: replacement)
        defer { close(accepted) }
    }
}
