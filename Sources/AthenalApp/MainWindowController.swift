import AppKit
import AthenalCore

@MainActor
final class MainWindowController: NSWindowController, NSWindowDelegate {
    private let model: AppModel
    private let contentView: MainContentView
    private let emptyState = EmptyStateView()
    private var paneControllers: [UUID: TerminalPaneController] = [:]
    private var paneHostViews: [UUID: PaneHostView] = [:]
    private var layoutRootView: NSView?
    private var layoutSignature: LayoutSignature?
    private var lastFocusedPaneID: UUID?
    private var isSidebarVisible = true
    private var isPresentingAlert = false
    private var mouseMonitor: Any?
    private var settingsController: SettingsWindowController?
    private lazy var paletteController = CommandPaletteController()
    private var appliedKeybindings: [String: AthenalKeyCombo]?

    private struct LayoutSignature: Equatable {
        let tabID: UUID?
        let panes: [AthenalPane]
        let layout: AthenalLayoutNode
    }

    init(model: AppModel) {
        self.model = model
        contentView = MainContentView()

        let window = AthenalWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1180, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false,
        )
        super.init(window: window)

        window.title = "Athenal"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.isMovableByWindowBackground = false
        window.minSize = NSSize(width: 780, height: 480)
        window.backgroundColor = AthenalColor.background
        window.tabbingMode = .disallowed
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = contentView
        window.center()

        setUpEmptyState()
        wireContent()
        installMouseMonitor()

        model.onChange = { [weak self] in self?.modelDidChange() }
        model.onError = { [weak self] message in self?.presentError(message) }
        configureNotifications()
        modelDidChange()
        applyKeybindingsIfNeeded(force: true)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setUpEmptyState() {
        emptyState.translatesAutoresizingMaskIntoConstraints = false
        emptyState.onNewSession = { [weak self] in self?.createNewSession(in: nil) }
        contentView.terminalContainer.addSubview(emptyState)
        NSLayoutConstraint.activate([
            emptyState.leadingAnchor.constraint(equalTo: contentView.terminalContainer.leadingAnchor),
            emptyState.trailingAnchor.constraint(equalTo: contentView.terminalContainer.trailingAnchor),
            emptyState.topAnchor.constraint(equalTo: contentView.terminalContainer.topAnchor),
            emptyState.bottomAnchor.constraint(equalTo: contentView.terminalContainer.bottomAnchor),
        ])
    }

    private func wireContent() {
        contentView.titlebar.onToggleSidebar = { [weak self] in self?.toggleSidebar() }
        contentView.titlebar.onNewSession = { [weak self] in self?.createNewSession(in: nil) }
        contentView.titlebar.onSelectTab = { [weak self] id in self?.model.selectTab(id) }
        contentView.titlebar.onCloseTab = { [weak self] id in self?.requestCloseTab(id) }
        contentView.titlebar.onRenameTab = { [weak self] id in self?.renameScreen(inTab: id) }

        contentView.sidebar.onSelectWorkspace = { [weak self] id in self?.model.selectWorkspace(id) }
        contentView.sidebar.onToggleWorkspace = { [weak self] id in self?.model.toggleWorkspaceExpanded(id) }
        contentView.sidebar.onSelectScreen = { [weak self] id in
            guard let self else { return }
            self.model.selectTab(id)
            self.scheduleFocus()
        }
        contentView.sidebar.onToggleScreen = { [weak self] id in self?.model.toggleScreenExpanded(id) }
        contentView.sidebar.onSelectSession = { [weak self] id, screenID in
            guard let self else { return }
            self.model.openSession(id, inScreen: screenID)
            self.scheduleFocus()
        }
        contentView.sidebar.onNewWorkspace = { [weak self] in self?.promptForNewWorkspace() }
        contentView.sidebar.onRenameWorkspace = { [weak self] id in self?.promptForRenameWorkspace(id) }
        contentView.sidebar.onDeleteWorkspace = { [weak self] id in self?.promptForDeleteWorkspace(id) }
        contentView.sidebar.onNewSession = { [weak self] id in self?.createNewSession(in: id) }
        contentView.sidebar.onRenameSession = { [weak self] id in self?.promptForRenameSession(id) }
        contentView.sidebar.onRenameScreen = { [weak self] id in self?.promptForRenameScreen(id) }
        contentView.sidebar.onMoveSession = { [weak self] sessionID, screenID, workspaceID in
            guard let self else { return }
            self.model.moveSession(sessionID, toScreen: screenID, inWorkspace: workspaceID)
            self.scheduleFocus()
        }
        contentView.sidebar.onMoveSessionToCurrentScreen = { [weak self] sessionID, workspaceID in
            guard let self, let targetScreenID = self.model.activeTabID else { return }
            self.model.moveSession(
                sessionID,
                toScreen: targetScreenID,
                inWorkspace: workspaceID,
            )
            self.scheduleFocus()
        }
    }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        window?.makeKeyAndOrderFront(sender)
        NSApp.activate(ignoringOtherApps: true)
        modelDidChange()
        scheduleFocus()
    }

    // MARK: - Menu actions

    @objc func newSessionAction(_ sender: Any?) {
        createNewSession(in: nil)
    }

    @objc func newSessionWithProfileAction(_ sender: Any?) {
        presentProfileChooser()
    }

    @objc func newSessionWithRunnerAction(_ sender: Any?) {
        presentRunnerChooser()
    }

    @objc func endSessionAction(_ sender: Any?) {
        confirmEndActiveSession()
    }

    @objc func reconnectSessionAction(_ sender: Any?) {
        reconnectActiveSession()
    }

    @objc func renameSessionAction(_ sender: Any?) {
        renameActiveSession()
    }

    @objc func renameScreenAction(_ sender: Any?) {
        guard let screenID = model.activeTabID else { return }
        promptForRenameScreen(screenID)
    }

    @objc func toggleSidebarAction(_ sender: Any?) {
        toggleSidebar()
    }

    @objc func closeViewAction(_ sender: Any?) {
        model.closeActivePane()
    }

    @objc func closeTabAction(_ sender: Any?) {
        if let active = model.activeTabID {
            requestCloseTab(active)
        }
    }

    @objc func newWorkspaceAction(_ sender: Any?) {
        promptForNewWorkspace()
    }

    @objc func deleteWorkspaceAction(_ sender: Any?) {
        guard let workspace = model.selectedWorkspace else { return }
        promptForDeleteWorkspace(workspace.id)
    }

    @objc func showSettingsAction(_ sender: Any?) {
        if settingsController == nil {
            settingsController = SettingsWindowController(model: model)
        }
        settingsController?.showWindow(sender)
    }

    @objc func commandPaletteAction(_ sender: Any?) {
        presentCommandPalette()
    }

    @objc func quickOpenAction(_ sender: Any?) {
        presentQuickOpen()
    }

    func openWorkspace(_ id: UUID) {
        model.selectWorkspace(id)
        scheduleFocus()
    }

    func openSession(_ sessionID: String) {
        model.openSession(sessionID)
        scheduleFocus()
    }

    @objc func splitRightAction(_ sender: Any?) {
        splitActivePane(placement: .right)
    }

    @objc func splitDownAction(_ sender: Any?) {
        splitActivePane(placement: .below)
    }

    @objc func splitLeftAction(_ sender: Any?) {
        splitActivePane(placement: .left)
    }

    @objc func splitUpAction(_ sender: Any?) {
        splitActivePane(placement: .above)
    }

    @objc func mirrorRightAction(_ sender: Any?) {
        model.mirrorActivePane(axis: .horizontal)
    }

    @objc func mirrorDownAction(_ sender: Any?) {
        model.mirrorActivePane(axis: .vertical)
    }

    @objc func focusLeftAction(_ sender: Any?) {
        focusPane(in: .left)
    }

    @objc func focusRightAction(_ sender: Any?) {
        focusPane(in: .right)
    }

    @objc func focusUpAction(_ sender: Any?) {
        focusPane(in: .up)
    }

    @objc func focusDownAction(_ sender: Any?) {
        focusPane(in: .down)
    }

    // MARK: - Model synchronization

    private func modelDidChange() {
        let workspace = model.selectedWorkspace
        let tabs = model.openTabs.map { tab in
            let focusedPane = tab.focusedPaneID.flatMap { paneID in
                tab.panes.first(where: { $0.id == paneID })
            }
            return (
                id: tab.id,
                title: model.title(forTab: tab),
                accent: focusedPane.flatMap { model.runnerAccent(forSession: $0.sessionID) },
            )
        }
        contentView.titlebar.update(
            workspaceName: workspace?.name ?? L10n.tr("Workspace"),
            tabs: tabs,
            activeTabID: model.activeTabID,
        )
        window?.title = L10n.fmt("Athenal — %@", workspace?.name ?? L10n.tr("Workspace"))

        applyKeybindingsIfNeeded(force: false)
        syncLayout()
        updateSidebar()
        updateStatusBar()

        let active = model.activePaneID
        if active != lastFocusedPaneID {
            lastFocusedPaneID = active
            if window?.isVisible == true {
                scheduleFocus()
            }
        }
    }

    private func syncLayout() {
        let tab = model.selectedTab
        let signature = tab.map {
            LayoutSignature(tabID: $0.id, panes: $0.panes, layout: $0.layout)
        }
        if signature != layoutSignature {
            rebuildLayout(for: tab)
            layoutSignature = signature
        }
        updatePaneChrome(for: tab)
        updateAuthoritativePane()
    }

    private func updateAuthoritativePane() {
        guard let tab = model.selectedTab else {
            for controller in paneControllers.values {
                controller.setAuthoritative(false)
            }
            return
        }
        let activePaneID = tab.focusedPaneID
        let activeSessionID = tab.panes.first { $0.id == activePaneID }?.sessionID
        var firstPaneBySession: [String: UUID] = [:]
        for pane in tab.panes where firstPaneBySession[pane.sessionID] == nil {
            firstPaneBySession[pane.sessionID] = pane.id
        }
        for (paneID, controller) in paneControllers {
            guard let pane = tab.panes.first(where: { $0.id == paneID }) else {
                controller.setAuthoritative(false)
                continue
            }
            let authoritative: Bool
            if pane.sessionID == activeSessionID {
                authoritative = paneID == activePaneID
            } else {
                // A split pane in a different Session still needs to own the
                // PTY size of that Session while it is visible. For mirrored
                // views of the same Session, only one view may be interactive.
                authoritative = firstPaneBySession[pane.sessionID] == paneID
            }
            controller.setAuthoritative(authoritative)
        }
    }

    private func rebuildLayout(for tab: AthenalTab?) {
        let desiredPaneIDs = Set(tab?.panes.map(\.id) ?? [])
        layoutRootView?.removeFromSuperview()
        layoutRootView = nil
        paneHostViews.removeAll()

        for (paneID, controller) in paneControllers where !desiredPaneIDs.contains(paneID) {
            controller.detach()
            paneControllers.removeValue(forKey: paneID)
        }

        guard let tab else {
            emptyState.isHidden = false
            return
        }

        let showsHeader = tab.panes.count > 1
        for pane in tab.panes {
            let controller: TerminalPaneController
            if let existing = paneControllers[pane.id] {
                controller = existing
            } else {
                guard let summary = model.session(pane.sessionID) else { continue }
                controller = makeController(for: pane, summary: summary)
                paneControllers[pane.id] = controller
            }
            let host = PaneHostView(
                pane: pane,
                screenID: tab.id,
                title: model.title(forPane: pane),
                isFocused: pane.id == tab.focusedPaneID,
                showsHeader: showsHeader,
                accent: model.runnerAccent(forSession: pane.sessionID),
                controller: controller,
            )
            host.onFocus = { [weak self] in self?.activatePane(pane.id) }
            host.onClose = { [weak self] in self?.model.closePane(pane.id) }
            host.onRename = { [weak self] in self?.promptForRenameSession(pane.sessionID) }
            host.onDropPane = { [weak self] sourcePaneID, zone in
                guard let self else { return }
                switch zone {
                case .swap:
                    self.model.swapPanes(inScreen: tab.id, first: sourcePaneID, second: pane.id)
                case .above:
                    self.model.movePane(
                        inScreen: tab.id, source: sourcePaneID, target: pane.id, placement: .above,
                    )
                case .below:
                    self.model.movePane(
                        inScreen: tab.id, source: sourcePaneID, target: pane.id, placement: .below,
                    )
                case .left:
                    self.model.movePane(
                        inScreen: tab.id, source: sourcePaneID, target: pane.id, placement: .left,
                    )
                case .right:
                    self.model.movePane(
                        inScreen: tab.id, source: sourcePaneID, target: pane.id, placement: .right,
                    )
                }
            }
            paneHostViews[pane.id] = host
        }

        guard let root = SplitLayoutBuilder.build(
            node: tab.layout,
            paneViews: paneHostViews,
            onRatioCommitted: { [weak self] splitID, ratio in
                self?.model.updateSplitRatio(splitID: splitID, ratio: ratio)
            },
        ) else {
            emptyState.isHidden = false
            return
        }

        root.translatesAutoresizingMaskIntoConstraints = false
        contentView.terminalContainer.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: contentView.terminalContainer.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: contentView.terminalContainer.trailingAnchor),
            root.topAnchor.constraint(equalTo: contentView.terminalContainer.topAnchor),
            root.bottomAnchor.constraint(equalTo: contentView.terminalContainer.bottomAnchor),
        ])
        layoutRootView = root
        emptyState.isHidden = true
    }

    private func makeController(
        for pane: AthenalPane,
        summary: HostSessionSummary,
    ) -> TerminalPaneController {
        let controller = TerminalPaneController(
            host: model.host,
            sessionID: pane.sessionID,
            columns: summary.cols,
            rows: summary.rows,
            authoritative: pane.id == model.activePaneID,
        )
        controller.onCwdChange = { [weak self] cwd in
            self?.model.updateCwd(sessionID: pane.sessionID, cwd: cwd)
        }
        controller.onGridSizeChange = { [weak self] _, _ in
            guard let self, self.model.activePaneID == pane.id else { return }
            self.updateStatusBar()
        }
        controller.onExitAcknowledged = { [weak self, weak controller] in
            guard let self else { return }
            guard let summary = self.model.session(pane.sessionID),
                  summary.sshTarget == nil
            else {
                // A remote connection ending is not proof that its tmux
                // Session ended. Detach only the view so it stays reconnectable;
                // killing it still requires the explicit End Session action.
                self.model.closePane(pane.id)
                return
            }
            Task { @MainActor [weak self, weak controller] in
                guard let self else { return }
                do {
                    try await self.model.endSession(pane.sessionID)
                } catch {
                    controller?.resetExitCleanupRequest()
                    self.presentError(error.localizedDescription)
                }
            }
        }
        return controller
    }

    private func updatePaneChrome(for tab: AthenalTab?) {
        guard let tab else { return }
        let focused = tab.focusedPaneID
        for (paneID, host) in paneHostViews {
            guard let pane = tab.panes.first(where: { $0.id == paneID }) else { continue }
            host.update(
                title: model.title(forPane: pane),
                isFocused: paneID == focused,
                accent: model.runnerAccent(forSession: pane.sessionID),
            )
        }
    }

    private func updateSidebar() {
        func sessionItem(for sessionID: String) -> SidebarSessionItem? {
            guard let summary = model.session(sessionID) else { return nil }
            return SidebarSessionItem(
                id: sessionID,
                title: model.title(forSession: sessionID),
                isRunning: summary.isRunning,
                runnerName: summary.sshTarget == nil
                    ? L10n.tr("local")
                    : model.runnerDisplayName(forSession: sessionID),
                hasUnread: model.unreadSessionIDs.contains(sessionID),
                accent: model.runnerAccent(forSession: sessionID),
            )
        }

        let workspaces = model.workspaces.map { workspace in
            var screens = workspace.tabs.map { tab -> SidebarScreenItem in
                let focusedSessionID = tab.focusedPaneID.flatMap { paneID in
                    tab.panes.first(where: { $0.id == paneID })?.sessionID
                }
                return SidebarScreenItem(
                    id: tab.id,
                    title: model.title(forTab: tab),
                    isExpanded: tab.isExpanded,
                    accent: focusedSessionID.flatMap { model.runnerAccent(forSession: $0) },
                    sessions: tab.referencedSessionIDs.compactMap(sessionItem(for:)),
                )
            }
            let background = model.backgroundSessionIDs(in: workspace).compactMap(sessionItem(for:))
            if !background.isEmpty {
                screens.append(SidebarScreenItem(
                    id: nil,
                    title: L10n.tr("Background"),
                    isExpanded: true,
                    isBackground: true,
                    sessions: background,
                ))
            }
            return SidebarWorkspaceItem(
                id: workspace.id,
                name: workspace.name,
                isExpanded: workspace.isExpanded,
                screens: screens,
            )
        }
        contentView.sidebar.configure(
            workspaces: workspaces,
            selectedWorkspaceID: model.selectedWorkspace?.id,
            selectedScreenID: model.selectedTab?.id,
            activeSessionID: model.activeSessionID,
            hostConnected: model.hostConnected,
        )
    }

    private func updateStatusBar() {
        guard let pane = model.activePane,
              let summary = model.session(pane.sessionID)
        else {
            contentView.statusBar.update(runner: nil, cwd: nil, columns: nil, rows: nil)
            return
        }
        let controller = paneControllers[pane.id]
        let runnerName = model.runnerDisplayName(forSession: pane.sessionID)
        var runnerText: String
        let dotColor: NSColor
        if summary.isRunning {
            runnerText = runnerName
            dotColor = AthenalColor.ok
        } else {
            let state = summary.sshTarget == nil ? L10n.tr("exited") : L10n.tr("disconnected")
            if let code = summary.exitCode, code != 0 {
                runnerText = L10n.fmt("%@ · %@ (%d)", runnerName, state, code)
            } else if let signal = summary.exitSignal {
                runnerText = L10n.fmt("%@ · %@ (signal %d)", runnerName, state, signal)
            } else {
                runnerText = L10n.fmt("%@ · %@", runnerName, state)
            }
            dotColor = summary.sshTarget == nil ? AthenalColor.muted : AthenalColor.warning
        }
        if summary.journalTruncated == true {
            runnerText += " · " + L10n.tr("older history trimmed")
        }
        contentView.statusBar.update(
            runner: runnerText,
            cwd: summary.cwd,
            columns: controller?.columns ?? summary.cols,
            rows: controller?.rows ?? summary.rows,
            dotColor: dotColor,
        )
    }

    private func scheduleFocus() {
        guard let paneID = model.activePaneID,
              let controller = paneControllers[paneID]
        else { return }
        Task { @MainActor [weak controller] in
            controller?.focus()
        }
    }

    private func applyKeybindingsIfNeeded(force: Bool) {
        let current = model.settings.keybindings
        guard force || current != appliedKeybindings else { return }
        appliedKeybindings = current
        (NSApp.delegate as? AppDelegate)?.installMainMenu(settings: model.settings)
    }

    private func configureNotifications() {
        model.onNotification = { sessionID, title, subtitle, body in
            NotificationCoordinator.shared.deliver(
                sessionID: sessionID,
                title: title,
                subtitle: subtitle,
                body: body,
            )
        }
        model.onRequestNotificationAuthorization = {
            NotificationCoordinator.shared.requestAuthorizationIfNeeded()
        }
        model.isSessionFocused = { [weak self] sessionID in
            guard let self, self.window?.isKeyWindow == true else { return false }
            return self.model.activeSessionID == sessionID
        }
        NotificationCoordinator.shared.onSelectSession = { [weak self] sessionID in
            guard let self else { return }
            NSApp.activate(ignoringOtherApps: true)
            self.window?.makeKeyAndOrderFront(nil)
            self.model.openSession(sessionID)
        }
        if model.settings.notificationsEnabled {
            NotificationCoordinator.shared.requestAuthorizationIfNeeded()
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        model.clearUnreadForVisibleSessions()
    }

    private func installMouseMonitor() {
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
            MainActor.assumeIsolated {
                self?.paneClicked(with: event)
            }
            return event
        }
    }

    private func paneClicked(with event: NSEvent) {
        guard let window, event.window === window else { return }
        for (paneID, host) in paneHostViews {
            let point = host.convert(event.locationInWindow, from: nil)
            if host.bounds.contains(point) {
                if host.containsCloseButton(windowPoint: event.locationInWindow) {
                    return
                }
                activatePane(paneID)
                return
            }
        }
    }

    private func activatePane(_ paneID: UUID) {
        model.focusPane(paneID)
        paneControllers[paneID]?.focus()
    }

    func windowWillClose(_ notification: Notification) {
        if let mouseMonitor {
            NSEvent.removeMonitor(mouseMonitor)
            self.mouseMonitor = nil
        }
        paletteController.closePalette()
        settingsController?.close()
        settingsController = nil
    }

    private enum FocusDirection {
        case left, right, up, down
    }

    private func focusPane(in direction: FocusDirection) {
        guard let activeID = model.activePaneID,
              let activeHost = paneHostViews[activeID]
        else { return }
        contentView.terminalContainer.layoutSubtreeIfNeeded()
        let activeRect = activeHost.convert(activeHost.bounds, to: contentView.terminalContainer)

        var best: (paneID: UUID, score: CGFloat)?
        for (paneID, host) in paneHostViews where paneID != activeID {
            let rect = host.convert(host.bounds, to: contentView.terminalContainer)
            let score: CGFloat?
            switch direction {
            case .left:
                guard rect.midX < activeRect.midX - 4 else { continue }
                let verticalGap = max(0, max(activeRect.minY, rect.minY) - min(activeRect.maxY, rect.maxY))
                score = (activeRect.midX - rect.midX) + verticalGap * 2
            case .right:
                guard rect.midX > activeRect.midX + 4 else { continue }
                let verticalGap = max(0, max(activeRect.minY, rect.minY) - min(activeRect.maxY, rect.maxY))
                score = (rect.midX - activeRect.midX) + verticalGap * 2
            case .up:
                guard rect.midY < activeRect.midY - 4 else { continue }
                let horizontalGap = max(0, max(activeRect.minX, rect.minX) - min(activeRect.maxX, rect.maxX))
                score = (activeRect.midY - rect.midY) + horizontalGap * 2
            case .down:
                guard rect.midY > activeRect.midY + 4 else { continue }
                let horizontalGap = max(0, max(activeRect.minX, rect.minX) - min(activeRect.maxX, rect.maxX))
                score = (rect.midY - activeRect.midY) + horizontalGap * 2
            }
            guard let score else { continue }
            if best == nil || score < best!.score {
                best = (paneID, score)
            }
        }
        if let best {
            model.focusPane(best.paneID)
        }
    }

    // MARK: - Command palette

    private func presentCommandPalette() {
        guard let window else { return }
        let settings = model.settings
        var items: [PaletteItem] = []
        for definition in AthenalCommands.all where definition.id != .commandPalette && definition.id != .quickOpen {
            let combo = AthenalCommands.binding(for: definition.id, in: settings)
            items.append(PaletteItem(
                title: definition.title,
                detail: combo.isUnbound ? "" : combo.display,
                keywords: definition.group,
                perform: commandAction(for: definition.id),
            ))
        }
        paletteController.present(items: items, placeholder: L10n.tr("Type a command"), parent: window)
    }

    private func presentQuickOpen() {
        guard let window else { return }
        var items: [PaletteItem] = []
        let workspaces = model.workspaces.sorted { $0.sortOrder < $1.sortOrder }
        for workspace in workspaces {
            items.append(PaletteItem(
                title: workspace.name,
                detail: L10n.tr("Workspace"),
                keywords: L10n.tr("workspace"),
                perform: { [weak self] in self?.model.selectWorkspace(workspace.id) },
            ))
            for sessionID in workspace.sessionIDs {
                guard let summary = model.session(sessionID) else { continue }
                let cwd = (summary.cwd as NSString).abbreviatingWithTildeInPath
                items.append(PaletteItem(
                    title: model.title(forSession: sessionID),
                    detail: L10n.fmt("%@ · %@", workspace.name, cwd),
                    keywords: L10n.tr("session"),
                    perform: { [weak self] in self?.model.openSession(sessionID) },
                ))
            }
        }
        paletteController.present(
            items: items,
            placeholder: L10n.tr("Jump to workspace or session"),
            parent: window,
        )
    }

    private func commandAction(for command: AthenalCommandID) -> () -> Void {
        { [weak self] in
            guard let self else { return }
            switch command {
            case .newSession:
                self.createNewSession(in: nil)
            case .newSessionWithProfile:
                self.presentProfileChooser()
            case .newSessionWithRunner:
                self.presentRunnerChooser()
            case .endSession:
                self.confirmEndActiveSession()
            case .reconnectSession:
                self.reconnectActiveSession()
            case .renameSession:
                self.renameActiveSession()
            case .renameScreen:
                self.renameScreenAction(nil)
            case .newWorkspace:
                self.promptForNewWorkspace()
            case .deleteWorkspace:
                self.deleteWorkspaceAction(nil)
            case .closeView:
                self.model.closeActivePane()
            case .closeTab:
                self.closeTabAction(nil)
            case .toggleSidebar:
                self.toggleSidebar()
            case .splitRight:
                self.splitActivePane(placement: .right)
            case .splitDown:
                self.splitActivePane(placement: .below)
            case .splitLeft:
                self.splitActivePane(placement: .left)
            case .splitUp:
                self.splitActivePane(placement: .above)
            case .mirrorRight:
                self.model.mirrorActivePane(axis: .horizontal)
            case .mirrorDown:
                self.model.mirrorActivePane(axis: .vertical)
            case .focusLeft:
                self.focusPane(in: .left)
            case .focusRight:
                self.focusPane(in: .right)
            case .focusUp:
                self.focusPane(in: .up)
            case .focusDown:
                self.focusPane(in: .down)
            case .commandPalette:
                self.presentCommandPalette()
            case .quickOpen:
                self.presentQuickOpen()
            case .showSettings:
                self.showSettingsAction(nil)
            }
        }
    }

    // MARK: - Actions

    private func presentRunnerChooser() {
        guard let window else { return }
        let candidates = model.runners.filter { $0.isLocal || $0.resolvedSSHTarget != nil }
        guard !candidates.isEmpty else { return }

        let popup = AthenalPopUpButton(
            frame: NSRect(x: 0, y: 0, width: 360, height: SettingsLayout.controlHeight),
            pullsDown: false,
        )
        popup.setAccessibilityLabel(L10n.tr("Runner"))
        for runner in candidates {
            let title: String
            if runner.isLocal {
                title = L10n.tr("Local")
            } else if let target = runner.resolvedSSHTarget {
                title = "\(runner.name) — \(target)"
            } else {
                title = runner.name
            }
            popup.addItem(withTitle: title)
            popup.lastItem?.representedObject = runner.id.uuidString
        }
        if let localIndex = popup.itemArray.firstIndex(where: {
            (($0.representedObject as? String) == AthenalRunner.localID.uuidString)
        }) {
            popup.selectItem(at: localIndex)
        }

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L10n.tr("New Session with Runner")
        alert.informativeText = L10n.tr("Choose where the new session runs. Local sessions use the default profile. Add or edit remote runners in Settings > Runners.")
        alert.accessoryView = popup
        alert.addButton(withTitle: L10n.tr("Create"))
        alert.addButton(withTitle: L10n.tr("Cancel"))
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn,
                  let raw = popup.selectedItem?.representedObject as? String,
                  let runnerID = UUID(uuidString: raw)
            else { return }
            Task { @MainActor [weak self] in
                do {
                    try await self?.model.createSession(runnerID: runnerID)
                } catch {
                    self?.presentError(error.localizedDescription)
                }
            }
        }
    }

    private func requestCloseTab(_ tabID: UUID) {
        guard let tab = model.tab(withID: tabID) else { return }
        let sessionIDs = tab.referencedSessionIDs
        guard !sessionIDs.isEmpty else {
            model.closeTab(tabID)
            return
        }
        confirmEndSessions(sessionIDs)
    }

    private func renameScreen(inTab tabID: UUID) {
        guard model.tab(withID: tabID) != nil else { return }
        model.selectTab(tabID)
        promptForRenameScreen(tabID)
    }

    private func confirmEndActiveSession() {
        guard let sessionID = model.activeSessionID else { return }
        confirmEndSessions([sessionID])
    }

    private func confirmEndSessions(_ sessionIDs: [String]) {
        guard let window else { return }
        let liveSessionIDs = sessionIDs.filter { model.session($0) != nil }
        let summaries = liveSessionIDs.compactMap { model.session($0) }
        guard !summaries.isEmpty else { return }

        let alert = NSAlert()
        alert.alertStyle = .warning
        let primaryTitle: String
        if summaries.count == 1, let summary = summaries.first {
            let isLocalClosedSession = summary.sshTarget == nil && !summary.isRunning
            alert.messageText = isLocalClosedSession ? L10n.tr("Remove Session?") : L10n.tr("End Session?")
            if summary.sshTarget != nil {
                alert.informativeText = L10n.tr("This ends the remote tmux session when it can be reached and closes every view of this Session. Local files on the remote host are unchanged.")
            } else if summary.isRunning {
                alert.informativeText = L10n.tr("This terminates the running process, removes this Session, and closes every view of it.")
            } else {
                alert.informativeText = L10n.tr("This removes this Session and its saved final screen.")
            }
            primaryTitle = isLocalClosedSession ? L10n.tr("Remove") : L10n.tr("End Session")
        } else {
            let allLocalClosed = summaries.allSatisfy { $0.sshTarget == nil && !$0.isRunning }
            alert.messageText = allLocalClosed ? L10n.tr("Remove Sessions?") : L10n.tr("End Sessions?")
            alert.informativeText = allLocalClosed
                ? L10n.tr("This removes these Sessions and their saved final screens.")
                : L10n.tr("This terminates running processes, removes these Sessions, and closes every view of them. Remote tmux sessions are ended when their host can be reached.")
            primaryTitle = allLocalClosed ? L10n.tr("Remove Sessions") : L10n.tr("End Sessions")
        }
        alert.addButton(withTitle: primaryTitle)
        alert.addButton(withTitle: L10n.tr("Cancel"))
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            Task { @MainActor [weak self] in
                do {
                    try await self?.model.endSessions(liveSessionIDs)
                } catch {
                    self?.presentError(error.localizedDescription)
                }
            }
        }
    }

    private func reconnectActiveSession() {
        guard let sessionID = model.activeSessionID,
              let summary = model.session(sessionID)
        else {
            return
        }
        guard model.canReconnectSession(sessionID) else {
            if summary.sshTarget == nil {
                presentError(L10n.tr("Only remote sessions can be reconnected."))
            } else {
                presentError(L10n.tr("This remote session is already connected."))
            }
            return
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.model.reconnectSession(sessionID)
                self.resetControllers(forSession: sessionID)
                self.layoutSignature = nil
                self.modelDidChange()
                self.scheduleFocus()
            } catch {
                self.presentError(error.localizedDescription)
            }
        }
    }

    private func resetControllers(forSession sessionID: String) {
        guard let tab = model.selectedTab else { return }
        let paneIDs = Set(tab.panes.filter { $0.sessionID == sessionID }.map(\.id))
        for paneID in paneIDs {
            paneControllers.removeValue(forKey: paneID)?.detach()
        }
    }

    private func presentProfileChooser() {
        guard let window else { return }
        let profiles = model.profiles
        guard !profiles.isEmpty else { return }

        let popup = AthenalPopUpButton(
            frame: NSRect(x: 0, y: 0, width: 260, height: SettingsLayout.controlHeight),
            pullsDown: false,
        )
        popup.setAccessibilityLabel(L10n.tr("Profile"))
        for profile in profiles {
            let title = profile.isDefault && profile.name.lowercased() != "default"
                ? L10n.fmt("%@ (Default)", profile.name)
                : profile.name
            popup.addItem(withTitle: title)
            popup.lastItem?.representedObject = profile.id.uuidString
        }
        let defaultID = model.defaultProfile.id.uuidString
        for (index, item) in popup.itemArray.enumerated()
        where (item.representedObject as? String) == defaultID {
            popup.selectItem(at: index)
            break
        }

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = L10n.tr("New Session")
        alert.informativeText = L10n.tr("Choose a local profile for the new session.")
        alert.accessoryView = popup
        alert.addButton(withTitle: L10n.tr("Create"))
        alert.addButton(withTitle: L10n.tr("Cancel"))
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn,
                  let raw = popup.selectedItem?.representedObject as? String,
                  let profileID = UUID(uuidString: raw)
            else { return }
            Task { @MainActor [weak self] in
                do {
                    try await self?.model.createSession(profileID: profileID)
                } catch {
                    self?.presentError(error.localizedDescription)
                }
            }
        }
    }

    private func createNewSession(in workspaceID: UUID?) {
        Task { @MainActor [weak self] in
            do {
                try await self?.model.createSession(in: workspaceID)
            } catch {
                self?.presentError(error.localizedDescription)
            }
        }
    }

    private func splitActivePane(placement: AthenalPanePlacement) {
        Task { @MainActor [weak self] in
            do {
                try await self?.model.splitActivePane(placement: placement)
            } catch {
                self?.presentError(error.localizedDescription)
            }
        }
    }

    private func toggleSidebar() {
        isSidebarVisible.toggle()
        contentView.setSidebarVisible(isSidebarVisible)
    }

    private func promptForNewWorkspace() {
        let defaultName = L10n.fmt("Workspace %d", model.workspaces.count + 1)
        promptForName(
            title: L10n.tr("New Workspace"),
            message: L10n.tr("Name the new workspace."),
            defaultValue: defaultName,
            confirmTitle: L10n.tr("Create"),
        ) { [weak self] name in
            self?.model.createWorkspace(named: name)
        }
    }

    private func promptForRenameWorkspace(_ id: UUID) {
        guard let workspace = model.workspaces.first(where: { $0.id == id }) else { return }
        promptForName(
            title: L10n.tr("Rename Workspace"),
            message: L10n.tr("Choose a new name for this workspace."),
            defaultValue: workspace.name,
            confirmTitle: L10n.tr("Rename"),
        ) { [weak self] name in
            self?.model.renameWorkspace(id, to: name)
        }
    }

    private func promptForDeleteWorkspace(_ id: UUID) {
        guard let window,
              let workspace = model.workspaces.first(where: { $0.id == id })
        else { return }
        var referenced = Set(workspace.sessionIDs)
        for tab in workspace.tabs {
            referenced.formUnion(tab.referencedSessionIDs)
        }
        let liveSessionIDs = referenced.filter { model.session($0) != nil }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.tr("Delete Workspace?")
        if liveSessionIDs.isEmpty {
            alert.informativeText = L10n.fmt("Delete the empty workspace “%@”?", workspace.name)
            alert.addButton(withTitle: L10n.tr("Delete Workspace"))
        } else {
            alert.informativeText = L10n.fmt(
                "This ends all %d Sessions in “%@”, terminates running processes, and deletes the workspace. Saved final screens are also removed.",
                liveSessionIDs.count,
                workspace.name,
            )
            alert.addButton(withTitle: L10n.tr("End Sessions and Delete"))
        }
        alert.addButton(withTitle: L10n.tr("Cancel"))
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                let remaining = Array(liveSessionIDs.filter { self.model.session($0) != nil })
                do {
                    try await self.model.endSessions(remaining)
                    self.model.deleteWorkspace(id, fallbackName: L10n.tr("General"))
                    self.scheduleFocus()
                } catch {
                    self.presentError(error.localizedDescription)
                }
            }
        }
    }

    private func renameActiveSession() {
        guard let sessionID = model.activeSessionID, model.session(sessionID) != nil else { return }
        promptForRenameSession(sessionID)
    }

    private func promptForRenameSession(_ sessionID: String) {
        guard model.session(sessionID) != nil else { return }
        promptForName(
            title: L10n.tr("Rename Session"),
            message: L10n.tr("Choose a new name for this session."),
            defaultValue: model.title(forSession: sessionID),
            confirmTitle: L10n.tr("Rename"),
        ) { [weak self] name in
            self?.model.renameSession(sessionID, title: name)
        }
    }

    private func promptForRenameScreen(_ screenID: UUID) {
        guard let tab = model.tab(withID: screenID) else { return }
        promptForName(
            title: L10n.tr("Rename Screen"),
            message: L10n.tr("Choose a new name for this screen. Leave empty to use the focused Session name."),
            defaultValue: model.title(forTab: tab),
            confirmTitle: L10n.tr("Rename"),
            allowsEmpty: true,
        ) { [weak self] name in
            self?.model.renameScreen(screenID, title: name)
        }
    }

    private func promptForName(
        title: String,
        message: String,
        defaultValue: String,
        confirmTitle: String,
        allowsEmpty: Bool = false,
        completion: @escaping (String) -> Void,
    ) {
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = defaultValue
        field.placeholderString = L10n.tr("Name")
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = title
        alert.informativeText = message
        alert.accessoryView = field
        alert.addButton(withTitle: confirmTitle)
        alert.addButton(withTitle: L10n.tr("Cancel"))
        guard let window else { return }
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty || allowsEmpty else { return }
            Task { @MainActor in
                _ = self
                completion(name)
            }
        }
    }

    private func presentError(_ message: String) {
        guard let window, !isPresentingAlert else { return }
        isPresentingAlert = true
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Athenal"
        alert.informativeText = message
        alert.addButton(withTitle: L10n.tr("OK"))
        alert.beginSheetModal(for: window) { [weak self] _ in
            self?.isPresentingAlert = false
        }
    }
}
