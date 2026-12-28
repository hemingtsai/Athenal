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

    func testColdStartAppliesSavedRetentionBeforePruningHistory() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let support = directory.appendingPathComponent("Support", isDirectory: true)
        let snapshots = support.appendingPathComponent("Snapshots", isDirectory: true)
        let stateURL = support.appendingPathComponent("workspace-state.json")
        let now = Date()
        let keptID = UUID().uuidString
        let expiredID = UUID().uuidString
        let wideStore = LocalSessionSnapshotStore(
            directoryURL: snapshots,
            limits: .policy(
                retentionDays: 365,
                totalMegabytes: 512,
                perSessionMegabytes: 4,
            ),
        )
        _ = try wideStore.save(
            snapshot(id: keptID, exitAt: now.addingTimeInterval(-10 * 24 * 3600)),
            now: now,
        )
        _ = try wideStore.save(
            snapshot(id: expiredID, exitAt: now.addingTimeInterval(-40 * 24 * 3600)),
            now: now,
        )
        let settings = AthenalSettings(
            sessionSnapshotRetentionDays: 30,
            sessionSnapshotTotalMegabytes: 512,
        )
        try AthenalWorkspaceStore(fileURL: stateURL).save(AthenalUIState(settings: settings))

        let socket = directory.appendingPathComponent("host.sock")
        let server = try HostServer(
            socketPath: socket.path,
            workspaceStateURL: stateURL,
            snapshotDirectoryURL: snapshots,
        )
        server.start()
        defer { server.stop() }

        let client = try HostClient(path: socket.path)
        defer { client.close() }
        let sessions = try await client.listSessions()
        XCTAssertEqual(sessions.map(\.id), [keptID])
        XCTAssertFalse(sessions.contains { $0.id == expiredID })
    }

    func testColdStartReadsBackupPolicyWhenMainStateIsCorrupt() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let support = directory.appendingPathComponent("Support", isDirectory: true)
        let snapshots = support.appendingPathComponent("Snapshots", isDirectory: true)
        let stateURL = support.appendingPathComponent("workspace-state.json")
        let now = Date()
        let keptID = UUID().uuidString
        let wideStore = LocalSessionSnapshotStore(
            directoryURL: snapshots,
            limits: .policy(
                retentionDays: 365,
                totalMegabytes: 512,
                perSessionMegabytes: 4,
            ),
        )
        _ = try wideStore.save(
            snapshot(id: keptID, exitAt: now.addingTimeInterval(-10 * 24 * 3600)),
            now: now,
        )
        let settings = AthenalSettings(
            sessionSnapshotRetentionDays: 30,
            sessionSnapshotTotalMegabytes: 512,
        )
        try AthenalWorkspaceStore(fileURL: stateURL).save(AthenalUIState(settings: settings))
        try Data("{corrupt".utf8).write(to: stateURL, options: .atomic)

        let socket = directory.appendingPathComponent("host.sock")
        let server = try HostServer(
            socketPath: socket.path,
            workspaceStateURL: stateURL,
            snapshotDirectoryURL: snapshots,
        )
        server.start()
        defer { server.stop() }
        let client = try HostClient(path: socket.path)
        defer { client.close() }
        let sessions = try await client.listSessions()
        XCTAssertEqual(sessions.map(\.id), [keptID])
    }
}
