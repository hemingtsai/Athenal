import Foundation

public enum AthenalSplitAxis: String, Codable, Sendable, Equatable {
    /// Children are arranged left to right.
    case horizontal
    /// Children are arranged top to bottom.
    case vertical
}

/// Where a newly split pane is inserted relative to the focused pane.
public enum AthenalPanePlacement: String, Sendable, Equatable {
    case left
    case right
    case above
    case below
}

public struct AthenalPane: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var sessionID: String

    public init(id: UUID = UUID(), sessionID: String) {
        self.id = id
        self.sessionID = sessionID
    }
}

/// A binary split tree. Pane nodes reference `AthenalPane.id`, so the same
/// Session can be shown by several panes and tabs without conflating views.
public indirect enum AthenalLayoutNode: Codable, Sendable, Equatable {
    case pane(UUID)
    case split(
        id: UUID,
        axis: AthenalSplitAxis,
        ratio: Double,
        first: AthenalLayoutNode,
        second: AthenalLayoutNode,
    )

    public var paneIDs: [UUID] {
        switch self {
        case let .pane(id):
            [id]
        case let .split(_, _, _, first, second):
            first.paneIDs + second.paneIDs
        }
    }

    public func containsPane(_ target: UUID) -> Bool {
        paneIDs.contains(target)
    }

    public func replacingPane(_ target: UUID, with replacement: AthenalLayoutNode) -> AthenalLayoutNode {
        switch self {
        case let .pane(id):
            id == target ? replacement : self
        case let .split(id, axis, ratio, first, second):
            .split(
                id: id,
                axis: axis,
                ratio: ratio,
                first: first.replacingPane(target, with: replacement),
                second: second.replacingPane(target, with: replacement),
            )
        }
    }

    /// Removes a pane and collapses the parent split into the remaining child.
    /// Returns nil when the removed pane was the only pane in the tab.
    public func removingPane(_ target: UUID) -> AthenalLayoutNode? {
        switch self {
        case let .pane(id):
            return id == target ? nil : self
        case let .split(id, axis, ratio, first, second):
            guard first.containsPane(target) || second.containsPane(target) else { return self }
            let newFirst = first.removingPane(target)
            let newSecond = second.removingPane(target)
            switch (newFirst, newSecond) {
            case let (first?, second?):
                return .split(id: id, axis: axis, ratio: ratio, first: first, second: second)
            case let (first?, nil):
                return first
            case let (nil, second?):
                return second
            case (nil, nil):
                return nil
            }
        }
    }

    /// Exchanges two leaf positions without changing any split node's identity,
    /// axis, or ratio.
    public func swappingPanes(_ first: UUID, _ second: UUID) -> AthenalLayoutNode {
        guard first != second else { return self }
        switch self {
        case let .pane(id):
            if id == first { return .pane(second) }
            if id == second { return .pane(first) }
            return self
        case let .split(id, axis, ratio, firstNode, secondNode):
            return .split(
                id: id,
                axis: axis,
                ratio: ratio,
                first: firstNode.swappingPanes(first, second),
                second: secondNode.swappingPanes(first, second),
            )
        }
    }

    public func updatingRatio(splitID: UUID, ratio: Double) -> AthenalLayoutNode {
        switch self {
        case .pane:
            return self
        case let .split(id, axis, currentRatio, first, second):
            if id == splitID {
                return .split(id: id, axis: axis, ratio: ratio, first: first, second: second)
            }
            return .split(
                id: id,
                axis: axis,
                ratio: currentRatio,
                first: first.updatingRatio(splitID: splitID, ratio: ratio),
                second: second.updatingRatio(splitID: splitID, ratio: ratio),
            )
        }
    }

    /// Drops dangling pane references after decoding or after a session exits.
    public func pruned(to paneIDs: Set<UUID>) -> AthenalLayoutNode? {
        switch self {
        case let .pane(id):
            return paneIDs.contains(id) ? self : nil
        case let .split(id, axis, ratio, first, second):
            let newFirst = first.pruned(to: paneIDs)
            let newSecond = second.pruned(to: paneIDs)
            switch (newFirst, newSecond) {
            case let (first?, second?):
                return .split(id: id, axis: axis, ratio: ratio, first: first, second: second)
            case let (first?, nil):
                return first
            case let (nil, second?):
                return second
            case (nil, nil):
                return nil
            }
        }
    }

}

public struct AthenalTab: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var panes: [AthenalPane]
    public var layout: AthenalLayoutNode
    public var selectedPaneID: UUID?
    public var isExpanded: Bool
    public var customName: String?

    public init(
        id: UUID = UUID(),
        panes: [AthenalPane],
        layout: AthenalLayoutNode,
        selectedPaneID: UUID? = nil,
        isExpanded: Bool = true,
        customName: String? = nil,
    ) {
        self.id = id
        self.panes = panes
        self.layout = layout
        self.selectedPaneID = selectedPaneID ?? panes.first?.id
        self.isExpanded = isExpanded
        self.customName = customName
    }

    public init(
        sessionID: String,
        paneID: UUID = UUID(),
        tabID: UUID = UUID(),
        isExpanded: Bool = true,
        customName: String? = nil,
    ) {
        let pane = AthenalPane(id: paneID, sessionID: sessionID)
        self.init(
            id: tabID,
            panes: [pane],
            layout: .pane(pane.id),
            selectedPaneID: pane.id,
            isExpanded: isExpanded,
            customName: customName,
        )
    }

    private enum CodingKeys: String, CodingKey {
        case id, panes, layout, selectedPaneID, isExpanded, customName
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        panes = try container.decode([AthenalPane].self, forKey: .panes)
        layout = try container.decode(AthenalLayoutNode.self, forKey: .layout)
        selectedPaneID = try container.decodeIfPresent(UUID.self, forKey: .selectedPaneID)
        isExpanded = try container.decodeIfPresent(Bool.self, forKey: .isExpanded) ?? true
        customName = try container.decodeIfPresent(String.self, forKey: .customName)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(panes, forKey: .panes)
        try container.encode(layout, forKey: .layout)
        try container.encodeIfPresent(selectedPaneID, forKey: .selectedPaneID)
        try container.encode(isExpanded, forKey: .isExpanded)
        try container.encodeIfPresent(customName, forKey: .customName)
    }

    public var focusedPaneID: UUID? {
        if let selectedPaneID, panes.contains(where: { $0.id == selectedPaneID }) {
            return selectedPaneID
        }
        return panes.first?.id
    }

    /// Distinct Sessions represented by this tab. Mirrored panes share one
    /// Session, while split panes may belong to different Sessions.
    public var referencedSessionIDs: [String] {
        var seen = Set<String>()
        return panes.map(\.sessionID).filter { seen.insert($0).inserted }
    }

    public func pane(for sessionID: String) -> AthenalPane? {
        panes.first { $0.sessionID == sessionID }
    }

    @discardableResult
    public mutating func split(
        paneID: UUID,
        axis: AthenalSplitAxis,
        with newPane: AthenalPane,
        ratio: Double = 0.5,
    ) -> Bool {
        guard panes.contains(where: { $0.id == paneID }) else { return false }
        let replacement: AthenalLayoutNode = .split(
            id: UUID(),
            axis: axis,
            ratio: min(0.9, max(0.1, ratio)),
            first: .pane(paneID),
            second: .pane(newPane.id),
        )
        layout = layout.replacingPane(paneID, with: replacement)
        panes.append(newPane)
        selectedPaneID = newPane.id
        return true
    }

    @discardableResult
    public mutating func split(
        paneID: UUID,
        placement: AthenalPanePlacement,
        with newPane: AthenalPane,
        ratio: Double = 0.5,
    ) -> Bool {
        guard panes.contains(where: { $0.id == paneID }) else { return false }
        let splitAxis: AthenalSplitAxis
        let first: AthenalLayoutNode
        let second: AthenalLayoutNode
        switch placement {
        case .left:
            splitAxis = .horizontal
            first = .pane(newPane.id)
            second = .pane(paneID)
        case .right:
            splitAxis = .horizontal
            first = .pane(paneID)
            second = .pane(newPane.id)
        case .above:
            splitAxis = .vertical
            first = .pane(newPane.id)
            second = .pane(paneID)
        case .below:
            splitAxis = .vertical
            first = .pane(paneID)
            second = .pane(newPane.id)
        }
        let replacement: AthenalLayoutNode = .split(
            id: UUID(),
            axis: splitAxis,
            ratio: min(0.9, max(0.1, ratio)),
            first: first,
            second: second,
        )
        layout = layout.replacingPane(paneID, with: replacement)
        panes.append(newPane)
        selectedPaneID = newPane.id
        return true
    }

    /// Swaps two pane positions and keeps the dragged (first) pane focused.
    @discardableResult
    public mutating func swapPanes(_ first: UUID, _ second: UUID) -> Bool {
        guard first != second,
              panes.contains(where: { $0.id == first }),
              panes.contains(where: { $0.id == second })
        else { return false }
        layout = layout.swappingPanes(first, second)
        selectedPaneID = first
        return true
    }

    /// Moves one pane to a different side of another pane, collapsing the
    /// source's old split and creating a new split at the drop side. This is
    /// what lets a left/right layout become a top/bottom layout by dragging.
    @discardableResult
    public mutating func movePane(
        _ source: UUID,
        relativeTo target: UUID,
        placement: AthenalPanePlacement,
    ) -> Bool {
        guard source != target,
              panes.contains(where: { $0.id == source }),
              panes.contains(where: { $0.id == target }),
              let withoutSource = layout.removingPane(source),
              withoutSource.containsPane(target)
        else { return false }

        let axis: AthenalSplitAxis
        let first: AthenalLayoutNode
        let second: AthenalLayoutNode
        switch placement {
        case .left:
            axis = .horizontal
            first = .pane(source)
            second = .pane(target)
        case .right:
            axis = .horizontal
            first = .pane(target)
            second = .pane(source)
        case .above:
            axis = .vertical
            first = .pane(source)
            second = .pane(target)
        case .below:
            axis = .vertical
            first = .pane(target)
            second = .pane(source)
        }
        let replacement: AthenalLayoutNode = .split(
            id: UUID(),
            axis: axis,
            ratio: 0.5,
            first: first,
            second: second,
        )
        layout = withoutSource.replacingPane(target, with: replacement)
        selectedPaneID = source
        return true
    }

    /// Returns true when the pane was present. Removing the last pane leaves a
    /// tab with no panes; the app removes such a tab.
    @discardableResult
    public mutating func removePane(_ paneID: UUID) -> Bool {
        guard panes.contains(where: { $0.id == paneID }) else { return false }
        if let newLayout = layout.removingPane(paneID) {
            layout = newLayout
        }
        panes.removeAll { $0.id == paneID }
        if selectedPaneID == paneID {
            selectedPaneID = panes.first?.id
        }
        return true
    }

    public mutating func updateSplitRatio(splitID: UUID, ratio: Double) -> Bool {
        let clamped = min(0.9, max(0.1, ratio))
        let updated = layout.updatingRatio(splitID: splitID, ratio: clamped)
        guard updated != layout else { return false }
        layout = updated
        return true
    }

    public mutating func prune(to sessionIDs: Set<String>) {
        for pane in panes where !sessionIDs.contains(pane.sessionID) {
            removePane(pane.id)
        }
        guard !panes.isEmpty else {
            panes = []
            selectedPaneID = nil
            return
        }

        let knownPaneIDs = Set(panes.map(\.id))
        let sanitized = layout.pruned(to: knownPaneIDs)
        layout = sanitized ?? .pane(panes[0].id)

        // Panes that are not represented in the tree can never be focused.
        let referenced = Set(layout.paneIDs)
        panes.removeAll { !referenced.contains($0.id) }
        if panes.isEmpty {
            selectedPaneID = nil
            return
        }
        if layout.paneIDs.isEmpty {
            layout = .pane(panes[0].id)
        }
        if selectedPaneID == nil || !panes.contains(where: { $0.id == selectedPaneID }) {
            selectedPaneID = panes.first?.id
        }
    }
}

/// A local group of sessions. Workspaces are private to this installation and
/// are not synchronised. Session membership is ordered.
public struct AthenalWorkspace: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    public var sortOrder: Int
    public var sessionIDs: [String]
    public var tabs: [AthenalTab]
    public var selectedTabID: UUID?
    public var isExpanded: Bool
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        sortOrder: Int = 0,
        sessionIDs: [String] = [],
        tabs: [AthenalTab] = [],
        selectedTabID: UUID? = nil,
        isExpanded: Bool = true,
        createdAt: Date = Date(),
    ) {
        self.id = id
        self.name = name
        self.sortOrder = sortOrder
        self.sessionIDs = sessionIDs
        self.tabs = tabs
        self.selectedTabID = selectedTabID
        self.isExpanded = isExpanded
        self.createdAt = createdAt
    }

    public var selectedTab: AthenalTab? {
        if let selectedTabID, let tab = tabs.first(where: { $0.id == selectedTabID }) {
            return tab
        }
        return tabs.first
    }

    public var selectedPane: AthenalPane? {
        guard let selectedTab else { return nil }
        guard let paneID = selectedTab.focusedPaneID else { return nil }
        return selectedTab.panes.first { $0.id == paneID }
    }

    /// Moves an existing Session's view into another Screen in this Workspace.
    /// The Session keeps running; only its pane placement changes. A Session
    /// already present in the target Screen is focused instead of duplicated.
    @discardableResult
    public mutating func moveSession(
        _ sessionID: String,
        toScreen targetScreenID: UUID,
    ) -> Bool {
        guard let targetIndex = tabs.firstIndex(where: { $0.id == targetScreenID }),
              !tabs[targetIndex].panes.isEmpty
        else { return false }

        if let existing = tabs[targetIndex].pane(for: sessionID) {
            tabs[targetIndex].selectedPaneID = existing.id
            selectedTabID = targetScreenID
            isExpanded = true
            return true
        }

        let targetTab = tabs[targetIndex]
        guard let focusedPaneID = targetTab.focusedPaneID ?? targetTab.panes.first?.id else {
            return false
        }
        var updatedTarget = targetTab
        let newPane = AthenalPane(sessionID: sessionID)
        guard updatedTarget.split(
            paneID: focusedPaneID,
            placement: .right,
            with: newPane,
        ) else { return false }

        var updatedTabs: [AthenalTab] = []
        for (index, tab) in tabs.enumerated() {
            if index == targetIndex {
                updatedTabs.append(updatedTarget)
                continue
            }
            var cleaned = tab
            for pane in tab.panes where pane.sessionID == sessionID {
                cleaned.removePane(pane.id)
            }
            if !cleaned.panes.isEmpty {
                updatedTabs.append(cleaned)
            }
        }
        tabs = updatedTabs
        selectedTabID = targetScreenID
        isExpanded = true
        return true
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, sortOrder, sessionIDs, tabs, selectedTabID, isExpanded, createdAt
        case openTabIDs
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        sortOrder = try container.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0
        sessionIDs = try container.decodeIfPresent([String].self, forKey: .sessionIDs) ?? []
        isExpanded = try container.decodeIfPresent(Bool.self, forKey: .isExpanded) ?? true
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()

        if let decodedTabs = try container.decodeIfPresent([AthenalTab].self, forKey: .tabs) {
            tabs = decodedTabs
            selectedTabID = try container
                .decodeIfPresent(String.self, forKey: .selectedTabID)
                .flatMap(UUID.init(uuidString:))
        } else {
            // Version 1 stored one session id per tab and had no pane tree.
            let legacyOpen = try container.decodeIfPresent([String].self, forKey: .openTabIDs) ?? []
            let legacySelected = try container.decodeIfPresent(String.self, forKey: .selectedTabID)
            let migrated = legacyOpen.map { AthenalTab(sessionID: $0) }
            tabs = migrated
            selectedTabID = legacySelected.flatMap { sessionID in
                migrated.first { $0.panes.contains(where: { $0.sessionID == sessionID }) }?.id
            } ?? migrated.last?.id
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(sortOrder, forKey: .sortOrder)
        try container.encode(sessionIDs, forKey: .sessionIDs)
        try container.encode(tabs, forKey: .tabs)
        try container.encodeIfPresent(selectedTabID, forKey: .selectedTabID)
        try container.encode(isExpanded, forKey: .isExpanded)
        try container.encode(createdAt, forKey: .createdAt)
    }
}

/// The Daemon-owned application state document: workspace/window layout,
/// optional per-Session display titles, local profiles, runners, and settings.
/// Ended-session snapshots will move to their own bounded store.
public struct AthenalUIState: Codable, Sendable, Equatable {
    public static let currentVersion = 9
    public var version: Int
    public var workspaces: [AthenalWorkspace]
    public var selectedWorkspaceID: UUID?
    public var profiles: [AthenalProfile]
    public var settings: AthenalSettings
    public var runners: [AthenalRunner]
    public var remoteSessions: [String: AthenalRemoteSessionRecord]
    public var sessionTitles: [String: String]

    public init(
        version: Int = AthenalUIState.currentVersion,
        workspaces: [AthenalWorkspace] = [],
        selectedWorkspaceID: UUID? = nil,
        profiles: [AthenalProfile] = [],
        settings: AthenalSettings = AthenalSettings(),
        runners: [AthenalRunner] = [AthenalRunner.local()],
        remoteSessions: [String: AthenalRemoteSessionRecord] = [:],
        sessionTitles: [String: String] = [:],
    ) {
        self.version = version
        self.workspaces = workspaces
        self.selectedWorkspaceID = selectedWorkspaceID
        self.profiles = profiles
        self.settings = settings
        self.runners = runners
        self.remoteSessions = remoteSessions
        self.sessionTitles = sessionTitles
    }

    private enum CodingKeys: String, CodingKey {
        case version, workspaces, selectedWorkspaceID, profiles, settings, runners, remoteSessions
        case sessionTitles
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        workspaces = try container.decodeIfPresent([AthenalWorkspace].self, forKey: .workspaces) ?? []
        selectedWorkspaceID = try container.decodeIfPresent(UUID.self, forKey: .selectedWorkspaceID)
        profiles = try container.decodeIfPresent([AthenalProfile].self, forKey: .profiles) ?? []
        settings = try container.decodeIfPresent(AthenalSettings.self, forKey: .settings) ?? AthenalSettings()
        runners = try container.decodeIfPresent([AthenalRunner].self, forKey: .runners) ?? [AthenalRunner.local()]
        remoteSessions = try container.decodeIfPresent(
            [String: AthenalRemoteSessionRecord].self,
            forKey: .remoteSessions,
        ) ?? [:]
        sessionTitles = try container.decodeIfPresent(
            [String: String].self,
            forKey: .sessionTitles,
        ) ?? [:]
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(version, forKey: .version)
        try container.encode(workspaces, forKey: .workspaces)
        try container.encodeIfPresent(selectedWorkspaceID, forKey: .selectedWorkspaceID)
        try container.encode(profiles, forKey: .profiles)
        try container.encode(settings, forKey: .settings)
        try container.encode(runners, forKey: .runners)
        try container.encode(remoteSessions, forKey: .remoteSessions)
        try container.encode(sessionTitles, forKey: .sessionTitles)
    }

    /// Removes a Workspace without touching terminal processes. The caller is
    /// responsible for ending the Workspace's Sessions first. Removing the
    /// final Workspace creates a fresh empty default so the application always
    /// has somewhere to open the next Session.
    @discardableResult
    public mutating func deletingWorkspace(
        _ id: UUID,
        fallbackName: String,
    ) -> Bool {
        guard let index = workspaces.firstIndex(where: { $0.id == id }) else { return false }
        let wasSelected = selectedWorkspaceID == id
        workspaces.remove(at: index)
        if workspaces.isEmpty {
            let replacement = AthenalWorkspace(
                name: fallbackName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "General"
                    : fallbackName,
                sortOrder: 0,
            )
            workspaces = [replacement]
            selectedWorkspaceID = replacement.id
            return true
        }
        for workspaceIndex in workspaces.indices {
            workspaces[workspaceIndex].sortOrder = workspaceIndex
        }
        if wasSelected || selectedWorkspaceID == nil {
            selectedWorkspaceID = workspaces[min(index, workspaces.count - 1)].id
        }
        return true
    }
}

public enum AthenalWorkspaceStoreError: Error, LocalizedError, Sendable {
    case futureVersion(found: Int, supported: Int)

    public var errorDescription: String? {
        switch self {
        case let .futureVersion(found, supported):
            AthenalL10n.fmt(
                "The Athenal workspace state uses version %d, but this version supports up to version %d. Update Athenal before opening it.",
                found,
                supported,
            )
        }
    }
}

public struct AthenalWorkspaceStore: Sendable {
    public let fileURL: URL

    public var backupURL: URL {
        let directory = fileURL.deletingLastPathComponent()
        let name = fileURL.deletingPathExtension().lastPathComponent
        return directory.appendingPathComponent("\(name).backup.json")
    }

    public var recoveryDirectoryURL: URL {
        fileURL.deletingLastPathComponent().appendingPathComponent("Recovery", isDirectory: true)
    }

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            self.fileURL = HostPaths.supportDirectoryURL.appendingPathComponent("workspace-state.json")
        }
    }

    public func load() throws -> AthenalUIState? {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: fileURL.path) {
            do {
                let data = try Data(contentsOf: fileURL)
                return try decode(data)
            } catch let error as AthenalWorkspaceStoreError {
                throw error
            } catch {
                try quarantine(fileURL)
            }
        }

        if fileManager.fileExists(atPath: backupURL.path) {
            do {
                let data = try Data(contentsOf: backupURL)
                let state = try decode(data)
                // Restore a valid last-known-good document so later saves have
                // the same starting point as the running Daemon.
                try? writeStateData(data, to: fileURL)
                return state
            } catch let error as AthenalWorkspaceStoreError {
                throw error
            } catch {
                try quarantine(backupURL)
            }
        }
        return nil
    }

    public func save(_ state: AthenalUIState) throws {
        guard state.version <= AthenalUIState.currentVersion else {
            throw AthenalWorkspaceStoreError.futureVersion(
                found: state.version,
                supported: AthenalUIState.currentVersion,
            )
        }
        if let existing = try? Data(contentsOf: fileURL),
           let version = try? versionNumber(in: existing),
           version > AthenalUIState.currentVersion
        {
            throw AthenalWorkspaceStoreError.futureVersion(
                found: version,
                supported: AthenalUIState.currentVersion,
            )
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(state)
        // The backup is written first so a failed main-file write still
        // leaves a complete copy of the attempted state.
        try writeStateData(data, to: backupURL)
        try writeStateData(data, to: fileURL)
    }

    private func decode(_ data: Data) throws -> AthenalUIState {
        let version = try versionNumber(in: data)
        guard version <= AthenalUIState.currentVersion else {
            throw AthenalWorkspaceStoreError.futureVersion(
                found: version,
                supported: AthenalUIState.currentVersion,
            )
        }
        var state = try JSONDecoder().decode(AthenalUIState.self, from: data)
        if state.version < AthenalUIState.currentVersion {
            state.version = AthenalUIState.currentVersion
        }
        return state
    }

    private func versionNumber(in data: Data) throws -> Int {
        struct VersionProbe: Decodable {
            var version: Int?
        }
        return try JSONDecoder().decode(VersionProbe.self, from: data).version ?? 1
    }

    private func writeStateData(_ data: Data, to url: URL) throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700],
        )
        try data.write(to: url, options: [.atomic])
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: url.path,
        )
    }

    private func quarantine(_ url: URL) throws {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: url.path) else { return }
        try fileManager.createDirectory(
            at: recoveryDirectoryURL,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700],
        )
        let name = url.deletingPathExtension().lastPathComponent
        let destination = recoveryDirectoryURL.appendingPathComponent(
            "\(name).corrupt-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(8)).json",
        )
        try fileManager.moveItem(at: url, to: destination)
    }
}
