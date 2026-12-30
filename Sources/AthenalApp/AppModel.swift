import AppKit
import AthenalCore
import Foundation

/// In-memory application state for one GUI window group. The Daemon owns and
/// persists the Workspace document; the Session Host owns terminal processes.
@MainActor
final class AppModel {
    let host: HostClient
    private var daemon: DaemonClient

    private(set) var state: AthenalUIState
    private(set) var sessions: [String: HostSessionSummary] = [:]
    var onChange: (() -> Void)?
    var onError: ((String) -> Void)?
    var onNotification: ((_ sessionID: String, _ sessionTitle: String, _ subtitle: String?, _ body: String) -> Void)?
    var onRequestNotificationAuthorization: (() -> Void)?
    var isSessionFocused: ((String) -> Bool)?
    private(set) var unreadSessionIDs: Set<String> = []
    private(set) var hostConnected = true
    private var isSaving = false
    private var needsSave = false
    private var saveRetryTask: Task<Void, Never>?
    private var saveFailureCount = 0
    private var unreadPublishTask: Task<Void, Never>?
    private var unreadPublishDesired = false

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
        let settings = loaded.state?.settings ?? AthenalSettings()
        try? await host.setSnapshotPolicy(
            retentionDays: settings.sessionSnapshotRetentionDays,
            totalMegabytes: settings.sessionSnapshotTotalMegabytes,
            perSessionMegabytes: 4,
        )
        let summaries = try await host.listSessions()
        let model = AppModel(host: host, daemon: daemon, state: loaded.state ?? AthenalUIState())
        for summary in summaries {
            model.sessions[summary.id] = summary
            model.rememberRemoteSession(summary)
        }
        model.installHostObservers()
        await model.restoreRemoteSessions()
        try await model.bootstrap(hadSavedState: loaded.hadState)
        model.publishUnreadCount()
        return model
    }

    // MARK: - Queries

    var workspaces: [AthenalWorkspace] { state.workspaces }

    var profiles: [AthenalProfile] { state.profiles }

    var runners: [AthenalRunner] { state.runners }

    var remoteRunners: [AthenalRunner] { state.runners.filter { !$0.isLocal } }

    var localRunner: AthenalRunner {
        state.runners.first(where: \.isLocal) ?? AthenalRunner.local()
    }

    func runner(withID id: UUID?) -> AthenalRunner? {
        guard let id else { return nil }
        return state.runners.first { $0.id == id }
    }

    var settings: AthenalSettings { state.settings }

    var defaultProfile: AthenalProfile {
        state.profiles.first(where: \.isDefault) ?? state.profiles.first ?? AthenalProfile.defaultLocal()
    }

    func profile(withID id: UUID?) -> AthenalProfile? {
        guard let id else { return nil }
        return state.profiles.first { $0.id == id }
    }

    var selectedWorkspace: AthenalWorkspace? {
        if let id = state.selectedWorkspaceID, let workspace = state.workspaces.first(where: { $0.id == id }) {
            return workspace
        }
        return state.workspaces.first
    }

    var selectedTab: AthenalTab? {
        selectedWorkspace?.selectedTab
    }

    var activePaneID: UUID? {
        selectedTab?.focusedPaneID
    }

    var activePane: AthenalPane? {
        guard let tab = selectedTab, let paneID = tab.focusedPaneID else { return nil }
        return tab.panes.first { $0.id == paneID }
    }

    var activeSessionID: String? {
        activePane?.sessionID
    }

    var activeTabID: UUID? {
        selectedTab?.id
    }

    var openTabs: [AthenalTab] {
        selectedWorkspace?.tabs ?? []
    }

    func tab(withID id: UUID) -> AthenalTab? {
        for workspace in state.workspaces {
            if let tab = workspace.tabs.first(where: { $0.id == id }) {
                return tab
            }
        }
        return nil
    }

    /// Sessions belonging to a Workspace but not currently shown in any of its
    /// Screens. They stay reachable through the Sidebar's Background group.
    func backgroundSessionIDs(in workspace: AthenalWorkspace) -> [String] {
        let displayed = Set(workspace.tabs.flatMap(\.referencedSessionIDs))
        return workspace.sessionIDs.filter { !displayed.contains($0) }
    }

    func session(_ id: String) -> HostSessionSummary? {
        sessions[id]
    }

    func title(forSession id: String) -> String {
        if let customTitle = state.sessionTitles[id], !customTitle.isEmpty {
            return customTitle
        }
        return sessions[id]?.title ?? L10n.tr("Session")
    }

    func title(forPane pane: AthenalPane) -> String {
        title(forSession: pane.sessionID)
    }

    func title(forTab tab: AthenalTab) -> String {
        if let customName = tab.customName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !customName.isEmpty
        {
            return customName
        }
        guard let pane = tab.panes.first(where: { $0.id == tab.focusedPaneID }) ?? tab.panes.first else {
            return L10n.tr("Empty")
        }
        return title(forPane: pane)
    }

    func cwd(forSession id: String) -> String {
        sessions[id]?.cwd ?? NSHomeDirectory()
    }

    // MARK: - Bootstrap and reconciliation

    private func bootstrap(hadSavedState: Bool) async throws {
        if state.workspaces.isEmpty {
            let workspace = AthenalWorkspace(name: L10n.tr("General"), sortOrder: 0)
            state.workspaces = [workspace]
            state.selectedWorkspaceID = workspace.id
        }

        if state.selectedWorkspaceID == nil
            || !state.workspaces.contains(where: { $0.id == state.selectedWorkspaceID })
        {
            state.selectedWorkspaceID = state.workspaces.first?.id
        }

        normalizeProfiles()
        normalizeRunners()
        adoptUnassignedSessions()
        cleanWorkspaces()

        if !hadSavedState {
            if let workspace = selectedWorkspace,
               workspace.tabs.isEmpty,
               let newest = sessions.values
                   .filter(\.isRunning)
                   .sorted(by: { $0.createdAt > $1.createdAt })
                   .first
            {
                openSession(newest.id)
            } else if let workspace = selectedWorkspace,
                      workspace.tabs.isEmpty,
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
        unreadSessionIDs.formIntersection(liveIDs)
        for index in state.workspaces.indices {
            var workspace = state.workspaces[index]
            workspace.sessionIDs = workspace.sessionIDs.filter { liveIDs.contains($0) }

            for tabIndex in workspace.tabs.indices {
                workspace.tabs[tabIndex].prune(to: liveIDs)
            }
            workspace.tabs.removeAll { $0.panes.isEmpty }

            for tab in workspace.tabs {
                for pane in tab.panes where !workspace.sessionIDs.contains(pane.sessionID) {
                    workspace.sessionIDs.append(pane.sessionID)
                }
            }

            if let selected = workspace.selectedTabID,
               !workspace.tabs.contains(where: { $0.id == selected })
            {
                workspace.selectedTabID = workspace.tabs.last?.id
            }
            if workspace.selectedTabID == nil {
                workspace.selectedTabID = workspace.tabs.last?.id
            }
            state.workspaces[index] = workspace
        }
        state.remoteSessions = state.remoteSessions.filter { liveIDs.contains($0.key) }
        state.sessionTitles = state.sessionTitles.filter { liveIDs.contains($0.key) }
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
                self.hostConnected = false
                let message = error?.localizedDescription ?? L10n.tr("The Session Host stopped accepting commands.")
                self.unreadSessionIDs.removeAll()
                self.publishUnreadCount()
                self.notify()
                self.onError?(L10n.fmt("Session Host disconnected: %@", message))
            }
        }
    }

    func replaceDaemon(_ daemon: DaemonClient) {
        self.daemon = daemon
        publishUnreadCount()
        if needsSave, !isSaving {
            saveRetryTask?.cancel()
            saveRetryTask = nil
            persist()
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
                unreadSessionIDs.remove(id)
                cleanWorkspaces()
                persist()
                publishUnreadCount()
                notify()
            }
        case HostEventName.title:
            guard let id = event.session,
                  let title = event.title?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !title.isEmpty,
                  var summary = sessions[id],
                  summary.title != title
            else { return }
            summary.title = title
            sessions[id] = summary
            notify()
        case HostEventName.cwd:
            guard let id = event.session,
                  let cwd = event.cwd,
                  !cwd.isEmpty,
                  var summary = sessions[id],
                  summary.cwd != cwd
            else { return }
            summary.cwd = cwd
            sessions[id] = summary
            notify()
        case HostEventName.session:
            guard let id = event.session, let summary = event.summary else { return }
            sessions[id] = summary
            notify()
        case HostEventName.notify:
            handleNotificationEvent(event)
        case HostEventName.error:
            if let message = event.error {
                onError?(message)
            }
        default:
            break
        }
    }

    private func handleNotificationEvent(_ event: HostEvent) {
        guard let sessionID = event.session,
              let body = event.notificationBody?.trimmingCharacters(in: .whitespacesAndNewlines),
              !body.isEmpty,
              sessions[sessionID] != nil,
              state.settings.notificationsEnabled
        else { return }

        // If the user is already looking at that exact session in the active
        // application, the notification would be noise. Everything else is
        // surfaced and recorded as unread until the session is viewed.
        let isFocused = isSessionFocused?(sessionID) ?? (NSApp.isActive && activeSessionID == sessionID)
        guard !isFocused else { return }

        unreadSessionIDs.insert(sessionID)
        let customTitle = event.notificationTitle?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        onNotification?(
            sessionID,
            title(forSession: sessionID),
            customTitle?.isEmpty == false ? customTitle : nil,
            body,
        )
        publishUnreadCount()
        notify()
    }

    // MARK: - Workspace actions

    func selectWorkspace(_ id: UUID) {
        guard state.workspaces.contains(where: { $0.id == id }) else { return }
        state.selectedWorkspaceID = id
        let cleared = clearUnreadForSelectedTab()
        persist()
        notify()
        if cleared {
            publishUnreadCount()
        }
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

    /// Removes a Workspace after its Sessions have been ended. The final
    /// Workspace is replaced with a fresh empty default.
    func deleteWorkspace(_ id: UUID, fallbackName: String) {
        guard state.deletingWorkspace(id, fallbackName: fallbackName) else { return }
        let cleared = clearUnreadForSelectedTab()
        persist()
        notify()
        if cleared {
            publishUnreadCount()
        }
    }

    func toggleScreenExpanded(_ screenID: UUID) {
        for workspaceIndex in state.workspaces.indices {
            guard let tabIndex = state.workspaces[workspaceIndex].tabs.firstIndex(where: { $0.id == screenID }) else {
                continue
            }
            state.workspaces[workspaceIndex].tabs[tabIndex].isExpanded.toggle()
            persist()
            notify()
            return
        }
    }

    func replaceProfiles(_ profiles: [AthenalProfile]) {
        state.profiles = profiles
        normalizeProfiles()
        persist()
        notify()
    }

    func replaceRunners(_ runners: [AthenalRunner]) {
        state.runners = AthenalRunner.normalized(runners)
        persist()
        notify()
    }

    func replaceSettings(_ settings: AthenalSettings) {
        let previouslyEnabled = state.settings.notificationsEnabled
        let snapshotPolicyChanged =
            state.settings.sessionSnapshotRetentionDays != settings.sessionSnapshotRetentionDays
            || state.settings.sessionSnapshotTotalMegabytes != settings.sessionSnapshotTotalMegabytes
        state.settings = settings
        if !settings.notificationsEnabled {
            unreadSessionIDs.removeAll()
            publishUnreadCount()
        } else if !previouslyEnabled {
            onRequestNotificationAuthorization?()
        }
        persist()
        notify()
        if snapshotPolicyChanged {
            Task { [weak self] in
                guard let self else { return }
                do {
                    try await self.host.setSnapshotPolicy(
                        retentionDays: settings.sessionSnapshotRetentionDays,
                        totalMegabytes: settings.sessionSnapshotTotalMegabytes,
                        perSessionMegabytes: 4,
                    )
                } catch {
                    self.onError?(error.localizedDescription)
                }
            }
        }
    }

    // MARK: - Session, tab, and pane actions

    func createSession(
        in requestedWorkspaceID: UUID? = nil,
        runnerID: UUID? = nil,
        profileID: UUID? = nil,
        cwd: String? = nil,
    ) async throws {
        let workspaceID = requestedWorkspaceID ?? selectedWorkspace?.id
        guard let workspaceID else { return }
        let selectedRunner = runner(withID: runnerID) ?? localRunner
        let summary: HostSessionSummary
        if selectedRunner.isLocal {
            let resolvedProfile = profile(withID: profileID) ?? defaultProfile
            summary = try await createHostSession(
                cwd: cwd ?? resolvedProfile.resolvedWorkingDirectory,
                profile: resolvedProfile,
            )
        } else {
            guard let target = selectedRunner.resolvedSSHTarget else {
                throw AppModelError.runnerNeedsSSHTarget(selectedRunner.name)
            }
            summary = try await createRemoteHostSession(
                runnerID: selectedRunner.id,
                runnerName: selectedRunner.name,
                sshTarget: target,
            )
        }
        guard let index = state.workspaces.firstIndex(where: { $0.id == workspaceID }) else {
            await discardOrphanedSession(summary, fallbackWorkspaceID: selectedWorkspace?.id)
            return
        }
        let shouldFocus = state.selectedWorkspaceID == workspaceID
        if !state.workspaces[index].sessionIDs.contains(summary.id) {
            state.workspaces[index].sessionIDs.append(summary.id)
        }
        let tab = AthenalTab(sessionID: summary.id)
        state.workspaces[index].tabs.append(tab)
        state.workspaces[index].selectedTabID = tab.id
        state.workspaces[index].isExpanded = true
        if shouldFocus {
            state.selectedWorkspaceID = workspaceID
        }
        persist()
        notify()
    }

    /// Creates a local session and splits the focused pane. The new session
    /// starts in the focused session's working directory and receives focus.
    func splitActivePane(placement: AthenalPanePlacement) async throws {
        guard let tab = selectedTab,
              let paneID = tab.focusedPaneID,
              let focusedPane = tab.panes.first(where: { $0.id == paneID }),
              let focusedSummary = sessions[focusedPane.sessionID],
              let workspaceID = selectedWorkspace?.id
        else { return }
        let summary: HostSessionSummary
        if let remoteTarget = focusedSummary.sshTarget, !remoteTarget.isEmpty {
            // The focused Session pinned its remote target; the new split joins
            // the same host rather than following a later Runner edit.
            let queriedCwd = try? await host.remoteCwd(sessionID: focusedPane.sessionID)
            let inheritedCwd = (queriedCwd ?? focusedSummary.cwd)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            summary = try await createRemoteHostSession(
                runnerID: focusedSummary.runnerID.flatMap(UUID.init(uuidString:)),
                runnerName: focusedSummary.runnerName ?? remoteTarget,
                sshTarget: remoteTarget,
                cwd: inheritedCwd.hasPrefix("/") ? inheritedCwd : nil,
            )
        } else {
            let cwd = cwd(forSession: focusedPane.sessionID)
            let inheritedProfileID = focusedSummary.profileID.flatMap(UUID.init(uuidString:))
            let resolvedProfile = profile(withID: inheritedProfileID) ?? defaultProfile
            summary = try await createHostSession(cwd: cwd, profile: resolvedProfile)
        }
        guard let workspaceIndex = state.workspaces.firstIndex(where: { $0.id == workspaceID }),
              let tabIndex = state.workspaces[workspaceIndex].tabs.firstIndex(where: { $0.id == tab.id })
        else {
            await discardOrphanedSession(summary, fallbackWorkspaceID: workspaceID)
            return
        }
        let shouldFocus = state.selectedWorkspaceID == workspaceID
            && state.workspaces[workspaceIndex].selectedTabID == tab.id
        var updated = state.workspaces[workspaceIndex].tabs[tabIndex]
        let newPane = AthenalPane(sessionID: summary.id)
        guard updated.split(paneID: paneID, placement: placement, with: newPane) else {
            await discardOrphanedSession(summary, fallbackWorkspaceID: workspaceID)
            return
        }
        if !state.workspaces[workspaceIndex].sessionIDs.contains(summary.id) {
            state.workspaces[workspaceIndex].sessionIDs.append(summary.id)
        }
        state.workspaces[workspaceIndex].tabs[tabIndex] = updated
        if shouldFocus {
            state.workspaces[workspaceIndex].selectedTabID = updated.id
            state.workspaces[workspaceIndex].isExpanded = true
        }
        persist()
        notify()
    }

    /// Adds another view of the focused session next to it. Both panes remain
    /// attached to the same Session.
    func mirrorActivePane(axis: AthenalSplitAxis) {
        guard let tab = selectedTab,
              let paneID = tab.focusedPaneID,
              let focusedPane = tab.panes.first(where: { $0.id == paneID }),
              let workspaceIndex = selectedWorkspaceIndex,
              let tabIndex = state.workspaces[workspaceIndex].tabs.firstIndex(where: { $0.id == tab.id })
        else { return }
        var updated = state.workspaces[workspaceIndex].tabs[tabIndex]
        let mirror = AthenalPane(sessionID: focusedPane.sessionID)
        guard updated.split(paneID: paneID, axis: axis, with: mirror) else { return }
        state.workspaces[workspaceIndex].tabs[tabIndex] = updated
        state.workspaces[workspaceIndex].selectedTabID = updated.id
        state.workspaces[workspaceIndex].isExpanded = true
        persist()
        notify()
    }

    func openSession(_ sessionID: String, inScreen requestedScreenID: UUID? = nil) {
        guard sessions[sessionID] != nil else { return }
        let workspaceIndex: Int
        if let requestedScreenID,
           let index = state.workspaces.firstIndex(where: { workspace in
               workspace.tabs.contains(where: { $0.id == requestedScreenID })
           })
        {
            workspaceIndex = index
        } else if let index = state.workspaces.firstIndex(where: { $0.sessionIDs.contains(sessionID) }) {
            workspaceIndex = index
        } else {
            return
        }
        var workspace = state.workspaces[workspaceIndex]
        workspace.isExpanded = true

        let targetTabIndex: Int
        if let requestedScreenID,
           let index = workspace.tabs.firstIndex(where: {
               $0.id == requestedScreenID
                   && $0.panes.contains(where: { $0.sessionID == sessionID })
           })
        {
            targetTabIndex = index
        } else if let selectedID = workspace.selectedTabID,
                  let index = workspace.tabs.firstIndex(where: {
                      $0.id == selectedID
                          && $0.panes.contains(where: { $0.sessionID == sessionID })
                  })
        {
            targetTabIndex = index
        } else if let index = workspace.tabs.firstIndex(where: {
            $0.panes.contains(where: { $0.sessionID == sessionID })
        }) {
            targetTabIndex = index
        } else {
            let tab = AthenalTab(sessionID: sessionID)
            workspace.tabs.append(tab)
            targetTabIndex = workspace.tabs.count - 1
        }
        var targetTab = workspace.tabs[targetTabIndex]
        workspace.selectedTabID = targetTab.id
        if let focusedPane = targetTab.focusedPaneID.flatMap({ id in
            targetTab.panes.first(where: { $0.id == id })
        }), focusedPane.sessionID != sessionID,
           let matching = targetTab.panes.first(where: { $0.sessionID == sessionID })
        {
            targetTab.selectedPaneID = matching.id
        } else if targetTab.focusedPaneID == nil,
                  let matching = targetTab.panes.first(where: { $0.sessionID == sessionID })
        {
            targetTab.selectedPaneID = matching.id
        }
        workspace.tabs[targetTabIndex] = targetTab
        state.workspaces[workspaceIndex] = workspace
        state.selectedWorkspaceID = workspace.id
        let cleared = clearUnreadForSelectedTab()
        persist()
        notify()
        if cleared {
            publishUnreadCount()
        }
    }

    func selectTab(_ tabID: UUID) {
        guard let workspaceIndex = selectedWorkspaceIndex,
              let tabIndex = state.workspaces[workspaceIndex].tabs.firstIndex(where: { $0.id == tabID })
        else { return }
        var workspace = state.workspaces[workspaceIndex]
        workspace.selectedTabID = tabID
        if workspace.tabs[tabIndex].focusedPaneID == nil,
           let firstPane = workspace.tabs[tabIndex].panes.first
        {
            workspace.tabs[tabIndex].selectedPaneID = firstPane.id
        }
        state.workspaces[workspaceIndex] = workspace
        let cleared = clearUnreadForSelectedTab()
        persist()
        notify()
        if cleared {
            publishUnreadCount()
        }
    }

    /// Exchanges two panes inside one Screen and keeps the dragged pane in
    /// focus. Split nodes and their ratios are preserved.
    @discardableResult
    func swapPanes(inScreen screenID: UUID, first: UUID, second: UUID) -> Bool {
        for workspaceIndex in state.workspaces.indices {
            guard let tabIndex = state.workspaces[workspaceIndex].tabs.firstIndex(where: { $0.id == screenID }) else {
                continue
            }
            var tab = state.workspaces[workspaceIndex].tabs[tabIndex]
            guard tab.swapPanes(first, second) else { return false }
            state.workspaces[workspaceIndex].tabs[tabIndex] = tab
            persist()
            notify()
            return true
        }
        return false
    }

    /// Re-docks a pane on a chosen side of another pane in the same Screen.
    /// The dragged pane stays focused; terminal controllers are retained.
    @discardableResult
    func movePane(
        inScreen screenID: UUID,
        source: UUID,
        target: UUID,
        placement: AthenalPanePlacement,
    ) -> Bool {
        for workspaceIndex in state.workspaces.indices {
            guard let tabIndex = state.workspaces[workspaceIndex].tabs.firstIndex(where: { $0.id == screenID }) else {
                continue
            }
            var tab = state.workspaces[workspaceIndex].tabs[tabIndex]
            guard tab.movePane(source, relativeTo: target, placement: placement) else { return false }
            state.workspaces[workspaceIndex].tabs[tabIndex] = tab
            persist()
            notify()
            return true
        }
        return false
    }

    /// Places an existing Session into a Screen of the same Workspace. The
    /// Host process is untouched; the Session is removed from its previous
    /// Screen view and focused in the target Screen.
    @discardableResult
    func moveSession(
        _ sessionID: String,
        toScreen screenID: UUID,
        inWorkspace workspaceID: UUID,
    ) -> Bool {
        guard sessions[sessionID] != nil,
              let workspaceIndex = state.workspaces.firstIndex(where: { $0.id == workspaceID })
        else { return false }
        var workspace = state.workspaces[workspaceIndex]
        guard workspace.moveSession(sessionID, toScreen: screenID) else { return false }
        state.workspaces[workspaceIndex] = workspace
        state.selectedWorkspaceID = workspaceID
        let cleared = clearUnreadForSelectedTab()
        persist()
        notify()
        if cleared {
            publishUnreadCount()
        }
        return true
    }

    func closeTab(_ tabID: UUID) {
        guard let workspaceIndex = selectedWorkspaceIndex,
              let position = state.workspaces[workspaceIndex].tabs.firstIndex(where: { $0.id == tabID })
        else { return }
        var workspace = state.workspaces[workspaceIndex]
        workspace.tabs.remove(at: position)
        if workspace.selectedTabID == tabID {
            if workspace.tabs.isEmpty {
                workspace.selectedTabID = nil
            } else {
                workspace.selectedTabID = workspace.tabs[min(position, workspace.tabs.count - 1)].id
            }
        }
        state.workspaces[workspaceIndex] = workspace
        persist()
        notify()
    }

    /// Closing the focused view removes only that pane. A tab whose last pane
    /// is closed is removed as well; the Session itself is never ended here.
    func closeActivePane() {
        guard let tab = selectedTab, let paneID = tab.focusedPaneID else { return }
        closePane(paneID)
    }

    func closePane(_ paneID: UUID) {
        guard let workspaceIndex = selectedWorkspaceIndex,
              let tabIndex = state.workspaces[workspaceIndex].tabs.firstIndex(where: { $0.id == selectedTab?.id })
        else { return }
        var workspace = state.workspaces[workspaceIndex]
        var tab = workspace.tabs[tabIndex]
        guard tab.panes.contains(where: { $0.id == paneID }) else { return }
        tab.removePane(paneID)
        if tab.panes.isEmpty {
            workspace.tabs.remove(at: tabIndex)
            if workspace.selectedTabID == tab.id {
                if workspace.tabs.isEmpty {
                    workspace.selectedTabID = nil
                } else {
                    workspace.selectedTabID = workspace.tabs[min(tabIndex, workspace.tabs.count - 1)].id
                }
            }
        } else {
            workspace.tabs[tabIndex] = tab
        }
        state.workspaces[workspaceIndex] = workspace
        persist()
        notify()
    }

    func focusPane(_ paneID: UUID) {
        guard let workspaceIndex = selectedWorkspaceIndex,
              let tabIndex = state.workspaces[workspaceIndex].tabs.firstIndex(where: { $0.id == selectedTab?.id }),
              state.workspaces[workspaceIndex].tabs[tabIndex].panes.contains(where: { $0.id == paneID })
        else { return }
        let alreadyFocused = state.workspaces[workspaceIndex].tabs[tabIndex].selectedPaneID == paneID
        if !alreadyFocused {
            state.workspaces[workspaceIndex].tabs[tabIndex].selectedPaneID = paneID
        }
        let cleared = clearUnreadForSelectedTab()
        if !alreadyFocused {
            persist()
        }
        if !alreadyFocused || cleared {
            notify()
        }
        if cleared {
            publishUnreadCount()
        }
    }

    func updateSplitRatio(splitID: UUID, ratio: Double) {
        guard let workspaceIndex = selectedWorkspaceIndex,
              let tabIndex = state.workspaces[workspaceIndex].tabs.firstIndex(where: { $0.id == selectedTab?.id })
        else { return }
        var tab = state.workspaces[workspaceIndex].tabs[tabIndex]
        guard tab.updateSplitRatio(splitID: splitID, ratio: ratio) else { return }
        state.workspaces[workspaceIndex].tabs[tabIndex] = tab
        persist()
    }

    // MARK: - Host session helpers

    private var selectedWorkspaceIndex: Int? {
        guard let workspace = selectedWorkspace else { return nil }
        return state.workspaces.firstIndex(where: { $0.id == workspace.id })
    }

    private func createHostSession(cwd: String, profile: AthenalProfile) async throws -> HostSessionSummary {
        let summary = try await host.createSession(
            id: UUID(),
            cwd: cwd,
            shell: profile.resolvedShell,
            arguments: profile.arguments,
            environment: profile.environment.isEmpty ? nil : profile.environment,
            startupCommand: profile.resolvedStartupCommand,
            profileID: profile.id.uuidString,
            runnerID: localRunner.id.uuidString,
            runnerName: localRunner.name,
            columns: 100,
            rows: 30,
        )
        sessions[summary.id] = summary
        return summary
    }

    /// A remote create can take long enough for the user to close the target
    /// Workspace or Screen. Once the Host has created the Session, either place
    /// it somewhere reachable or end it; never leave it only in `sessions`.
    private func discardOrphanedSession(
        _ summary: HostSessionSummary,
        fallbackWorkspaceID: UUID?,
    ) async {
        do {
            try await host.endSession(summary.id)
        } catch {
            let stillExists = (try? await host.listSessions())?.contains(where: { $0.id == summary.id })
            if stillExists == false {
                sessions.removeValue(forKey: summary.id)
                unreadSessionIDs.remove(summary.id)
                state.remoteSessions.removeValue(forKey: summary.id)
                persist()
                return
            }
            let fallbackIndex = fallbackWorkspaceID.flatMap { id in
                state.workspaces.firstIndex(where: { $0.id == id })
            } ?? selectedWorkspace.flatMap { workspace in
                state.workspaces.firstIndex(where: { $0.id == workspace.id })
            }
            if let index = fallbackIndex {
                if !state.workspaces[index].sessionIDs.contains(summary.id) {
                    state.workspaces[index].sessionIDs.append(summary.id)
                }
                state.workspaces[index].isExpanded = true
            }
            onError?(L10n.fmt(
                "Could not clean up a new Session after its destination was closed: %@",
                error.localizedDescription,
            ))
            persist()
            notify()
            return
        }
        sessions.removeValue(forKey: summary.id)
        unreadSessionIDs.remove(summary.id)
        state.remoteSessions.removeValue(forKey: summary.id)
        persist()
    }

    private func createRemoteHostSession(
        runnerID: UUID?,
        runnerName: String,
        sshTarget: String,
        remoteAttachOnly: Bool = false,
        cwd: String? = nil,
    ) async throws -> HostSessionSummary {
        let summary = try await host.createSession(
            id: UUID(),
            cwd: cwd,
            shell: nil,
            arguments: nil,
            environment: nil,
            startupCommand: nil,
            profileID: nil,
            runnerID: runnerID?.uuidString,
            runnerName: runnerName,
            sshTarget: sshTarget,
            remoteAttachOnly: remoteAttachOnly,
            columns: 100,
            rows: 30,
        )
        sessions[summary.id] = summary
        rememberRemoteSession(summary)
        return summary
    }

    private func rememberRemoteSession(_ summary: HostSessionSummary) {
        guard let sshTarget = summary.sshTarget, let tmuxSession = summary.tmuxSession else {
            return
        }
        state.remoteSessions[summary.id] = AthenalRemoteSessionRecord(
            runnerID: summary.runnerID,
            runnerName: summary.runnerName ?? summary.title,
            sshTarget: sshTarget,
            tmuxSession: tmuxSession,
        )
    }

    /// Reattaches remote Sessions after a Host restart or a full Athenal quit.
    /// Only Sessions still referenced by a Workspace are restored, using the
    /// tmux session that survives on the remote host.
    private func restoreRemoteSessions() async {
        let referenced = Set(state.workspaces.flatMap(\.sessionIDs))
        let ids = state.remoteSessions.keys.sorted()
        for id in ids {
            guard referenced.contains(id),
                  sessions[id] == nil,
                  let uuid = UUID(uuidString: id),
                  let record = state.remoteSessions[id]
            else { continue }
            let target = record.sshTarget.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !target.isEmpty else { continue }
            do {
                let summary = try await host.createSession(
                    id: uuid,
                    cwd: nil,
                    shell: nil,
                    arguments: nil,
                    environment: nil,
                    startupCommand: nil,
                    profileID: nil,
                    runnerID: record.runnerID,
                    runnerName: record.runnerName,
                    sshTarget: target,
                    remoteAttachOnly: true,
                    columns: 100,
                    rows: 30,
                )
                sessions[summary.id] = summary
                rememberRemoteSession(summary)
            } catch {
                // The record cannot be restored into this Host. Bootstrap will
                // prune the unreachable Session and its record.
            }
        }
    }

    /// Re-attaches a disconnected remote Session to its existing tmux session.
    func reconnectSession(_ sessionID: String) async throws {
        guard let summary = sessions[sessionID] else {
            throw AppModelError.sessionNotFound
        }
        guard summary.sshTarget != nil else {
            throw AppModelError.notReconnectable
        }
        do {
            let updated = try await host.reconnectSession(sessionID)
            sessions[sessionID] = updated
            notify()
        } catch {
            throw error
        }
    }

    func endSession(_ sessionID: String) async throws {
        try await host.endSession(sessionID)
    }

    func endSessions(_ sessionIDs: [String]) async throws {
        for sessionID in sessionIDs {
            try await host.endSession(sessionID)
        }
    }

    func runnerDisplayName(forSession sessionID: String) -> String {
        guard let summary = sessions[sessionID] else { return L10n.tr("Local") }
        if summary.sshTarget == nil {
            return L10n.tr("Local")
        }
        if let name = summary.runnerName, !name.isEmpty {
            return name
        }
        if let runnerID = summary.runnerID.flatMap(UUID.init(uuidString:)),
           let runner = runner(withID: runnerID)
        {
            return runner.name
        }
        if let target = summary.sshTarget, !target.isEmpty {
            return target
        }
        return L10n.tr("Local")
    }

    func runnerAccent(forSession sessionID: String) -> AthenalRunnerAccent? {
        guard let summary = sessions[sessionID] else { return nil }
        if let runnerID = summary.runnerID.flatMap(UUID.init(uuidString:)),
           let runner = runner(withID: runnerID)
        {
            return runner.accent
        }
        return summary.sshTarget == nil ? localRunner.accent : nil
    }

    func isRemoteSession(_ sessionID: String) -> Bool {
        sessions[sessionID]?.sshTarget != nil
    }

    func canReconnectSession(_ sessionID: String) -> Bool {
        guard let summary = sessions[sessionID] else { return false }
        return summary.sshTarget != nil && !summary.isRunning
    }

    func remoteTarget(forSession sessionID: String) -> String? {
        sessions[sessionID]?.sshTarget
    }

    private func normalizeRunners() {
        state.runners = AthenalRunner.normalized(state.runners)
    }

    private func normalizeProfiles() {
        if state.profiles.isEmpty {
            state.profiles = [AthenalProfile.defaultLocal()]
        }
        if let defaultIndex = state.profiles.firstIndex(where: \.isDefault) {
            for index in state.profiles.indices where index != defaultIndex {
                state.profiles[index].isDefault = false
            }
        } else {
            state.profiles[0].isDefault = true
        }
    }

    // MARK: - Terminal metadata

    /// Stores a user-visible Session name without changing the terminal's
    /// runtime title. Entering the current terminal title again clears the
    /// override and returns the Session to its automatic title.
    func renameSession(_ sessionID: String, title: String) {
        guard let summary = sessions[sessionID] else { return }
        let cleaned = title
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        let newTitle = String(cleaned.prefix(512))

        if newTitle == summary.title {
            guard state.sessionTitles.removeValue(forKey: sessionID) != nil else { return }
        } else {
            guard state.sessionTitles[sessionID] != newTitle else { return }
            state.sessionTitles[sessionID] = newTitle
        }
        persist()
        notify()
    }

    /// Sets an independent display name for one Screen. An empty name clears
    /// the override and returns the Screen to the focused Session's title.
    func renameScreen(_ screenID: UUID, title: String) {
        guard let workspaceIndex = state.workspaces.firstIndex(where: { workspace in
            workspace.tabs.contains(where: { $0.id == screenID })
        }),
              let tabIndex = state.workspaces[workspaceIndex].tabs.firstIndex(where: { $0.id == screenID })
        else { return }
        let tab = state.workspaces[workspaceIndex].tabs[tabIndex]
        let cleaned = title
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let newName = cleaned.isEmpty ? nil : String(cleaned.prefix(512))
        guard newName != tab.customName else { return }
        if let newName, newName == self.title(forTab: tab) {
            return
        }
        state.workspaces[workspaceIndex].tabs[tabIndex].customName = newName
        persist()
        notify()
    }

    func updateCwd(sessionID: String, cwd: String) {
        guard var summary = sessions[sessionID], summary.cwd != cwd else { return }
        summary.cwd = cwd
        sessions[sessionID] = summary
        host.setCwd(sessionID: sessionID, cwd: cwd)
        notify()
    }

    /// Records that the user is looking at the selected tab's views. Used both
    /// when navigating and when the application becomes active.
    func clearUnreadForVisibleSessions() {
        let cleared = clearUnreadForSelectedTab()
        guard cleared else { return }
        publishUnreadCount()
        notify()
    }

    @discardableResult
    private func clearUnreadForSelectedTab() -> Bool {
        guard let tab = selectedTab else { return false }
        return removeUnread(tab.panes.map(\.sessionID))
    }

    @discardableResult
    private func removeUnread(_ sessionIDs: [String]) -> Bool {
        var changed = false
        for sessionID in sessionIDs where unreadSessionIDs.remove(sessionID) != nil {
            changed = true
        }
        return changed
    }

    private func publishUnreadCount() {
        unreadPublishDesired = true
        guard unreadPublishTask == nil else { return }
        unreadPublishTask = Task { @MainActor [weak self] in
            guard let self else { return }
            while self.unreadPublishDesired, !Task.isCancelled {
                self.unreadPublishDesired = false
                let count = self.unreadSessionIDs.count
                _ = try? await self.daemon.setUnreadCount(count)
            }
            self.unreadPublishTask = nil
        }
    }

    // MARK: - Persistence

    private func persist() {
        saveRetryTask?.cancel()
        saveRetryTask = nil
        guard !isSaving else {
            needsSave = true
            return
        }
        isSaving = true
        needsSave = false
        let snapshot = state
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.daemon.saveState(snapshot)
                self.isSaving = false
                self.saveFailureCount = 0
                if self.needsSave {
                    self.persist()
                } else {
                    self.saveRetryTask?.cancel()
                    self.saveRetryTask = nil
                }
            } catch {
                self.isSaving = false
                self.needsSave = true
                self.saveFailureCount += 1
                if self.saveFailureCount == 1 {
                    self.onError?(L10n.fmt("Could not save workspace state: %@", error.localizedDescription))
                }
                self.scheduleSaveRetry()
            }
        }
    }

    private func scheduleSaveRetry() {
        guard saveRetryTask == nil else { return }
        let exponent = min(max(saveFailureCount - 1, 0), 5)
        let delay = Duration.seconds(min(30, 1 << exponent))
        saveRetryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            self.saveRetryTask = nil
            guard self.needsSave, !self.isSaving else { return }
            self.persist()
        }
    }

    var hasPendingSave: Bool {
        isSaving || needsSave
    }

    /// Bypasses the retry backoff and waits for the latest state to reach the
    /// Daemon. The caller replies to AppKit only after this returns.
    func flushForTermination(timeout: TimeInterval = 5) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        if !isSaving, needsSave {
            persist()
        }
        while Date() < deadline {
            if !isSaving, !needsSave {
                return true
            }
            try? await Task.sleep(for: .milliseconds(25))
        }
        return !isSaving && !needsSave
    }

    private func notify() {
        onChange?()
    }
}


private enum AppModelError: LocalizedError {
    case runnerNeedsSSHTarget(String)
    case sessionNotFound
    case notReconnectable

    var errorDescription: String? {
        switch self {
        case let .runnerNeedsSSHTarget(name):
            L10n.fmt("Runner “%@” has no SSH target. Add one in Settings > Runners.", name)
        case .sessionNotFound:
            L10n.tr("That session no longer exists.")
        case .notReconnectable:
            L10n.tr("Only disconnected remote sessions can be reconnected.")
        }
    }
}
