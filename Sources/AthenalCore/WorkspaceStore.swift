import Foundation

/// A local group of sessions. Workspaces are private to this installation and
/// are not synchronised. Session membership is ordered.
public struct AthenalWorkspace: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    public var sortOrder: Int
    public var sessionIDs: [String]
    public var openTabIDs: [String]
    public var selectedTabID: String?
    public var isExpanded: Bool
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        sortOrder: Int = 0,
        sessionIDs: [String] = [],
        openTabIDs: [String] = [],
        selectedTabID: String? = nil,
        isExpanded: Bool = true,
        createdAt: Date = Date(),
    ) {
        self.id = id
        self.name = name
        self.sortOrder = sortOrder
        self.sessionIDs = sessionIDs
        self.openTabIDs = openTabIDs
        self.selectedTabID = selectedTabID
        self.isExpanded = isExpanded
        self.createdAt = createdAt
    }
}

/// The GUI-owned window/workspace layout document. It is an interim home for
/// workspace metadata until the Daemon owns all persistent state.
public struct AthenalUIState: Codable, Sendable, Equatable {
    public var version: Int
    public var workspaces: [AthenalWorkspace]
    public var selectedWorkspaceID: UUID?

    public init(
        version: Int = 1,
        workspaces: [AthenalWorkspace] = [],
        selectedWorkspaceID: UUID? = nil,
    ) {
        self.version = version
        self.workspaces = workspaces
        self.selectedWorkspaceID = selectedWorkspaceID
    }
}

public struct AthenalWorkspaceStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            self.fileURL = HostPaths.supportDirectoryURL.appendingPathComponent("workspace-state.json")
        }
    }

    public func load() throws -> AthenalUIState? {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return nil
        }
        let data = try Data(contentsOf: fileURL)
        return try JSONDecoder().decode(AthenalUIState.self, from: data)
    }

    public func save(_ state: AthenalUIState) throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700],
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(state)
        try data.write(to: fileURL, options: [.atomic])
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: fileURL.path,
        )
    }
}
