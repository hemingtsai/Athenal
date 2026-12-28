import Foundation
import XCTest
@testable import AthenalCore

final class DaemonProtocolTests: XCTestCase {
    private func temporaryDirectory() throws -> URL {
        let directory = URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appendingPathComponent("athenal-daemon-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    func testStateServiceWaitsForFirstSave() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AthenalWorkspaceStore(fileURL: directory.appendingPathComponent("state.json"))
        let service = DaemonStateService(store: store)

        let empty = try service.load()
        XCTAssertNil(empty.state)
        XCTAssertFalse(empty.hadState)

        let state = AthenalUIState(workspaces: [AthenalWorkspace(name: "General")])
        try service.save(state)

        let reloaded = try DaemonStateService(store: store).load()
        XCTAssertEqual(reloaded.state, state)
        XCTAssertTrue(reloaded.hadState)
    }

    func testClientSavesAndReloadsStateThroughServer() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = AthenalWorkspaceStore(fileURL: directory.appendingPathComponent("state.json"))
        let socket = directory.appendingPathComponent("daemon.sock")
        let server = try DaemonServer(socketPath: socket.path, service: DaemonStateService(store: store))
        server.start()
        defer { server.stop() }

        let firstClient = try DaemonClient(path: socket.path)
        defer { firstClient.close() }

        let initial = try await firstClient.loadState()
        XCTAssertNil(initial.state)
        XCTAssertFalse(initial.hadState)

        let state = AthenalUIState(
            workspaces: [
                AthenalWorkspace(
                    name: "Work",
                    sortOrder: 1,
                    sessionIDs: ["session"],
                ),
            ],
            selectedWorkspaceID: nil,
        )
        try await firstClient.saveState(state)

        let reloaded = try await firstClient.loadState()
        XCTAssertEqual(reloaded.state, state)
        XCTAssertTrue(reloaded.hadState)

        let secondClient = try DaemonClient(path: socket.path)
        defer { secondClient.close() }
        let fromSecondClient = try await secondClient.loadState()
        XCTAssertEqual(fromSecondClient.state, state)
    }

    func testUnreadCountReachesTheDaemonMenuBarCallback() async throws {
        final class Box: @unchecked Sendable {
            private let lock = NSLock()
            private var value: Int?
            func set(_ value: Int) {
                lock.lock()
                self.value = value
                lock.unlock()
            }
            func get() -> Int? {
                lock.lock()
                defer { lock.unlock() }
                return value
            }
        }

        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let socket = directory.appendingPathComponent("daemon.sock")
        let server = try DaemonServer(
            socketPath: socket.path,
            service: DaemonStateService(
                store: AthenalWorkspaceStore(fileURL: directory.appendingPathComponent("state.json")),
            ),
        )
        let box = Box()
        server.onUnreadCountChange = { count in
            box.set(count)
        }
        server.start()
        defer { server.stop() }

        let client = try DaemonClient(path: socket.path)
        defer { client.close() }
        try await client.setUnreadCount(3)
        XCTAssertEqual(box.get(), 3)
        try await client.setUnreadCount(0)
        XCTAssertEqual(box.get(), 0)
    }

    func testClearingRemoteSessionRecordsKeepsOtherState() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AthenalWorkspaceStore(fileURL: directory.appendingPathComponent("state.json"))
        let service = DaemonStateService(store: store)
        let record = AthenalRemoteSessionRecord(
            runnerID: nil,
            runnerName: "Remote",
            sshTarget: "host",
            tmuxSession: "athenal-test",
        )
        try service.save(AthenalUIState(
            workspaces: [AthenalWorkspace(name: "General")],
            remoteSessions: ["session": record],
        ))
        let socket = directory.appendingPathComponent("daemon.sock")
        let server = try DaemonServer(socketPath: socket.path, service: service)
        defer { server.stop() }
        try server.clearRemoteSessionRecords()
        let loaded = try XCTUnwrap(try service.load().state)
        XCTAssertTrue(loaded.remoteSessions.isEmpty)
        XCTAssertEqual(loaded.workspaces.map(\.name), ["General"])
    }

    func testMenuActionsQueueInOrderForTheGUI() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let socket = directory.appendingPathComponent("daemon.sock")
        let server = try DaemonServer(
            socketPath: socket.path,
            service: DaemonStateService(
                store: AthenalWorkspaceStore(fileURL: directory.appendingPathComponent("state.json")),
            ),
        )
        server.start()
        defer { server.stop() }

        let workspaceID = UUID().uuidString
        server.enqueueUIAction(DaemonUIAction(kind: .openWorkspace, target: workspaceID))
        server.enqueueUIAction(DaemonUIAction(kind: .searchSessions))

        let client = try DaemonClient(path: socket.path)
        defer { client.close() }
        let first = try await client.takeUIAction()
        let second = try await client.takeUIAction()
        XCTAssertEqual(first, DaemonUIAction(kind: .openWorkspace, target: workspaceID))
        XCTAssertEqual(second, DaemonUIAction(kind: .searchSessions))
        let third = try await client.takeUIAction()
        XCTAssertNil(third)
    }
}
