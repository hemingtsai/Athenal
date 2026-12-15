import Foundation
import XCTest
@testable import AthenalCore

final class HostSnapshotTests: XCTestCase {
    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("athenal-host-snapshot-test-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func snapshot(id: String, exitAt: Date, journal: Data = Data("screen".utf8)) -> LocalSessionSnapshot {
        LocalSessionSnapshot(
            sessionID: id,
            title: "Snapshot",
            cwd: "/tmp",
            shell: "/bin/zsh",
            arguments: ["-l"],
            profileID: UUID().uuidString,
            runnerID: AthenalRunner.localID.uuidString,
            runnerName: "Local",
            createdAt: exitAt.addingTimeInterval(-60),
            exitAt: exitAt,
            exitCode: 0,
            exitSignal: nil,
            cols: 90,
            rows: 30,
            journal: journal,
            journalTruncated: false,
        )
    }

    func testSnapshotSessionIsListedAndEndRemovesIt() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LocalSessionSnapshotStore(directoryURL: directory.appendingPathComponent("Snapshots"))
        let snapshot = snapshot(id: UUID().uuidString, exitAt: Date())
        _ = try store.save(snapshot)
        let socket = directory.appendingPathComponent("host.sock")
        let server = try HostServer(socketPath: socket.path, snapshotStore: store)
        server.start()
        defer { server.stop() }

        let client = try HostClient(path: socket.path)
        defer { client.close() }
        let sessions = try await client.listSessions()
        let restored = try XCTUnwrap(sessions.first)
        XCTAssertEqual(sessions.count, 1)
        XCTAssertEqual(restored.id, snapshot.sessionID)
        XCTAssertEqual(restored.title, "Snapshot")
        XCTAssertEqual(restored.cwd, "/tmp")
        XCTAssertFalse(restored.isRunning)
        XCTAssertEqual(restored.exitCode, 0)
        XCTAssertEqual(restored.journalBytes, snapshot.journal.count)

        try await client.endSession(snapshot.sessionID)
        XCTAssertTrue(try store.loadAll().isEmpty)
        let remainingSessions = try await client.listSessions()
        XCTAssertTrue(remainingSessions.isEmpty)
    }

    func testSnapshotPolicyPrunesLoadedSessions() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LocalSessionSnapshotStore(directoryURL: directory.appendingPathComponent("Snapshots"))
        let now = Date()
        let oldID = UUID().uuidString
        let newID = UUID().uuidString
        _ = try store.save(snapshot(id: oldID, exitAt: now.addingTimeInterval(-2 * 24 * 3600)))
        _ = try store.save(snapshot(id: newID, exitAt: now))
        let socket = directory.appendingPathComponent("host.sock")
        let server = try HostServer(socketPath: socket.path, snapshotStore: store)
        server.start()
        defer { server.stop() }

        let client = try HostClient(path: socket.path)
        defer { client.close() }
        let initialSessions = try await client.listSessions()
        XCTAssertEqual(initialSessions.count, 2)

        try await client.setSnapshotPolicy(
            retentionDays: 1,
            totalMegabytes: 256,
            perSessionMegabytes: 4,
        )
        let remainingSessions = try await client.listSessions()
        XCTAssertEqual(remainingSessions.map(\.id), [newID])
        XCTAssertEqual(try store.loadAll().map(\.sessionID), [newID])
    }
}
