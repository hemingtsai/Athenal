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
                    openTabIDs: ["session"],
                    selectedTabID: "session",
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
}
