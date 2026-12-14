import AthenalCore
import Foundation

/// In-memory application state for one GUI window group. The Daemon owns and
/// persists the Workspace document; the Session Host owns terminal processes.
@MainActor
final class AppModel {
    let host: HostClient
    let daemon: DaemonClient

    private(set) var state: AthenalUIState
    private(set) var sessions: [String: HostSessionSummary] = [:]
    var onChange: (() -> Void)?
    var onError: ((String) -> Void)?
    private var isSaving = false
    private var needsSave = false

    private init(host: HostClient, daemon: DaemonClient, state: AthenalUIState) {
        self.host = host
        self.daemon = daemon
        self.state = state
    }

    static func load(
        host: HostClient,
        daemon: DaemonClient,
    ) async throws -> AppModel {
        let loaded = try await daemon.loadState()
        let summaries = try await host.listSessions()
        let model = AppModel(host: host, daemon: daemon, state: loaded.state ?? AthenalUIState())
        for summary in summaries {
            model.sessions[summary.id] = summary
        }
        try await model.bootstrap(hadSavedState: loaded.hadState)
        model.installHostObservers()
        return model
    }

    // MARK: - Queries

    var workspaces: [AthenalWorkspace] { state.workspaces }

    var selectedWorkspace: AthenalWorkspace? {
        if let id = state.selectedWorkspaceID, let workspace = state.workspaces.first(where: { $0.id == id }) {
            return workspace
        }
        return state.workspaces.first
    }

    var activeSessionID: String? {
        guard let workspace = selectedWorkspace else { return nil }
        guard let selected = workspace.selectedTabID, workspace.openTabIDs.contains(selected) else { return nil }
        return selected
    }

    var openTabs: [String] {
        selectedWorkspace?.openTabIDs ?? []
    }

    func session(_ id: String) -> HostSessionSummary? {
        sessions[id]
    }

    func title(forSession id: String) -> String {
        sessions[id]?.title ?? "Session"
    }

    func cwd(forSession id: String) -> String {
        sessions[id]?.cwd ?? NSHomeDirectory()
    }

    // MARK: - Bootstrap and reconciliation

    private func bootstrap(hadSavedState: Bool) async throws {
        if state.workspaces.isEmpty {
            let workspace = AthenalWorkspace(name: "General", sortOrder: 0)
            state.workspaces = [workspace]
            state.selectedWorkspaceID = workspace.id
        }

        if state.selectedWorkspaceID == nil
            || !state.workspaces.contains(where: { $0.id == state.selectedWorkspaceID })
        {
            state.selectedWorkspaceID = state.workspaces.first?.id
        }

        adoptUnassignedSessions()
        cleanWorkspaces()

        if !hadSavedState {
            if let workspace = selectedWorkspace,
               workspace.openTabIDs.isEmpty,
               let newest = sessions.values
                   .filter(\.isRunning)
                   .sorted(by: { $0.createdAt > $1.createdAt })
                   .first
            {
                openSession(newest.id)
            } else if let workspace = selectedWorkspace,
                      workspace.openTabIDs.isEmpty,
                      let newest = sessions.values
                          .sorted(by: { $0.createdAt > $1.createdAt })
                          .first
            {
                openSession(newest.id)
            } else if sessions.isEmpty {
                try await createSession()
            }
        }

        persist()
        notify()
    }

    private func adoptUnassignedSessions() {
        var assigned = Set<String>()
        for workspace in state.workspaces {
            assigned.formUnion(workspace.sessionIDs)
        }
        let unassigned = sessions.values
            .filter { !assigned.contains($0.id) }
            .sorted { $0.createdAt < $1.createdAt }
        guard !unassigned.isEmpty, let workspaceID = selectedWorkspace?.id,
              let index = state.workspaces.firstIndex(where: { $0.id == workspaceID })
        else { return }
        for summary in unassigned {
            state.workspaces[index].sessionIDs.append(summary.id)
        }
    }

    private func cleanWorkspaces() {
        let liveIDs = Set(sessions.keys)
        for index in state.workspaces.indices {
            var workspace = state.workspaces[index]
            workspace.sessionIDs = workspace.sessionIDs.filter { liveIDs.contains($0) }
            let memberIDs = Set(workspace.sessionIDs)
            workspace.openTabIDs = workspace.openTabIDs.filter { memberIDs.contains($0) }
            if let selected = workspace.selectedTabID, !workspace.openTabIDs.contains(selected) {
                workspace.selectedTabID = workspace.openTabIDs.last
            }
            if workspace.selectedTabID == nil, !workspace.openTabIDs.isEmpty {
                workspace.selectedTabID = workspace.openTabIDs.last
            }
            state.workspaces[index] = workspace
        }
    }

    private func installHostObservers() {
        host.onLifecycleEvent = { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handleLifecycleEvent(event)
            }
        }
        host.onDisconnect = { [weak self] error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let message = error?.localizedDescription ?? "The Session Host stopped accepting commands."
                self.onError?("Session Host disconnected: \(message)")
            }
        }
    }

    private func handleLifecycleEvent(_ event: HostEvent) {
        switch event.event {
        case HostEventName.exit:
            guard let id = event.session, var summary = sessions[id] else { return }
            summary.isRunning = false
            summary.exitCode = event.exitCode
            summary.exitSignal = event.exitSignal
            summary.exitAt = Date()
            sessions[id] = summary
            notify()
        case HostEventName.ended:
            if let id = event.session {
                sessions.removeValue(forKey: id)
                cleanWorkspaces()
                notify()
            }
        case HostEventName.error:
            if let message = event.error {
                onError?(message)
            }
        default:
            break
        }
    }

    // MARK: - Workspace actions

    func selectWorkspace(_ id: UUID) {
        guard state.workspaces.contains(where: { $0.id == id }) else { return }
        state.selectedWorkspaceID = id
        persist()
        notify()
    }

    func toggleWorkspaceExpanded(_ id: UUID) {
        guard let index = state.workspaces.firstIndex(where: { $0.id == id }) else { return }
        state.workspaces[index].isExpanded.toggle()
        persist()
        notify()
    }

    func createWorkspace(named rawName: String) {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let nextOrder = (state.workspaces.map(\.sortOrder).max() ?? -1) + 1
        let workspace = AthenalWorkspace(name: name, sortOrder: nextOrder)
        state.workspaces.append(workspace)
        state.selectedWorkspaceID = workspace.id
        persist()
        notify()
    }

    func renameWorkspace(_ id: UUID, to rawName: String) {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = state.workspaces.firstIndex(where: { $0.id == id }) else { return }
        state.workspaces[index].name = name
        persist()
        notify()
    }

    // MARK: - Session and tab actions

    func createSession(in requestedWorkspaceID: UUID? = nil) async throws {
        let workspaceID = requestedWorkspaceID ?? selectedWorkspace?.id
        guard let workspaceID else { return }
        let id = UUID()
        let summary = try await host.createSession(
            id: id,
            cwd: NSHomeDirectory(),
            columns: 100,
            rows: 30,
        )
        sessions[summary.id] = summary
        guard let index = state.workspaces.firstIndex(where: { $0.id == workspaceID }) else { return }
        if !state.workspaces[index].sessionIDs.contains(summary.id) {
            state.workspaces[index].sessionIDs.append(summary.id)
        }
        if !state.workspaces[index].openTabIDs.contains(summary.id) {
            state.workspaces[index].openTabIDs.append(summary.id)
        }
        state.workspaces[index].selectedTabID = summary.id
        state.workspaces[index].isExpanded = true
        state.selectedWorkspaceID = workspaceID
        persist()
        notify()
    }

    func openSession(_ sessionID: String) {
        guard let index = state.workspaces.firstIndex(where: { $0.sessionIDs.contains(sessionID) }) else {
            return
        }
        state.workspaces[index].isExpanded = true
        if !state.workspaces[index].openTabIDs.contains(sessionID) {
            state.workspaces[index].openTabIDs.append(sessionID)
        }
        state.workspaces[index].selectedTabID = sessionID
        state.selectedWorkspaceID = state.workspaces[index].id
        persist()
        notify()
    }

    func selectTab(_ sessionID: String) {
        guard let workspaceID = selectedWorkspace?.id,
              let index = state.workspaces.firstIndex(where: { $0.id == workspaceID }),
              state.workspaces[index].openTabIDs.contains(sessionID)
        else { return }
        state.workspaces[index].selectedTabID = sessionID
        persist()
        notify()
    }

    func closeTab(_ sessionID: String) {
        guard let workspaceID = selectedWorkspace?.id,
              let index = state.workspaces.firstIndex(where: { $0.id == workspaceID })
        else { return }
        if let position = state.workspaces[index].openTabIDs.firstIndex(of: sessionID) {
            state.workspaces[index].openTabIDs.remove(at: position)
            if state.workspaces[index].selectedTabID == sessionID {
                let remaining = state.workspaces[index].openTabIDs
                if remaining.isEmpty {
                    state.workspaces[index].selectedTabID = nil
                } else {
                    state.workspaces[index].selectedTabID = remaining[min(position, remaining.count - 1)]
                }
            }
        }
        persist()
        notify()
    }

    // MARK: - Terminal metadata

    func updateTitle(sessionID: String, title: String) {
        guard var summary = sessions[sessionID], summary.title != title else { return }
        summary.title = title
        sessions[sessionID] = summary
        host.setTitle(sessionID: sessionID, title: title)
        notify()
    }

    func updateCwd(sessionID: String, cwd: String) {
        guard var summary = sessions[sessionID], summary.cwd != cwd else { return }
        summary.cwd = cwd
        sessions[sessionID] = summary
        host.setCwd(sessionID: sessionID, cwd: cwd)
        notify()
    }

    // MARK: - Persistence

    private func persist() {
        guard !isSaving else {
            needsSave = true
            return
        }
        isSaving = true
        let snapshot = state
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.daemon.saveState(snapshot)
                self.isSaving = false
                if self.needsSave {
                    self.needsSave = false
                    self.persist()
                }
            } catch {
                self.isSaving = false
                self.needsSave = false
                self.onError?("Could not save workspace state: \(error.localizedDescription)")
            }
        }
    }

    private func notify() {
        onChange?()
    }
}
