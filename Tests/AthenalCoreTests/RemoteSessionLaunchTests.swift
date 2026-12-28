import Foundation
import XCTest
@testable import AthenalCore

final class RemoteSessionLaunchTests: XCTestCase {
    func testSessionNameIsDerivedFromHostSession() {
        let id = "0B3D0A4A-8C7E-4C97-9CF0-9D1CAB1E2F30"
        XCTAssertEqual(
            RemoteSessionLaunch.tmuxSessionName(for: id),
            "athenal-0b3d0a4a-8c7e-4c97-9cf0-9d1cab1e2f30",
        )
    }

    func testSSHInvocationRequiresTTYAndKeepsUserSSHConfigTrust() {
        let arguments = RemoteSessionLaunch.sshArguments(
            sessionID: "session-id",
            sshTarget: "dev@example.com",
            attachOnly: false,
        )
        XCTAssertEqual(arguments.first, "-tt")
        XCTAssertTrue(arguments.contains("ServerAliveInterval=15"))
        XCTAssertTrue(arguments.contains("--"))
        XCTAssertEqual(arguments[arguments.count - 2], "dev@example.com")
        XCTAssertFalse(arguments.joined(separator: " ").contains("StrictHostKeyChecking=no"))
    }

    func testAttachOnlyDoesNotCreateANewRemoteSession() {
        let command = RemoteSessionLaunch.remoteCommand(sessionID: "session-id", attachOnly: true)
        XCTAssertTrue(command.contains(AthenalL10n.tr("Athenal: the remote tmux session is no longer running.")))
        XCTAssertFalse(command.contains("new-session"))
    }

    func testKillCommandUsesBatchModeAndTheDedicatedSocket() {
        let arguments = RemoteSessionLaunch.killArguments(
            sessionID: "session-id",
            sshTarget: "dev@example.com",
        )
        XCTAssertTrue(arguments.contains("BatchMode=yes"))
        XCTAssertFalse(arguments.contains("StrictHostKeyChecking=no"))
        XCTAssertTrue(arguments.last?.contains("tmux -L athenal kill-session") == true)
        XCTAssertTrue(arguments.last?.contains("TMUX_TMPDIR=/tmp") == true)
        XCTAssertTrue(RemoteSessionLaunch.killCommand(sessionID: "session-id").contains("athenal-session-id"))
    }

    func testCreateCommandUsesADedicatedTmuxSocketAndHidesStatus() {
        let command = RemoteSessionLaunch.remoteCommand(sessionID: "session-id", attachOnly: false)
        XCTAssertTrue(command.contains("tmux -L athenal"))
        XCTAssertTrue(command.contains("new-session -d"))
        XCTAssertTrue(command.contains("status off"))
        XCTAssertTrue(command.contains("command -v tmux"))
        XCTAssertTrue(command.contains("TMUX_TMPDIR=/tmp"))
    }

    func testRemoteSplitCarriesAnAbsoluteWorkingDirectory() {
        let script = RemoteSessionLaunch.remoteScript(
            sessionID: "session-id",
            attachOnly: false,
            workingDirectory: "/srv/with space/it's here",
        )
        XCTAssertTrue(script.contains("new-session -d -s \"$SESSION\" -c '/srv/with space/it'\\''s here'"))
        XCTAssertTrue(script.contains("new-session -d -s \"$SESSION\" >/dev/null 2>&1 || exit 1"))
    }

    func testRemoteSplitIgnoresRelativeWorkingDirectories() {
        let script = RemoteSessionLaunch.remoteScript(
            sessionID: "session-id",
            attachOnly: false,
            workingDirectory: "relative/path",
        )
        XCTAssertFalse(script.contains("-c '"))
    }

    func testCwdQueryUsesBatchModeAndTheDedicatedSocket() {
        let arguments = RemoteSessionLaunch.cwdArguments(
            sessionID: "session-id",
            sshTarget: "dev@example.com",
        )
        XCTAssertFalse(arguments.contains("-tt"))
        XCTAssertTrue(arguments.contains("BatchMode=yes"))
        XCTAssertTrue(arguments.contains("ServerAliveInterval=2"))
        XCTAssertTrue(arguments.contains("ServerAliveCountMax=2"))
        XCTAssertFalse(arguments.joined(separator: " ").contains("StrictHostKeyChecking=no"))
        XCTAssertEqual(arguments[arguments.count - 2], "dev@example.com")
        let command = arguments.last ?? ""
        XCTAssertTrue(command.contains("tmux -L athenal display-message"))
        XCTAssertTrue(command.contains("pane_current_path"))
        XCTAssertTrue(command.contains("athenal-session-id"))
    }

    func testRemoteCommandCapturesBoundedOutput() {
        let output = RemoteCommand.run(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "printf 'ready\\n'"],
            timeout: 2,
        )
        XCTAssertEqual(output.flatMap { String(data: $0, encoding: .utf8) }, "ready\n")
    }

    func testRemoteCommandHasAHardTimeout() {
        let started = Date()
        let output = RemoteCommand.run(
            executable: URL(fileURLWithPath: "/bin/sleep"),
            arguments: ["5"],
            timeout: 0.2,
        )
        XCTAssertNil(output)
        XCTAssertLessThan(Date().timeIntervalSince(started), 1.5)
    }
}
