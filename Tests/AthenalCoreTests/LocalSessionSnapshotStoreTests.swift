import Foundation
import XCTest
@testable import AthenalCore

final class LocalSessionSnapshotStoreTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("athenal-snapshot-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func snapshot(
        id: String = UUID().uuidString,
        exitAt: Date? = nil,
        journal: Data = Data("hello".utf8),
    ) -> LocalSessionSnapshot {
        LocalSessionSnapshot(
            sessionID: id,
            title: "Work",
            cwd: "/tmp",
            shell: "/bin/zsh",
            arguments: ["-l"],
            profileID: UUID().uuidString,
            runnerID: AthenalRunner.localID.uuidString,
            runnerName: "Local",
            createdAt: (exitAt ?? now).addingTimeInterval(-60),
            exitAt: exitAt ?? now,
            exitCode: 0,
            exitSignal: nil,
            cols: 80,
            rows: 24,
            journal: journal,
            journalTruncated: false,
        )
    }

    func testPolicyClampsRetentionAndBudgetsConsistently() {
        let minimum = LocalSessionSnapshotStore.Limits.policy(
            retentionDays: 0,
            totalMegabytes: 1,
            perSessionMegabytes: 99,
        )
        XCTAssertEqual(minimum.retentionInterval, 24 * 60 * 60)
        XCTAssertEqual(minimum.totalBytes, 8 * 1024 * 1024)
        XCTAssertEqual(minimum.perSessionBytes, 8 * 1024 * 1024)

        let maximum = LocalSessionSnapshotStore.Limits.policy(
            retentionDays: 99_999,
            totalMegabytes: 9_999_999,
            perSessionMegabytes: 99_999,
        )
        XCTAssertEqual(maximum.retentionInterval, TimeInterval(3650 * 24 * 60 * 60))
        XCTAssertEqual(maximum.totalBytes, 1_000_000 * 1024 * 1024)
        XCTAssertEqual(maximum.perSessionBytes, 64 * 1024 * 1024)
    }

    func testRoundTripPreservesMetadataAndJournal() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LocalSessionSnapshotStore(directoryURL: directory)
        let snapshot = snapshot(journal: Data("final screen".utf8))
        let evicted = try store.save(snapshot, now: now)
        XCTAssertTrue(evicted.isEmpty)

        let loaded = try XCTUnwrap(try store.loadAll(now: now).first)
        XCTAssertEqual(loaded, snapshot)

        let fileAttributes = try FileManager.default.attributesOfItem(
            atPath: directory.appendingPathComponent("\(snapshot.sessionID).bin").path,
        )
        XCTAssertEqual((fileAttributes[.posixPermissions] as? Int) ?? 0, 0o600)
        let directoryAttributes = try FileManager.default.attributesOfItem(atPath: directory.path)
        XCTAssertEqual((directoryAttributes[.posixPermissions] as? Int) ?? 0, 0o700)
    }

    func testPerSessionLimitKeepsTheNewestBytes() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LocalSessionSnapshotStore(
            directoryURL: directory,
            limits: .init(retentionInterval: 3600, totalBytes: 1000, perSessionBytes: 128),
        )
        let snapshot = snapshot(journal: Data((String(repeating: "x", count: 200) + "6789").utf8))
        _ = try store.save(snapshot, now: now)
        let loaded = try XCTUnwrap(try store.loadAll(now: now).first)
        XCTAssertTrue(loaded.journalTruncated)
        XCTAssertTrue(loaded.journal.starts(with: TerminalJournalTail.resetPrefix))
        XCTAssertTrue(loaded.journal.suffix(4) == Data("6789".utf8))
        XCTAssertLessThanOrEqual(loaded.journal.count, 128)
    }

    func testUnknownSnapshotMetadataVersionIsPreserved() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LocalSessionSnapshotStore(directoryURL: directory)
        let snapshot = snapshot()
        _ = try store.save(snapshot, now: now)
        let metaURL = directory.appendingPathComponent("\(snapshot.sessionID).json")
        let dataURL = directory.appendingPathComponent("\(snapshot.sessionID).bin")
        var object = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: Data(contentsOf: metaURL)) as? [String: Any],
        )
        object["version"] = 99
        try JSONSerialization.data(withJSONObject: object).write(to: metaURL, options: .atomic)

        XCTAssertTrue(try store.loadAll(now: now).isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: metaURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dataURL.path))
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: directory.appendingPathComponent("Recovery").path,
        ))
    }

    func testCorruptSnapshotPayloadIsQuarantinedInsteadOfDeleted() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LocalSessionSnapshotStore(directoryURL: directory)
        let snapshot = snapshot()
        _ = try store.save(snapshot, now: now)
        let metaURL = directory.appendingPathComponent("\(snapshot.sessionID).json")
        let dataURL = directory.appendingPathComponent("\(snapshot.sessionID).bin")
        var bytes = try Data(contentsOf: dataURL)
        bytes.append(0)
        try bytes.write(to: dataURL, options: .atomic)

        XCTAssertTrue(try store.loadAll(now: now).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: metaURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dataURL.path))
        let recovered = try FileManager.default.contentsOfDirectory(
            at: directory.appendingPathComponent("Recovery"),
            includingPropertiesForKeys: nil,
        )
        XCTAssertEqual(recovered.count, 2)
    }

    func testUnreadablePayloadIsNotDeletedOrQuarantined() throws {
        let directory = try temporaryDirectory()
        let store = LocalSessionSnapshotStore(directoryURL: directory)
        let snapshot = snapshot()
        let dataURL = directory.appendingPathComponent("\(snapshot.sessionID).bin")
        let metaURL = directory.appendingPathComponent("\(snapshot.sessionID).json")
        defer {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o600],
                ofItemAtPath: dataURL.path,
            )
            try? FileManager.default.removeItem(at: directory)
        }
        _ = try store.save(snapshot, now: now)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: dataURL.path)

        XCTAssertTrue(try store.loadAll(now: now).isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: metaURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dataURL.path))
    }

    func testInterruptedReplacementRecoversPreviousCompletePair() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LocalSessionSnapshotStore(directoryURL: directory)
        let old = snapshot(journal: Data("old complete screen".utf8))
        _ = try store.save(old, now: now)
        let dataURL = directory.appendingPathComponent("\(old.sessionID).bin")
        let metaURL = directory.appendingPathComponent("\(old.sessionID).json")
        let previousDataURL = directory.appendingPathComponent("\(old.sessionID).bin.previous")
        let previousMetaURL = directory.appendingPathComponent("\(old.sessionID).json.previous")
        try FileManager.default.copyItem(at: dataURL, to: previousDataURL)
        try FileManager.default.copyItem(at: metaURL, to: previousMetaURL)
        try Data("new partial payload".utf8).write(to: dataURL, options: .atomic)

        let loaded = try XCTUnwrap(try store.loadAll(now: now).first)
        XCTAssertEqual(loaded, old)
        XCTAssertFalse(FileManager.default.fileExists(atPath: previousDataURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: previousMetaURL.path))
        let recovered = try FileManager.default.contentsOfDirectory(
            at: directory.appendingPathComponent("Recovery"),
            includingPropertiesForKeys: nil,
        )
        XCTAssertEqual(recovered.count, 2)
    }

    func testSaveRefusesToOverwriteFutureVersionMetadata() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LocalSessionSnapshotStore(directoryURL: directory)
        let snapshot = snapshot()
        _ = try store.save(snapshot, now: now)
        let metaURL = directory.appendingPathComponent("\(snapshot.sessionID).json")
        let dataURL = directory.appendingPathComponent("\(snapshot.sessionID).bin")
        var object = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: Data(contentsOf: metaURL)) as? [String: Any],
        )
        object["version"] = 99
        let futureMeta = try JSONSerialization.data(withJSONObject: object)
        try futureMeta.write(to: metaURL, options: .atomic)
        let originalPayload = try Data(contentsOf: dataURL)

        XCTAssertThrowsError(try store.save(snapshot, now: now)) { error in
            guard case let LocalSessionSnapshotError.newerMetadataVersion(found, supported) = error else {
                XCTFail("Expected newer metadata version error, got \(error)")
                return
            }
            XCTAssertEqual(found, 99)
            XCTAssertEqual(supported, 1)
        }
        XCTAssertEqual(try Data(contentsOf: metaURL), futureMeta)
        XCTAssertEqual(try Data(contentsOf: dataURL), originalPayload)
    }

    func testRetentionRemovesExpiredSnapshots() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let now = Date(timeIntervalSince1970: 1_900_000_000)
        let store = LocalSessionSnapshotStore(
            directoryURL: directory,
            limits: .init(retentionInterval: 30 * 24 * 3600, totalBytes: 1000, perSessionBytes: 100),
        )
        let oldID = UUID().uuidString
        let newID = UUID().uuidString
        _ = try store.save(snapshot(id: oldID, exitAt: now.addingTimeInterval(-10 * 24 * 3600)), now: now)
        _ = try store.save(snapshot(id: newID, exitAt: now.addingTimeInterval(-1 * 24 * 3600)), now: now)

        let evicted = try store.setLimits(
            .init(retentionInterval: 7 * 24 * 3600, totalBytes: 1000, perSessionBytes: 100),
            now: now,
        )
        XCTAssertEqual(evicted, [oldID])
        XCTAssertEqual(try store.loadAll(now: now).map(\.sessionID), [newID])
    }

    func testTotalQuotaEvictsOldestSnapshots() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let now = Date(timeIntervalSince1970: 1_950_000_000)
        let store = LocalSessionSnapshotStore(
            directoryURL: directory,
            limits: .init(retentionInterval: 30 * 24 * 3600, totalBytes: 200, perSessionBytes: 100),
        )
        let first = UUID().uuidString
        let second = UUID().uuidString
        let third = UUID().uuidString
        _ = try store.save(
            snapshot(id: first, exitAt: now.addingTimeInterval(-30), journal: Data(repeating: 66, count: 100)),
            now: now,
        )
        _ = try store.save(
            snapshot(id: second, exitAt: now.addingTimeInterval(-20), journal: Data(repeating: 67, count: 100)),
            now: now,
        )
        let evicted = try store.save(
            snapshot(id: third, exitAt: now.addingTimeInterval(-10), journal: Data(repeating: 65, count: 100)),
            now: now,
        )
        XCTAssertEqual(evicted, [first])
        XCTAssertEqual(try store.loadAll(now: now).map(\.sessionID), [second, third])
    }

    func testCorruptMetadataIsRemoved() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LocalSessionSnapshotStore(directoryURL: directory)
        let snapshot = snapshot()
        _ = try store.save(snapshot, now: now)
        let metaURL = directory.appendingPathComponent("\(snapshot.sessionID).json")
        try Data("not json".utf8).write(to: metaURL)
        XCTAssertTrue(try store.loadAll(now: now).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: metaURL.path))
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: directory.appendingPathComponent("\(snapshot.sessionID).bin").path,
        ))
    }

    func testRemoveDeletesBothFiles() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LocalSessionSnapshotStore(directoryURL: directory)
        let snapshot = snapshot()
        _ = try store.save(snapshot, now: now)
        try store.remove(sessionID: snapshot.sessionID)
        XCTAssertTrue(try store.loadAll(now: now).isEmpty)
    }

    func testInvalidSessionIDIsRejected() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LocalSessionSnapshotStore(directoryURL: directory)
        XCTAssertThrowsError(try store.save(snapshot(id: "../escape"), now: now))
    }

    func testDefaultLimitsMatchTheDocumentedRetention() {
        let limits = LocalSessionSnapshotStore.Limits.default
        XCTAssertEqual(limits.retentionInterval, 7 * 24 * 60 * 60)
        XCTAssertEqual(limits.totalBytes, 256 * 1024 * 1024)
        XCTAssertEqual(limits.perSessionBytes, 4 * 1024 * 1024)
    }
}
