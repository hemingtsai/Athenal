import Foundation
import XCTest
@testable import AthenalCore

final class RunnerTests: XCTestCase {
    func testNormalizationKeepsTheLocalRunnerFirst() {
        let remote = AthenalRunner(name: " Build ", kind: .remote, sshTarget: " dev@example.com ")
        let extraLocal = AthenalRunner(name: "Other", kind: .local)
        let normalized = AthenalRunner.normalized([remote, extraLocal])
        XCTAssertEqual(normalized.count, 2)
        XCTAssertEqual(normalized.first, AthenalRunner.local())
        XCTAssertEqual(normalized.last?.name, "Build")
        XCTAssertEqual(normalized.last?.sshTarget, "dev@example.com")
        XCTAssertEqual(normalized.last?.id, remote.id)
    }

    func testNormalizationDeduplicatesIDsAndPreservesIncompleteRemoteEntries() {
        let id = UUID()
        let first = AthenalRunner(id: id, name: "One", kind: .remote, sshTarget: "one@example.com")
        let duplicate = AthenalRunner(id: id, name: "Two", kind: .remote, sshTarget: "two@example.com")
        let incomplete = AthenalRunner(name: "Pending", kind: .remote, sshTarget: "  ")
        let normalized = AthenalRunner.normalized([first, duplicate, incomplete])
        XCTAssertEqual(normalized.map(\.name), ["Local", "One", "Pending"])
        XCTAssertNil(normalized.last?.resolvedSSHTarget)
    }

    func testLocalRunnerHasStableIdentity() {
        XCTAssertTrue(AthenalRunner.local().isLocal)
        XCTAssertEqual(AthenalRunner.local().id, AthenalRunner.localID)
        XCTAssertNil(AthenalRunner.local().resolvedSSHTarget)
    }

    func testNormalizationPreservesAccentForLocalAndRemoteRunners() {
        let local = AthenalRunner(
            id: AthenalRunner.localID,
            name: "Local",
            kind: .local,
            accent: .blue,
        )
        let remote = AthenalRunner(
            name: "Build",
            kind: .remote,
            sshTarget: "build@example.com",
            accent: .pink,
        )
        let normalized = AthenalRunner.normalized([local, remote])
        XCTAssertEqual(normalized.first?.accent, .blue)
        XCTAssertEqual(normalized.last?.accent, .pink)
    }
}
