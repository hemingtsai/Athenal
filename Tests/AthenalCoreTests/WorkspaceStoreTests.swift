import Foundation
import XCTest
@testable import AthenalCore

final class WorkspaceStoreTests: XCTestCase {
    private func temporaryStore() -> (AthenalWorkspaceStore, URL) {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("athenal-tests-\(UUID().uuidString)", isDirectory: true)
        let file = directory.appendingPathComponent("workspace-state.json")
        return (AthenalWorkspaceStore(fileURL: file), directory)
    }

    func testMissingFileReturnsNil() throws {
        let (store, directory) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        XCTAssertNil(try store.load())
    }

    func testRoundTripPersistsTabsAndWorkspaceSelection() throws {
        let (store, directory) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        let general = AthenalWorkspace(
            name: "General",
            sortOrder: 0,
            sessionIDs: ["s1", "s2"],
            openTabIDs: ["s2"],
            selectedTabID: "s2",
        )
        let work = AthenalWorkspace(name: "Work", sortOrder: 1)
        let state = AthenalUIState(
            workspaces: [general, work],
            selectedWorkspaceID: work.id,
        )

        try store.save(state)
        let loaded = try XCTUnwrap(try store.load())
        XCTAssertEqual(loaded, state)
    }

    func testSaveReplacesPreviousState() throws {
        let (store, directory) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        let first = AthenalUIState(workspaces: [AthenalWorkspace(name: "One")])
        try store.save(first)
        let second = AthenalUIState(workspaces: [AthenalWorkspace(name: "Two")])
        try store.save(second)

        let loaded = try XCTUnwrap(try store.load())
        XCTAssertEqual(loaded.workspaces.map(\.name), ["Two"])
    }
}
