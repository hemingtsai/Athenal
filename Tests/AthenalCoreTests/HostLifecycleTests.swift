import Foundation
import XCTest
@testable import AthenalCore

final class HostLifecycleTests: XCTestCase {
    private func buildPTYHelper(in directory: URL) throws -> URL {
        let helper = directory.appendingPathComponent("pty-helper")
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/AthenalPtyExec/main.c")
        let compiler = Process()
        compiler.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        compiler.arguments = ["clang", source.path, "-o", helper.path]
        let errorOutput = Pipe()
        compiler.standardError = errorOutput
        try compiler.run()
        compiler.waitUntilExit()
        let message = String(
            data: errorOutput.fileHandleForReading.readDataToEndOfFile(),
            encoding: .utf8,
        ) ?? ""
        guard compiler.terminationStatus == 0 else {
            throw NSError(
                domain: "HostLifecycleTests",
                code: Int(compiler.terminationStatus),
                userInfo: [NSLocalizedDescriptionKey: message],
            )
        }
        return helper
    }

    private func openDescriptorCount() -> Int {
        (try? FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count) ?? -1
    }

    func testNaturallyExitedSessionsReleasePTYDescriptors() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("athenal-lifecycle-test-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let helper = try buildPTYHelper(in: directory)
        let previousHelper = getenv("ATHENAL_PTY_EXEC").map { String(cString: $0) }
        setenv("ATHENAL_PTY_EXEC", helper.path, 1)
        defer {
            if let previousHelper {
                setenv("ATHENAL_PTY_EXEC", previousHelper, 1)
            } else {
                unsetenv("ATHENAL_PTY_EXEC")
            }
        }

        let store = LocalSessionSnapshotStore(directoryURL: directory.appendingPathComponent("Snapshots"))
        let socket = directory.appendingPathComponent("host.sock")
        let server = try HostServer(socketPath: socket.path, snapshotStore: store)
        server.start()
        defer { server.stop() }
        let client = try HostClient(path: socket.path)
        defer { client.close() }

        let baseline = openDescriptorCount()
        XCTAssertGreaterThan(baseline, 0)
        var sessionIDs: [String] = []
        for _ in 0 ..< 6 {
            let id = UUID()
            sessionIDs.append(id.uuidString)
            _ = try await client.createSession(
                id: id,
                cwd: directory.path,
                shell: "/bin/sh",
                arguments: ["-c", "exit 7"],
            )
        }

        let exitDeadline = Date().addingTimeInterval(5)
        while Date() < exitDeadline {
            let sessions = try await client.listSessions()
            let exited = sessionIDs.allSatisfy { id in
                sessions.first(where: { $0.id == id })?.isRunning == false
            }
            if exited { break }
            try await Task.sleep(for: .milliseconds(50))
        }

        let sessions = try await client.listSessions()
        for id in sessionIDs {
            let session = try XCTUnwrap(sessions.first(where: { $0.id == id }))
            XCTAssertFalse(session.isRunning)
            XCTAssertEqual(session.exitCode, 7)
        }

        let descriptorDeadline = Date().addingTimeInterval(2)
        var remaining = openDescriptorCount()
        while Date() < descriptorDeadline, remaining > baseline + 1 {
            try await Task.sleep(for: .milliseconds(50))
            remaining = openDescriptorCount()
        }
        XCTAssertLessThanOrEqual(remaining, baseline + 1)

        for id in sessionIDs {
            try await client.endSession(id)
        }
        XCTAssertTrue(try store.loadAll().isEmpty)
    }

    func testEndingAQuicklyExitingSessionDoesNotResurrectItsSnapshot() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("athenal-exit-race-test-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let helper = try buildPTYHelper(in: directory)
        let previousHelper = getenv("ATHENAL_PTY_EXEC").map { String(cString: $0) }
        setenv("ATHENAL_PTY_EXEC", helper.path, 1)
        defer {
            if let previousHelper {
                setenv("ATHENAL_PTY_EXEC", previousHelper, 1)
            } else {
                unsetenv("ATHENAL_PTY_EXEC")
            }
        }

        let store = LocalSessionSnapshotStore(directoryURL: directory.appendingPathComponent("Snapshots"))
        let socket = directory.appendingPathComponent("host.sock")
        let server = try HostServer(socketPath: socket.path, snapshotStore: store)
        server.start()
        defer { server.stop() }
        let client = try HostClient(path: socket.path)
        defer { client.close() }

        for _ in 0 ..< 20 {
            let id = UUID()
            _ = try await client.createSession(
                id: id,
                cwd: directory.path,
                shell: "/bin/sh",
                arguments: ["-c", "exit 0"],
            )
            try await client.endSession(id.uuidString)
        }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(try store.loadAll().isEmpty)
    }

    func testEndDoesNotDeadlockWhenChildClosesPTYBeforeExiting() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("athenal-reap-test-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let helper = try buildPTYHelper(in: directory)
        let previousHelper = getenv("ATHENAL_PTY_EXEC").map { String(cString: $0) }
        setenv("ATHENAL_PTY_EXEC", helper.path, 1)
        defer {
            if let previousHelper {
                setenv("ATHENAL_PTY_EXEC", previousHelper, 1)
            } else {
                unsetenv("ATHENAL_PTY_EXEC")
            }
        }

        let store = LocalSessionSnapshotStore(directoryURL: directory.appendingPathComponent("Snapshots"))
        let socket = directory.appendingPathComponent("host.sock")
        let server = try HostServer(socketPath: socket.path, snapshotStore: store)
        server.start()
        defer { server.stop() }
        let client = try HostClient(path: socket.path, requestTimeout: 1)
        defer { client.close() }

        let id = UUID()
        _ = try await client.createSession(
            id: id,
            cwd: directory.path,
            shell: "/bin/sh",
            arguments: ["-c", "exec </dev/null >/dev/null 2>&1; sleep 30"],
        )
        // Let the reader hit EOF and wait for the still-running shell while
        // holding no processLock.
        try await Task.sleep(for: .milliseconds(350))

        let started = Date()
        try await client.endSession(id.uuidString)
        XCTAssertLessThan(Date().timeIntervalSince(started), 1.0)
        let remaining = try await client.listSessions()
        XCTAssertTrue(remaining.isEmpty)
    }
}
