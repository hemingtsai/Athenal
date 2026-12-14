import AppKit
import AthenalCore

@MainActor
final class MainWindowController: NSWindowController, NSWindowDelegate {
    private let model: AppModel
    private let contentView: MainContentView
    private let emptyState = EmptyStateView()
    private var panes: [String: TerminalPaneController] = [:]
    private var lastFocusedSessionID: String?
    private var isSidebarVisible = true
    private var isPresentingAlert = false

    init(model: AppModel) {
        self.model = model
        contentView = MainContentView()

        let window = NSWindow(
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

        model.onChange = { [weak self] in self?.modelDidChange() }
        model.onError = { [weak self] message in self?.presentError(message) }
        modelDidChange()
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
        contentView.titlebar.onCloseTab = { [weak self] id in self?.model.closeTab(id) }

        contentView.sidebar.onSelectWorkspace = { [weak self] id in self?.model.selectWorkspace(id) }
        contentView.sidebar.onToggleWorkspace = { [weak self] id in self?.model.toggleWorkspaceExpanded(id) }
        contentView.sidebar.onSelectSession = { [weak self] id in self?.model.openSession(id) }
        contentView.sidebar.onNewWorkspace = { [weak self] in self?.promptForNewWorkspace() }
        contentView.sidebar.onRenameWorkspace = { [weak self] id in self?.promptForRenameWorkspace(id) }
        contentView.sidebar.onNewSession = { [weak self] id in self?.createNewSession(in: id) }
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

    @objc func toggleSidebarAction(_ sender: Any?) {
        toggleSidebar()
    }

    @objc func closeTabAction(_ sender: Any?) {
        if let active = model.activeSessionID {
            model.closeTab(active)
        }
    }

    @objc func newWorkspaceAction(_ sender: Any?) {
        promptForNewWorkspace()
    }

    // MARK: - Model synchronization

    private func modelDidChange() {
        let workspace = model.selectedWorkspace
        let tabs = model.openTabs.map { id in
            (id: id, title: model.title(forSession: id))
        }
        let active = model.activeSessionID
        contentView.titlebar.update(
            workspaceName: workspace?.name ?? "Workspace",
            tabs: tabs,
            activeTabID: active,
        )
        window?.title = "Athenal — \(workspace?.name ?? "Workspace")"

        syncPanes(openTabs: model.openTabs, activeSessionID: active)
        updateSidebar()
        updateStatusBar()

        if active != lastFocusedSessionID {
            lastFocusedSessionID = active
            if window?.isVisible == true {
                scheduleFocus()
            }
        }
    }

    private func updateSidebar() {
        let workspaces = model.workspaces.map { workspace in
            let sessions = workspace.sessionIDs.compactMap { id -> SidebarSessionItem? in
                guard let summary = model.session(id) else { return nil }
                return SidebarSessionItem(
                    id: id,
                    title: summary.title,
                    isRunning: summary.isRunning,
                )
            }
            return SidebarWorkspaceItem(
                id: workspace.id,
                name: workspace.name,
                isExpanded: workspace.isExpanded,
                sessions: sessions,
            )
        }
        contentView.sidebar.configure(
            workspaces: workspaces,
            selectedWorkspaceID: model.selectedWorkspace?.id,
            activeSessionID: model.activeSessionID,
        )
    }

    private func syncPanes(openTabs: [String], activeSessionID: String?) {
        let desired = Set(openTabs)

        for (id, pane) in panes where !desired.contains(id) {
            pane.detach()
            pane.view.removeFromSuperview()
            panes.removeValue(forKey: id)
        }

        for id in openTabs where panes[id] == nil {
            guard let summary = model.session(id) else { continue }
            let pane = TerminalPaneController(
                host: model.host,
                sessionID: id,
                columns: summary.cols,
                rows: summary.rows,
            )
            pane.onTitleChange = { [weak model] title in
                model?.updateTitle(sessionID: id, title: title)
            }
            pane.onCwdChange = { [weak model] cwd in
                model?.updateCwd(sessionID: id, cwd: cwd)
            }
            pane.onGridSizeChange = { [weak self, weak pane] columns, rows in
                guard let self, let pane, self.model.activeSessionID == id else { return }
                self.updateStatusBar()
                _ = rows
                _ = columns
            }
            pane.view.translatesAutoresizingMaskIntoConstraints = false
            contentView.terminalContainer.addSubview(pane.view)
            NSLayoutConstraint.activate([
                pane.view.leadingAnchor.constraint(equalTo: contentView.terminalContainer.leadingAnchor),
                pane.view.trailingAnchor.constraint(equalTo: contentView.terminalContainer.trailingAnchor),
                pane.view.topAnchor.constraint(equalTo: contentView.terminalContainer.topAnchor),
                pane.view.bottomAnchor.constraint(equalTo: contentView.terminalContainer.bottomAnchor),
            ])
            panes[id] = pane
        }

        var activePane: TerminalPaneController?
        for (id, pane) in panes {
            let isActive = id == activeSessionID
            pane.setVisible(isActive)
            if isActive {
                activePane = pane
            }
        }
        emptyState.isHidden = activePane != nil
    }

    private func updateStatusBar() {
        guard let activeID = model.activeSessionID,
              let summary = model.session(activeID)
        else {
            contentView.statusBar.update(runner: nil, cwd: nil, columns: nil, rows: nil)
            return
        }
        let pane = panes[activeID]
        contentView.statusBar.update(
            runner: summary.isRunning ? "Local" : "Local · exited",
            cwd: summary.cwd,
            columns: pane?.columns ?? summary.cols,
            rows: pane?.rows ?? summary.rows,
        )
    }

    private func scheduleFocus() {
        guard let activeID = model.activeSessionID, let pane = panes[activeID] else { return }
        Task { @MainActor [weak pane] in
            pane?.focus()
        }
    }

    // MARK: - Actions

    private func createNewSession(in workspaceID: UUID?) {
        Task { @MainActor [weak self] in
            do {
                try await self?.model.createSession(in: workspaceID)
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
        let defaultName = "Workspace \(model.workspaces.count + 1)"
        promptForName(
            title: "New Workspace",
            message: "Name the new workspace.",
            defaultValue: defaultName,
            confirmTitle: "Create",
        ) { [weak self] name in
            self?.model.createWorkspace(named: name)
        }
    }

    private func promptForRenameWorkspace(_ id: UUID) {
        guard let workspace = model.workspaces.first(where: { $0.id == id }) else { return }
        promptForName(
            title: "Rename Workspace",
            message: "Choose a new name for this workspace.",
            defaultValue: workspace.name,
            confirmTitle: "Rename",
        ) { [weak self] name in
            self?.model.renameWorkspace(id, to: name)
        }
    }

    private func promptForName(
        title: String,
        message: String,
        defaultValue: String,
        confirmTitle: String,
        completion: @escaping (String) -> Void,
    ) {
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = defaultValue
        field.placeholderString = "Name"
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = title
        alert.informativeText = message
        alert.accessoryView = field
        alert.addButton(withTitle: confirmTitle)
        alert.addButton(withTitle: "Cancel")
        guard let window else { return }
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return }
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
        alert.addButton(withTitle: "OK")
        alert.beginSheetModal(for: window) { [weak self] _ in
            self?.isPresentingAlert = false
        }
    }
}
