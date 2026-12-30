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
        XCTAssertEqual(loaded.version, AthenalUIState.currentVersion)
        XCTAssertTrue(loaded.profiles.isEmpty)
        XCTAssertTrue(loaded.settings.notificationsEnabled)
        XCTAssertEqual(loaded.settings.sessionSnapshotRetentionDays, 7)
        XCTAssertEqual(loaded.settings.sessionSnapshotTotalMegabytes, 256)
        XCTAssertEqual(loaded.runners, [AthenalRunner.local()])
        XCTAssertTrue(loaded.sessionTitles.isEmpty)
        XCTAssertEqual(workspace.tabs.count, 1)
        XCTAssertEqual(workspace.tabs.first?.panes.first?.sessionID, "s2")
        XCTAssertTrue(workspace.tabs.first?.isExpanded ?? false)
        XCTAssertNil(workspace.tabs.first?.customName)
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

    func testCorruptStateIsQuarantinedAndRestoredFromBackup() throws {
        let (store, directory) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let state = AthenalUIState(workspaces: [AthenalWorkspace(name: "Recovered")])
        try store.save(state)
        try Data("{not json".utf8).write(to: store.fileURL, options: .atomic)

        let loaded = try XCTUnwrap(try store.load())
        XCTAssertEqual(loaded, state)
        let recovered = try FileManager.default.contentsOfDirectory(
            at: store.recoveryDirectoryURL,
            includingPropertiesForKeys: nil,
        )
        XCTAssertEqual(recovered.count, 1)
        XCTAssertEqual(try String(contentsOf: recovered[0], encoding: .utf8), "{not json")
        XCTAssertEqual(try JSONDecoder().decode(AthenalUIState.self, from: Data(contentsOf: store.fileURL)), state)
    }

    func testMissingMainFileIsRestoredFromBackup() throws {
        let (store, directory) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let state = AthenalUIState(workspaces: [AthenalWorkspace(name: "Backup")])
        try store.save(state)
        try FileManager.default.removeItem(at: store.fileURL)

        XCTAssertEqual(try store.load(), state)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.fileURL.path))
    }

    func testCorruptMainAndBackupAreBothPreservedBeforeStartingFresh() throws {
        let (store, directory) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        try store.save(AthenalUIState(workspaces: [AthenalWorkspace(name: "Before corruption")]))
        try Data("broken main".utf8).write(to: store.fileURL, options: .atomic)
        try Data("broken backup".utf8).write(to: store.backupURL, options: .atomic)

        XCTAssertNil(try store.load())
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.fileURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.backupURL.path))
        let recovered = try FileManager.default.contentsOfDirectory(
            at: store.recoveryDirectoryURL,
            includingPropertiesForKeys: nil,
        )
        XCTAssertEqual(recovered.count, 2)
    }

    func testFutureVersionIsRejectedWithoutOverwritingTheDocument() throws {
        let (store, directory) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let future = AthenalUIState(
            version: AthenalUIState.currentVersion + 1,
            workspaces: [AthenalWorkspace(name: "Future")],
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let original = try encoder.encode(future)
        try original.write(to: store.fileURL)

        XCTAssertThrowsError(try store.load()) { error in
            guard case let AthenalWorkspaceStoreError.futureVersion(found, supported) = error else {
                XCTFail("Expected a future version error, got \(error)")
                return
            }
            XCTAssertEqual(found, AthenalUIState.currentVersion + 1)
            XCTAssertEqual(supported, AthenalUIState.currentVersion)
        }
        XCTAssertEqual(try Data(contentsOf: store.fileURL), original)

        XCTAssertThrowsError(try store.save(AthenalUIState(
            workspaces: [AthenalWorkspace(name: "Old writer")],
        )))
        XCTAssertEqual(try Data(contentsOf: store.fileURL), original)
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
        XCTAssertEqual(loaded.version, AthenalUIState.currentVersion)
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
        XCTAssertEqual(loaded.version, AthenalUIState.currentVersion)
    }

    func testScreenCustomNameRoundTripAndLegacyDefault() throws {
        let (store, directory) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        let named = AthenalTab(sessionID: "session-1", customName: "Build & Test")
        let unnamed = AthenalTab(sessionID: "session-2")
        let state = AthenalUIState(
            workspaces: [AthenalWorkspace(name: "Work", tabs: [named, unnamed])],
        )
        try store.save(state)

        let loaded = try XCTUnwrap(try store.load())
        let tabs = try XCTUnwrap(loaded.workspaces.first?.tabs)
        XCTAssertEqual(tabs[0].customName, "Build & Test")
        XCTAssertNil(tabs[1].customName)
        XCTAssertEqual(loaded.version, AthenalUIState.currentVersion)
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

    func testScreenExpansionAndRunnerAccentRoundTrip() throws {
        let (store, directory) = temporaryStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        let collapsed = AthenalTab(sessionID: "session-1", isExpanded: false)
        let runner = AthenalRunner(
            name: "Build",
            kind: .remote,
            sshTarget: "build@example.com",
            accent: .teal,
        )
        let state = AthenalUIState(
            workspaces: [AthenalWorkspace(name: "Work", tabs: [collapsed])],
            runners: [AthenalRunner.local(), runner],
        )
        try store.save(state)

        let loaded = try XCTUnwrap(try store.load())
        XCTAssertFalse(try XCTUnwrap(loaded.workspaces.first?.tabs.first).isExpanded)
        XCTAssertEqual(loaded.runners.last?.accent, .teal)
        XCTAssertNil(loaded.runners.first?.accent)
        XCTAssertEqual(loaded.version, AthenalUIState.currentVersion)
    }

    func testLeftAndAboveSplitsInsertOnTheCorrectSide() {
        var horizontalTab = AthenalTab(sessionID: "original")
        let originalPane = horizontalTab.panes[0]
        let leftPane = AthenalPane(sessionID: "left")
        XCTAssertTrue(horizontalTab.split(
            paneID: originalPane.id,
            placement: .left,
            with: leftPane,
        ))
        XCTAssertEqual(horizontalTab.layout.paneIDs, [leftPane.id, originalPane.id])
        if case let .split(_, axis, _, first, second) = horizontalTab.layout {
            XCTAssertEqual(axis, .horizontal)
            XCTAssertEqual(first.paneIDs, [leftPane.id])
            XCTAssertEqual(second.paneIDs, [originalPane.id])
        } else {
            XCTFail("Expected a horizontal split")
        }
        XCTAssertEqual(horizontalTab.selectedPaneID, leftPane.id)

        var verticalTab = AthenalTab(sessionID: "original")
        let lowerPane = verticalTab.panes[0]
        let upperPane = AthenalPane(sessionID: "upper")
        XCTAssertTrue(verticalTab.split(
            paneID: lowerPane.id,
            placement: .above,
            with: upperPane,
        ))
        XCTAssertEqual(verticalTab.layout.paneIDs, [upperPane.id, lowerPane.id])
        if case let .split(_, axis, _, first, second) = verticalTab.layout {
            XCTAssertEqual(axis, .vertical)
            XCTAssertEqual(first.paneIDs, [upperPane.id])
            XCTAssertEqual(second.paneIDs, [lowerPane.id])
        } else {
            XCTFail("Expected a vertical split")
        }
        XCTAssertEqual(verticalTab.selectedPaneID, upperPane.id)
    }

    func testSwappingPanesPreservesSplitTreeAndRatios() {
        let a = AthenalPane(sessionID: "a")
        let b = AthenalPane(sessionID: "b")
        let c = AthenalPane(sessionID: "c")
        let rootSplitID = UUID()
        let nestedSplitID = UUID()
        let nested = AthenalLayoutNode.split(
            id: nestedSplitID,
            axis: .vertical,
            ratio: 0.7,
            first: .pane(b.id),
            second: .pane(c.id),
        )
        let layout = AthenalLayoutNode.split(
            id: rootSplitID,
            axis: .horizontal,
            ratio: 0.3,
            first: .pane(a.id),
            second: nested,
        )
        var tab = AthenalTab(panes: [a, b, c], layout: layout, selectedPaneID: b.id)

        XCTAssertTrue(tab.swapPanes(a.id, c.id))
        XCTAssertEqual(tab.layout.paneIDs, [c.id, b.id, a.id])
        XCTAssertEqual(tab.selectedPaneID, a.id)
        guard case let .split(rootID, rootAxis, rootRatio, rootFirst, rootSecond) = tab.layout,
              case let .split(nestedID, nestedAxis, nestedRatio, nestedFirst, nestedSecond) = rootSecond
        else {
            XCTFail("Swapping must not flatten the split tree")
            return
        }
        XCTAssertEqual(rootID, rootSplitID)
        XCTAssertEqual(rootAxis, .horizontal)
        XCTAssertEqual(rootRatio, 0.3)
        XCTAssertEqual(rootFirst, .pane(c.id))
        XCTAssertEqual(nestedID, nestedSplitID)
        XCTAssertEqual(nestedAxis, .vertical)
        XCTAssertEqual(nestedRatio, 0.7)
        XCTAssertEqual(nestedFirst, .pane(b.id))
        XCTAssertEqual(nestedSecond, .pane(a.id))
    }

    func testDeletingWorkspaceSelectsNeighborOrCreatesDefault() {
        let first = AthenalWorkspace(name: "One", sortOrder: 0)
        let second = AthenalWorkspace(name: "Two", sortOrder: 1)
        let third = AthenalWorkspace(name: "Three", sortOrder: 2)
        var state = AthenalUIState(
            workspaces: [first, second, third],
            selectedWorkspaceID: second.id,
        )

        XCTAssertTrue(state.deletingWorkspace(second.id, fallbackName: "General"))
        XCTAssertEqual(state.workspaces.map(\.name), ["One", "Three"])
        XCTAssertEqual(state.workspaces.map(\.sortOrder), [0, 1])
        XCTAssertEqual(state.selectedWorkspaceID, third.id)

        XCTAssertTrue(state.deletingWorkspace(first.id, fallbackName: "General"))
        XCTAssertTrue(state.deletingWorkspace(third.id, fallbackName: "General"))
        XCTAssertEqual(state.workspaces.map(\.name), ["General"])
        XCTAssertEqual(state.selectedWorkspaceID, state.workspaces.first?.id)
        XCTAssertEqual(state.workspaces.first?.tabs.count, 0)
    }

    func testMovingExistingSessionMergesScreensWithoutCreatingPaneTwice() {
        let firstScreen = AthenalTab(sessionID: "session-1")
        let secondScreen = AthenalTab(sessionID: "session-2")
        var workspace = AthenalWorkspace(
            name: "Work",
            sessionIDs: ["session-1", "session-2"],
            tabs: [firstScreen, secondScreen],
            selectedTabID: secondScreen.id,
        )

        XCTAssertTrue(workspace.moveSession("session-2", toScreen: firstScreen.id))
        XCTAssertEqual(workspace.tabs.count, 1)
        let merged = workspace.tabs[0]
        XCTAssertEqual(merged.id, firstScreen.id)
        XCTAssertEqual(merged.panes.map(\.sessionID), ["session-1", "session-2"])
        XCTAssertEqual(workspace.selectedTabID, firstScreen.id)
        XCTAssertEqual(merged.selectedPaneID, merged.panes.last?.id)
        if case let .split(_, axis, ratio, first, second) = merged.layout {
            XCTAssertEqual(axis, .horizontal)
            XCTAssertEqual(ratio, 0.5)
            XCTAssertEqual(first.paneIDs, [merged.panes[0].id])
            XCTAssertEqual(second.paneIDs, [merged.panes[1].id])
        } else {
            XCTFail("Expected the moved Session to be added as a split pane")
        }

        let focusedBefore = merged.panes.first?.id
        XCTAssertTrue(workspace.moveSession("session-1", toScreen: firstScreen.id))
        XCTAssertEqual(workspace.tabs[0].panes.count, 2)
        XCTAssertEqual(workspace.tabs[0].selectedPaneID, focusedBefore)
    }

    func testMovingBackgroundSessionAddsPaneToExistingScreen() {
        let screen = AthenalTab(sessionID: "session-1")
        var workspace = AthenalWorkspace(
            name: "Work",
            sessionIDs: ["session-1", "session-2"],
            tabs: [screen],
            selectedTabID: screen.id,
        )

        XCTAssertTrue(workspace.moveSession("session-2", toScreen: screen.id))
        XCTAssertEqual(workspace.tabs.count, 1)
        XCTAssertEqual(workspace.tabs[0].panes.map(\.sessionID), ["session-1", "session-2"])
        XCTAssertEqual(workspace.tabs[0].selectedPaneID, workspace.tabs[0].panes.last?.id)
    }

    func testMovingPaneToTopCanChangeHorizontalSplitToVertical() {
        var tab = AthenalTab(sessionID: "left")
        let leftPane = tab.panes[0]
        let rightPane = AthenalPane(sessionID: "right")
        XCTAssertTrue(tab.split(paneID: leftPane.id, placement: .right, with: rightPane))
        XCTAssertEqual(tab.layout.paneIDs, [leftPane.id, rightPane.id])
        if case let .split(_, axis, _, _, _) = tab.layout {
            XCTAssertEqual(axis, .horizontal)
        } else {
            XCTFail("Expected a horizontal split")
        }

        XCTAssertTrue(tab.movePane(leftPane.id, relativeTo: rightPane.id, placement: .above))
        XCTAssertEqual(Set(tab.panes.map(\.id)), Set([leftPane.id, rightPane.id]))
        XCTAssertEqual(tab.panes.count, 2)
        XCTAssertEqual(tab.selectedPaneID, leftPane.id)
        guard case let .split(_, axis, ratio, first, second) = tab.layout else {
            XCTFail("Expected a vertical split after docking above")
            return
        }
        XCTAssertEqual(axis, .vertical)
        XCTAssertEqual(ratio, 0.5)
        XCTAssertEqual(first, .pane(leftPane.id))
        XCTAssertEqual(second, .pane(rightPane.id))
    }

    func testMovingPanePreservesOtherLeavesInNestedLayout() {
        let a = AthenalPane(sessionID: "a")
        let b = AthenalPane(sessionID: "b")
        let c = AthenalPane(sessionID: "c")
        let nested = AthenalLayoutNode.split(
            id: UUID(),
            axis: .vertical,
            ratio: 0.6,
            first: .pane(b.id),
            second: .pane(c.id),
        )
        let layout = AthenalLayoutNode.split(
            id: UUID(),
            axis: .horizontal,
            ratio: 0.4,
            first: .pane(a.id),
            second: nested,
        )
        var tab = AthenalTab(panes: [a, b, c], layout: layout, selectedPaneID: a.id)

        XCTAssertTrue(tab.movePane(a.id, relativeTo: b.id, placement: .below))
        XCTAssertEqual(tab.panes.count, 3)
        XCTAssertEqual(tab.layout.paneIDs.count, 3)
        XCTAssertEqual(Set(tab.layout.paneIDs), Set([a.id, b.id, c.id]))
        XCTAssertEqual(tab.selectedPaneID, a.id)
        guard case let .split(_, axis, ratio, first, second) = tab.layout else {
            XCTFail("Expected the surviving c leaf and the new b/a split")
            return
        }
        XCTAssertEqual(axis, .vertical)
        XCTAssertEqual(ratio, 0.6)
        XCTAssertEqual(second, .pane(c.id))
        guard case let .split(_, innerAxis, innerRatio, innerFirst, innerSecond) = first else {
            XCTFail("Expected the moved pane below b")
            return
        }
        XCTAssertEqual(innerAxis, .vertical)
        XCTAssertEqual(innerRatio, 0.5)
        XCTAssertEqual(innerFirst, .pane(b.id))
        XCTAssertEqual(innerSecond, .pane(a.id))
    }
}
