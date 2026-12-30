import CryptoKit
import Foundation

/// A final-screen snapshot for a local Session. Remote Sessions keep running
/// in tmux and are restored from their own durable records instead.
public struct LocalSessionSnapshot: Sendable, Equatable {
    public var sessionID: String
    public var title: String
    public var cwd: String
    public var shell: String
    public var arguments: [String]
    public var profileID: String?
    public var runnerID: String?
    public var runnerName: String?
    public var createdAt: Date
    public var exitAt: Date
    public var exitCode: Int32?
    public var exitSignal: Int32?
    public var cols: Int
    public var rows: Int
    public var journal: Data
    public var journalTruncated: Bool

    public init(
        sessionID: String,
        title: String,
        cwd: String,
        shell: String,
        arguments: [String],
        profileID: String? = nil,
        runnerID: String? = nil,
        runnerName: String? = nil,
        createdAt: Date,
        exitAt: Date,
        exitCode: Int32? = nil,
        exitSignal: Int32? = nil,
        cols: Int,
        rows: Int,
        journal: Data,
        journalTruncated: Bool = false,
    ) {
        self.sessionID = sessionID
        self.title = title
        self.cwd = cwd
        self.shell = shell
        self.arguments = arguments
        self.profileID = profileID
        self.runnerID = runnerID
        self.runnerName = runnerName
        self.createdAt = createdAt
        self.exitAt = exitAt
        self.exitCode = exitCode
        self.exitSignal = exitSignal
        self.cols = cols
        self.rows = rows
        self.journal = journal
        self.journalTruncated = journalTruncated
    }
}

public enum LocalSessionSnapshotError: Error, LocalizedError {
    case invalidSessionID
    case newerMetadataVersion(found: Int, supported: Int)

    public var errorDescription: String? {
        switch self {
        case .invalidSessionID: AthenalL10n.tr("A snapshot requires a UUID session id.")
        case let .newerMetadataVersion(found, supported):
            AthenalL10n.fmt(
                "A snapshot uses metadata version %d, but this app supports up to version %d.",
                found,
                supported,
            )
        }
    }
}

/// Bounded, file-backed history for ended local Sessions. Each snapshot has a
/// metadata JSON file and a journal payload. Quotas are measured in journal
/// bytes and are enforced oldest-first whenever a snapshot is written or the
/// policy changes.
public final class LocalSessionSnapshotStore: @unchecked Sendable {
    public struct Limits: Sendable, Equatable {
        public var retentionInterval: TimeInterval
        public var totalBytes: Int
        public var perSessionBytes: Int

        public init(
            retentionInterval: TimeInterval,
            totalBytes: Int,
            perSessionBytes: Int,
        ) {
            self.retentionInterval = retentionInterval
            self.totalBytes = totalBytes
            self.perSessionBytes = perSessionBytes
        }

        public static let `default` = Limits(
            retentionInterval: 7 * 24 * 60 * 60,
            totalBytes: 256 * 1024 * 1024,
            perSessionBytes: 4 * 1024 * 1024,
        )

        /// Applies the same bounds as the Host settings UI. Both the saved
        /// startup policy and live policy updates go through this so they
        /// cannot disagree.
        public static func policy(
            retentionDays: Int,
            totalMegabytes: Int,
            perSessionMegabytes: Int,
        ) -> Limits {
            let retentionDays = max(1, min(retentionDays, 3650))
            let totalMegabytes = max(8, min(totalMegabytes, 1_000_000))
            let perSessionMegabytes = max(
                1,
                min(perSessionMegabytes, totalMegabytes, 64),
            )
            return Limits(
                retentionInterval: TimeInterval(retentionDays) * 24 * 60 * 60,
                totalBytes: totalMegabytes * 1024 * 1024,
                perSessionBytes: perSessionMegabytes * 1024 * 1024,
            )
        }
    }

    private static let metadataVersion = 1
    private let directoryURL: URL
    private let fileManager: FileManager
    private let lock = NSLock()
    private var currentLimits: Limits

    public init(
        directoryURL: URL = HostPaths.supportDirectoryURL
            .appendingPathComponent("Snapshots", isDirectory: true),
        limits: Limits = .default,
    ) {
        self.directoryURL = directoryURL
        fileManager = FileManager.default
        currentLimits = limits
    }

    public var limits: Limits {
        lock.lock()
        defer { lock.unlock() }
        return currentLimits
    }

    public func setLimits(_ limits: Limits, now: Date = Date()) throws -> Set<String> {
        lock.lock()
        defer { lock.unlock() }
        currentLimits = limits
        return try pruneLocked(now: now)
    }

    public func save(_ snapshot: LocalSessionSnapshot, now: Date = Date()) throws -> Set<String> {
        lock.lock()
        defer { lock.unlock() }
        guard UUID(uuidString: snapshot.sessionID) != nil else {
            throw LocalSessionSnapshotError.invalidSessionID
        }
        try ensureDirectoryLocked()
        recoverPreviousPairIfNeededLocked(sessionID: snapshot.sessionID)
        let existingMetaURL = metadataURL(for: snapshot.sessionID)
        for url in [existingMetaURL, previousMetadataURL(for: snapshot.sessionID)] {
            if let metaData = try? Data(contentsOf: url),
               let version = try? metadataVersion(in: metaData),
               version > Self.metadataVersion
            {
                throw LocalSessionSnapshotError.newerMetadataVersion(
                    found: version,
                    supported: Self.metadataVersion,
                )
            }
        }

        var limited = snapshot
        if limited.journal.count > currentLimits.perSessionBytes {
            limited.journal = TerminalJournalTail.trim(
                limited.journal,
                maxBytes: currentLimits.perSessionBytes,
            ).data
            limited.journalTruncated = true
        }

        let metadata = Metadata(
            version: Self.metadataVersion,
            sessionID: limited.sessionID,
            title: limited.title,
            cwd: limited.cwd,
            shell: limited.shell,
            arguments: limited.arguments,
            profileID: limited.profileID,
            runnerID: limited.runnerID,
            runnerName: limited.runnerName,
            createdAt: limited.createdAt,
            exitAt: limited.exitAt,
            exitCode: limited.exitCode,
            exitSignal: limited.exitSignal,
            cols: limited.cols,
            rows: limited.rows,
            journalBytes: limited.journal.count,
            journalTruncated: limited.journalTruncated,
            journalDigest: Self.digest(limited.journal),
        )
        let metadataData = try JSONEncoder().encode(metadata)
        let dataURL = binaryURL(for: limited.sessionID)
        let metaURL = metadataURL(for: limited.sessionID)
        let previousDataURL = previousBinaryURL(for: limited.sessionID)
        let previousMetaURL = previousMetadataURL(for: limited.sessionID)
        try? fileManager.removeItem(at: previousDataURL)
        try? fileManager.removeItem(at: previousMetaURL)
        if fileManager.fileExists(atPath: dataURL.path),
           fileManager.fileExists(atPath: metaURL.path)
        {
            try fileManager.copyItem(at: metaURL, to: previousMetaURL)
            try fileManager.copyItem(at: dataURL, to: previousDataURL)
            setPermissionsLocked(previousMetaURL)
            setPermissionsLocked(previousDataURL)
        }
        try limited.journal.write(to: dataURL, options: .atomic)
        try metadataData.write(to: metaURL, options: .atomic)
        setPermissionsLocked(dataURL)
        setPermissionsLocked(metaURL)
        removePreviousPairLocked(sessionID: limited.sessionID)
        return try pruneLocked(now: now)
    }

    public func loadAll(now: Date = Date()) throws -> [LocalSessionSnapshot] {
        lock.lock()
        defer { lock.unlock() }
        guard fileManager.fileExists(atPath: directoryURL.path) else {
            return []
        }
        let validated = try entriesLocked(validatePayloads: true)
        let entries = prunedLocked(validated, now: now).remaining
        var snapshots: [LocalSessionSnapshot] = []
        for entry in entries {
            guard let data = entry.payload else { continue }
            var metadata = entry.metadata
            var journal = data
            if journal.count > currentLimits.perSessionBytes {
                journal = TerminalJournalTail.trim(
                    journal,
                    maxBytes: currentLimits.perSessionBytes,
                ).data
                metadata.journalTruncated = true
            }
            snapshots.append(LocalSessionSnapshot(
                sessionID: metadata.sessionID,
                title: metadata.title,
                cwd: metadata.cwd,
                shell: metadata.shell,
                arguments: metadata.arguments,
                profileID: metadata.profileID,
                runnerID: metadata.runnerID,
                runnerName: metadata.runnerName,
                createdAt: metadata.createdAt,
                exitAt: metadata.exitAt,
                exitCode: metadata.exitCode,
                exitSignal: metadata.exitSignal,
                cols: metadata.cols,
                rows: metadata.rows,
                journal: journal,
                journalTruncated: metadata.journalTruncated,
            ))
        }
        return snapshots.sorted { $0.createdAt < $1.createdAt }
    }

    public func remove(sessionID: String) throws {
        guard UUID(uuidString: sessionID) != nil else { return }
        lock.lock()
        defer { lock.unlock() }
        let metaURL = metadataURL(for: sessionID)
        if let data = try? Data(contentsOf: metaURL),
           let version = try? metadataVersion(in: data),
           version < 1 || version > Self.metadataVersion
        {
            // Preserve documents written by a newer format. They may be
            // readable after an application update.
            return
        }
        try removeFilesLocked(sessionID: sessionID)
    }

    // MARK: - File management

    private func ensureDirectoryLocked() throws {
        if !fileManager.fileExists(atPath: directoryURL.path) {
            try fileManager.createDirectory(
                at: directoryURL,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700],
            )
        }
        try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directoryURL.path)
    }

    private func setPermissionsLocked(_ url: URL) {
        try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private func binaryURL(for sessionID: String) -> URL {
        directoryURL.appendingPathComponent("\(sessionID).bin")
    }

    private func metadataURL(for sessionID: String) -> URL {
        directoryURL.appendingPathComponent("\(sessionID).json")
    }

    private func previousBinaryURL(for sessionID: String) -> URL {
        binaryURL(for: sessionID).appendingPathExtension("previous")
    }

    private func previousMetadataURL(for sessionID: String) -> URL {
        metadataURL(for: sessionID).appendingPathExtension("previous")
    }

    private func removePreviousPairLocked(sessionID: String) {
        try? fileManager.removeItem(at: previousBinaryURL(for: sessionID))
        try? fileManager.removeItem(at: previousMetadataURL(for: sessionID))
    }

    private func removeFilesLocked(sessionID: String) throws {
        let dataURL = binaryURL(for: sessionID)
        let metaURL = metadataURL(for: sessionID)
        if fileManager.fileExists(atPath: dataURL.path) {
            try fileManager.removeItem(at: dataURL)
        }
        if fileManager.fileExists(atPath: metaURL.path) {
            try fileManager.removeItem(at: metaURL)
        }
    }

    private struct LoadedPair {
        let metadata: Metadata
        let data: Data?
        let dataBytes: Int
    }

    private enum PairInspection {
        case valid(LoadedPair)
        case unknownVersion(Int)
        case invalid
        case unreadable
    }

    private func inspectPairLocked(
        sessionID: String,
        metaURL: URL,
        dataURL: URL,
        loadPayload: Bool,
    ) -> PairInspection {
        guard let metaData = try? Data(contentsOf: metaURL),
              let version = try? metadataVersion(in: metaData)
        else { return .invalid }
        guard version >= 1, version <= Self.metadataVersion else {
            return .unknownVersion(version)
        }
        guard let metadata = try? JSONDecoder().decode(Metadata.self, from: metaData),
              metadata.sessionID == sessionID
        else { return .invalid }

        let data: Data?
        let dataBytes: Int
        if loadPayload {
            guard fileManager.fileExists(atPath: dataURL.path) else { return .invalid }
            guard let loaded = try? Data(contentsOf: dataURL) else { return .unreadable }
            data = loaded
            dataBytes = loaded.count
        } else {
            guard let values = try? dataURL.resourceValues(forKeys: [.fileSizeKey]),
                  let size = values.fileSize
            else { return .invalid }
            data = nil
            dataBytes = size
        }
        if let data {
            guard metadata.journalBytes == data.count,
                  metadata.journalDigest.map({ $0 == Self.digest(data) }) ?? true
            else { return .invalid }
        } else if metadata.journalBytes != dataBytes {
            return .invalid
        }
        return .valid(LoadedPair(metadata: metadata, data: data, dataBytes: dataBytes))
    }

    private func recoverPreviousPairIfNeededLocked(sessionID: String) {
        let previousDataURL = previousBinaryURL(for: sessionID)
        let previousMetaURL = previousMetadataURL(for: sessionID)
        guard fileManager.fileExists(atPath: previousDataURL.path)
            || fileManager.fileExists(atPath: previousMetaURL.path)
        else { return }

        switch inspectPairLocked(
            sessionID: sessionID,
            metaURL: metadataURL(for: sessionID),
            dataURL: binaryURL(for: sessionID),
            loadPayload: true,
        ) {
        case .valid:
            removePreviousPairLocked(sessionID: sessionID)
            return
        case .unknownVersion, .unreadable:
            return
        case .invalid:
            break
        }

        guard case .valid = inspectPairLocked(
            sessionID: sessionID,
            metaURL: previousMetaURL,
            dataURL: previousDataURL,
            loadPayload: true,
        ) else {
            quarantineFileLocked(previousMetaURL)
            quarantineFileLocked(previousDataURL)
            return
        }

        quarantinePairLocked(sessionID: sessionID)
        do {
            try fileManager.copyItem(
                at: previousDataURL,
                to: binaryURL(for: sessionID),
            )
            try fileManager.copyItem(
                at: previousMetaURL,
                to: metadataURL(for: sessionID),
            )
            setPermissionsLocked(binaryURL(for: sessionID))
            setPermissionsLocked(metadataURL(for: sessionID))
            removePreviousPairLocked(sessionID: sessionID)
        } catch {
            // Leave the previous copy in place for the next retry.
        }
    }

    private func recoverPreviousPairsLocked(names: [String]) {
        for name in names where name.hasSuffix(".json.previous") {
            let sessionID = String(name.dropLast(".json.previous".count))
            guard UUID(uuidString: sessionID) != nil else { continue }
            recoverPreviousPairIfNeededLocked(sessionID: sessionID)
        }
    }

    private struct Entry {
        let sessionID: String
        let metadata: Metadata
        let dataURL: URL
        let metaURL: URL
        let dataBytes: Int
        let payload: Data?
    }

    private func entriesLocked(validatePayloads: Bool = false) throws -> [Entry] {
        guard var names = try? fileManager.contentsOfDirectory(atPath: directoryURL.path) else {
            return []
        }
        recoverPreviousPairsLocked(names: names)
        if let refreshed = try? fileManager.contentsOfDirectory(atPath: directoryURL.path) {
            names = refreshed
        }
        var entries: [Entry] = []
        var knownBinaryNames = Set<String>()
        for name in names {
            guard name.hasSuffix(".json") else { continue }
            let sessionID = String(name.dropLast(".json".count))
            guard UUID(uuidString: sessionID) != nil else { continue }
            let metaURL = metadataURL(for: sessionID)
            let dataURL = binaryURL(for: sessionID)
            switch inspectPairLocked(
                sessionID: sessionID,
                metaURL: metaURL,
                dataURL: dataURL,
                loadPayload: validatePayloads,
            ) {
            case let .valid(pair):
                knownBinaryNames.insert("\(sessionID).bin")
                entries.append(Entry(
                    sessionID: sessionID,
                    metadata: pair.metadata,
                    dataURL: dataURL,
                    metaURL: metaURL,
                    dataBytes: pair.dataBytes,
                    payload: pair.data,
                ))
            case .unknownVersion:
                // Unknown metadata versions are left in place so future
                // updates may restore them. Do not count or prune them.
                knownBinaryNames.insert("\(sessionID).bin")
            case .unreadable:
                // A transient read error is not corruption; keep the pair.
                knownBinaryNames.insert("\(sessionID).bin")
            case .invalid:
                quarantinePairLocked(sessionID: sessionID)
            }
        }
        // Orphan payloads without usable metadata are never listed, but are
        // preserved in the recovery directory rather than deleted.
        for name in names where name.hasSuffix(".bin") && !knownBinaryNames.contains(name) {
            quarantineFileLocked(directoryURL.appendingPathComponent(name))
        }
        return entries
    }

    private func metadataVersion(in data: Data) throws -> Int {
        struct VersionProbe: Decodable {
            var version: Int
        }
        return try JSONDecoder().decode(VersionProbe.self, from: data).version
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data)
            .map { String(format: "%02x", $0) }
            .joined()
    }

    private var recoveryDirectoryURL: URL {
        directoryURL.appendingPathComponent("Recovery", isDirectory: true)
    }

    private func quarantinePairLocked(sessionID: String) {
        let stamp = "\(sessionID)-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(8))"
        quarantineFileLocked(metadataURL(for: sessionID), baseName: stamp)
        quarantineFileLocked(binaryURL(for: sessionID), baseName: stamp)
    }

    private func quarantineFileLocked(_ url: URL, baseName: String? = nil) {
        guard fileManager.fileExists(atPath: url.path) else { return }
        do {
            try fileManager.createDirectory(
                at: recoveryDirectoryURL,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700],
            )
            try? fileManager.setAttributes(
                [.posixPermissions: 0o700],
                ofItemAtPath: recoveryDirectoryURL.path,
            )
            let name: String
            if let baseName {
                name = "\(baseName).\(url.pathExtension)"
            } else {
                name = "\(url.deletingPathExtension().lastPathComponent)-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(8)).\(url.pathExtension)"
            }
            try fileManager.moveItem(
                at: url,
                to: recoveryDirectoryURL.appendingPathComponent(name),
            )
        } catch {
            // Recovery is best-effort; a failed move must not make the
            // snapshot directory unreadable.
        }
    }

    private func prunedLocked(
        _ input: [Entry],
        now: Date,
    ) -> (remaining: [Entry], removed: Set<String>) {
        var entries = input
        var removed = Set<String>()

        let cutoff = now.addingTimeInterval(-currentLimits.retentionInterval)
        let expired = entries.filter { $0.metadata.exitAt < cutoff }
        for entry in expired {
            try? removeFilesLocked(sessionID: entry.sessionID)
            removed.insert(entry.sessionID)
        }
        entries.removeAll { $0.metadata.exitAt < cutoff }

        entries.sort { $0.metadata.exitAt < $1.metadata.exitAt }
        var total = entries.reduce(0) { $0 + $1.dataBytes }
        var index = 0
        while total > currentLimits.totalBytes, index < entries.count {
            let entry = entries[index]
            try? removeFilesLocked(sessionID: entry.sessionID)
            removed.insert(entry.sessionID)
            total -= entry.dataBytes
            index += 1
        }
        if index > 0 {
            entries.removeFirst(index)
        }
        return (entries, removed)
    }

    private func pruneLocked(now: Date) throws -> Set<String> {
        guard fileManager.fileExists(atPath: directoryURL.path) else {
            return []
        }
        let entries = try entriesLocked(validatePayloads: false)
        return prunedLocked(entries, now: now).removed
    }

    private struct Metadata: Codable {
        let version: Int
        let sessionID: String
        let title: String
        let cwd: String
        let shell: String
        let arguments: [String]
        let profileID: String?
        let runnerID: String?
        let runnerName: String?
        let createdAt: Date
        let exitAt: Date
        let exitCode: Int32?
        let exitSignal: Int32?
        let cols: Int
        let rows: Int
        let journalBytes: Int
        var journalTruncated: Bool
        let journalDigest: String?
    }
}
