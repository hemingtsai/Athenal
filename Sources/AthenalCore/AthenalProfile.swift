import Foundation

/// A local launch configuration. Profiles only affect newly created local
/// sessions; remote runners do not use them.
public struct AthenalProfile: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    /// Empty means "use the user's login shell".
    public var shell: String
    public var arguments: [String]
    public var environment: [String: String]
    /// Empty means the user's home directory.
    public var workingDirectory: String
    public var startupCommand: String
    public var isDefault: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        shell: String = "",
        arguments: [String] = ["-l"],
        environment: [String: String] = [:],
        workingDirectory: String = "",
        startupCommand: String = "",
        isDefault: Bool = false,
    ) {
        self.id = id
        self.name = name
        self.shell = shell
        self.arguments = arguments
        self.environment = environment
        self.workingDirectory = workingDirectory
        self.startupCommand = startupCommand
        self.isDefault = isDefault
    }

    public static func defaultLocal() -> AthenalProfile {
        AthenalProfile(name: "Local", arguments: ["-l"], isDefault: true)
    }

    public var resolvedWorkingDirectory: String {
        let trimmed = workingDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return NSHomeDirectory() }
        return (trimmed as NSString).expandingTildeInPath
    }

    public var resolvedShell: String? {
        let trimmed = shell.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public var resolvedStartupCommand: String? {
        let trimmed = startupCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

public struct AthenalSettings: Codable, Sendable, Equatable {
    public var notificationsEnabled: Bool
    /// Command overrides. Missing entries use the defaults in AthenalCommands;
    /// an entry with an empty key means the command is explicitly unbound.
    public var keybindings: [String: AthenalKeyCombo]
    /// How long final screens of ended local Sessions remain recoverable.
    public var sessionSnapshotRetentionDays: Int
    /// Total journal-byte budget for those snapshots.
    public var sessionSnapshotTotalMegabytes: Int

    public init(
        notificationsEnabled: Bool = true,
        keybindings: [String: AthenalKeyCombo] = [:],
        sessionSnapshotRetentionDays: Int = 7,
        sessionSnapshotTotalMegabytes: Int = 256,
    ) {
        self.notificationsEnabled = notificationsEnabled
        self.keybindings = keybindings
        self.sessionSnapshotRetentionDays = sessionSnapshotRetentionDays
        self.sessionSnapshotTotalMegabytes = sessionSnapshotTotalMegabytes
    }

    private enum CodingKeys: String, CodingKey {
        case notificationsEnabled, keybindings
        case sessionSnapshotRetentionDays, sessionSnapshotTotalMegabytes
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        notificationsEnabled = try container.decodeIfPresent(Bool.self, forKey: .notificationsEnabled) ?? true
        keybindings = try container.decodeIfPresent([String: AthenalKeyCombo].self, forKey: .keybindings) ?? [:]
        sessionSnapshotRetentionDays = try container.decodeIfPresent(
            Int.self,
            forKey: .sessionSnapshotRetentionDays,
        ) ?? 7
        sessionSnapshotTotalMegabytes = try container.decodeIfPresent(
            Int.self,
            forKey: .sessionSnapshotTotalMegabytes,
        ) ?? 256
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(notificationsEnabled, forKey: .notificationsEnabled)
        try container.encode(keybindings, forKey: .keybindings)
        try container.encode(sessionSnapshotRetentionDays, forKey: .sessionSnapshotRetentionDays)
        try container.encode(sessionSnapshotTotalMegabytes, forKey: .sessionSnapshotTotalMegabytes)
    }
}
