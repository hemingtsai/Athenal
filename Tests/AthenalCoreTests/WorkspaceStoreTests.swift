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

        let tab = AthenalTab(sessionID: "s2")
        let general = AthenalWorkspace(
            name: "General",
            sortOrder: 0,
            sessionIDs: ["s1", "s2"],
            tabs: [tab],
            selectedTabID: tab.id,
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

    func testDecodesVersionOneTabLayouts() throws {
        let (store, directory) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let workspaceID = UUID()
        let json = """
        {
          "version": 1,
          "workspaces": [
            {
              "id": "\(workspaceID.uuidString)",
              "name": "Legacy",
              "sortOrder": 0,
              "sessionIDs": ["s1", "s2"],
              "openTabIDs": ["s2"],
              "selectedTabID": "s2",
              "isExpanded": true
            }
          ],
          "selectedWorkspaceID": "\(workspaceID.uuidString)"
        }
        """
        try Data(json.utf8).write(to: store.fileURL)

        let loaded = try XCTUnwrap(try store.load())
        let workspace = try XCTUnwrap(loaded.workspaces.first)
        XCTAssertEqual(loaded.version, 7)
        XCTAssertTrue(loaded.profiles.isEmpty)
        XCTAssertTrue(loaded.settings.notificationsEnabled)
        XCTAssertEqual(loaded.settings.sessionSnapshotRetentionDays, 7)
        XCTAssertEqual(loaded.settings.sessionSnapshotTotalMegabytes, 256)
        XCTAssertEqual(loaded.runners, [AthenalRunner.local()])
        XCTAssertTrue(loaded.sessionTitles.isEmpty)
        XCTAssertEqual(workspace.tabs.count, 1)
        XCTAssertEqual(workspace.tabs.first?.panes.first?.sessionID, "s2")
        XCTAssertEqual(workspace.selectedTabID, workspace.tabs.first?.id)
    }

    func testSplitAndRemovePaneKeepsMirrorableTreeValid() {
        var tab = AthenalTab(sessionID: "one")
        let firstPane = tab.panes[0]
        let second = AthenalPane(sessionID: "two")
        XCTAssertTrue(tab.split(paneID: firstPane.id, axis: .horizontal, with: second))
        XCTAssertEqual(tab.layout.paneIDs, [firstPane.id, second.id])
        XCTAssertEqual(tab.selectedPaneID, second.id)

        XCTAssertTrue(tab.removePane(firstPane.id))
        XCTAssertEqual(tab.layout.paneIDs, [second.id])
        XCTAssertEqual(tab.selectedPaneID, second.id)

        tab.split(paneID: second.id, axis: .vertical, with: AthenalPane(sessionID: "two"))
        tab.prune(to: ["two"])
        XCTAssertEqual(tab.panes.count, 2)
        XCTAssertEqual(Set(tab.layout.paneIDs), Set(tab.panes.map(\.id)))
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

    func testRemoteSessionRecordsRoundTrip() throws {
        let (store, directory) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        let record = AthenalRemoteSessionRecord(
            runnerID: UUID().uuidString,
            runnerName: "openSUSE",
            sshTarget: "orb",
            tmuxSession: "athenal-test",
        )
        let state = AthenalUIState(remoteSessions: ["session-id": record])
        try store.save(state)
        let loaded = try XCTUnwrap(try store.load())
        XCTAssertEqual(loaded.remoteSessions["session-id"], record)
        XCTAssertEqual(loaded.version, 7)
    }

    func testSessionTitleOverridesRoundTrip() throws {
        let (store, directory) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        let state = AthenalUIState(sessionTitles: [
            "session-1": "Build logs",
            "session-2": "生产环境",
        ])
        try store.save(state)

        let loaded = try XCTUnwrap(try store.load())
        XCTAssertEqual(loaded.sessionTitles["session-1"], "Build logs")
        XCTAssertEqual(loaded.sessionTitles["session-2"], "生产环境")
        XCTAssertEqual(loaded.version, 7)
    }

    func testReferencedSessionIDsDeduplicateMirroredPanes() {
        let first = AthenalPane(sessionID: "session-1")
        let mirror = AthenalPane(sessionID: "session-1")
        let second = AthenalPane(sessionID: "session-2")
        let tab = AthenalTab(
            panes: [first, mirror, second],
            layout: .split(
                id: UUID(),
                axis: .horizontal,
                ratio: 0.5,
                first: .pane(first.id),
                second: .pane(second.id),
            ),
        )

        XCTAssertEqual(tab.referencedSessionIDs, ["session-1", "session-2"])
    }
}
