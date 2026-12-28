import Darwin
import Foundation
import XCTest
@testable import AthenalCore

final class HostForegroundTitleTests: XCTestCase {
    func testProcessNameLookupUsesCurrentProcessGroup() {
        let name = ForegroundProcessName.name(forProcessGroup: getpgrp())
        XCTAssertNotNil(name)
        XCTAssertFalse(name?.isEmpty ?? true)
        XCTAssertNil(ForegroundProcessName.name(forProcessGroup: 0))
    }

    func testHostPublishesForegroundProgramAsAutomaticTitle() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("athenal-title-test-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let helper = directory.appendingPathComponent("pty-helper")
        let helperSource = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/AthenalPtyExec/main.c")
        let compiler = Process()
        compiler.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        compiler.arguments = ["clang", helperSource.path, "-o", helper.path]
        let compilerError = Pipe()
        compiler.standardError = compilerError
        try compiler.run()
        compiler.waitUntilExit()
        let compilerOutput = String(
            data: compilerError.fileHandleForReading.readDataToEndOfFile(),
            encoding: .utf8,
        ) ?? ""
        if compiler.terminationStatus != 0 {
            XCTFail("Could not build the PTY test helper: \(compilerOutput)")
            return
        }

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
        let sessionID = UUID()
        _ = try await client.createSession(
            id: sessionID,
            cwd: directory.path,
            shell: "/bin/zsh",
            arguments: ["-f", "-i"],
            columns: 80,
            rows: 24,
        )
        let readyDeadline = Date().addingTimeInterval(2)
        while Date() < readyDeadline {
            let sessions = try await client.listSessions()
            if (sessions.first(where: { $0.id == sessionID.uuidString })?.journalBytes ?? 0) > 0 {
                break
            }
            try await Task.sleep(for: .milliseconds(80))
        }
        client.input(sessionID: sessionID.uuidString, data: Data("sleep 5\n".utf8))

        var observedTitle: String?
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline {
            let sessions = try await client.listSessions()
            if let session = sessions.first(where: { $0.id == sessionID.uuidString }) {
                observedTitle = session.title
                if session.title == "sleep" {
                    break
                }
            }
            try await Task.sleep(for: .milliseconds(100))
        }

        XCTAssertEqual(observedTitle, "sleep")
        try await client.endSession(sessionID.uuidString)
    }
}
