import AppKit
import AthenalCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private var windowController: MainWindowController?
    private var hostClient: HostClient?
    private var daemonClient: DaemonClient?
    private var appModel: AppModel?
    private var daemonActionTask: Task<Void, Never>?
    private var isFlushingForTermination = false

    func applicationDidFinishLaunching(_: Notification) {
        AthenalFont.registerBundledFonts()
        NSApp.mainMenu = MainMenu.make(target: self)
        NotificationCoordinator.shared.configure()
        startLocalSession()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        windowController?.applicationDidBecomeActive(notification)
    }

    func applicationWillTerminate(_ notification: Notification) {
        daemonActionTask?.cancel()
    }

    func installMainMenu(settings: AthenalSettings) {
        NSApp.mainMenu = MainMenu.make(target: self, settings: settings)
    }

    @objc func newSessionFromMenu(_ sender: Any?) {
        windowController?.newSessionAction(sender)
    }

    @objc func newSessionWithProfileFromMenu(_ sender: Any?) {
        windowController?.newSessionWithProfileAction(sender)
    }

    @objc func newSessionWithRunnerFromMenu(_ sender: Any?) {
        windowController?.newSessionWithRunnerAction(sender)
    }

    @objc func endSessionFromMenu(_ sender: Any?) {
        windowController?.endSessionAction(sender)
    }

    @objc func renameSessionFromMenu(_ sender: Any?) {
        windowController?.renameSessionAction(sender)
    }

    @objc func renameScreenFromMenu(_ sender: Any?) {
        windowController?.renameScreenAction(sender)
    }

    @objc func reconnectSessionFromMenu(_ sender: Any?) {
        windowController?.reconnectSessionAction(sender)
    }

    @objc func newWorkspaceFromMenu(_ sender: Any?) {
        windowController?.newWorkspaceAction(sender)
    }

    @objc func deleteWorkspaceFromMenu(_ sender: Any?) {
        windowController?.deleteWorkspaceAction(sender)
    }

    @objc func closeViewFromMenu(_ sender: Any?) {
        windowController?.closeViewAction(sender)
    }

    @objc func closeTabFromMenu(_ sender: Any?) {
        windowController?.closeTabAction(sender)
    }

    @objc func toggleSidebarFromMenu(_ sender: Any?) {
        windowController?.toggleSidebarAction(sender)
    }

    @objc func showSettingsFromMenu(_ sender: Any?) {
        windowController?.showSettingsAction(sender)
    }

    @objc func commandPaletteFromMenu(_ sender: Any?) {
        windowController?.commandPaletteAction(sender)
    }

    @objc func quickOpenFromMenu(_ sender: Any?) {
        windowController?.quickOpenAction(sender)
    }

    @objc func splitRightFromMenu(_ sender: Any?) {
        windowController?.splitRightAction(sender)
    }

    @objc func splitDownFromMenu(_ sender: Any?) {
        windowController?.splitDownAction(sender)
    }

    @objc func splitLeftFromMenu(_ sender: Any?) {
        windowController?.splitLeftAction(sender)
    }

    @objc func splitUpFromMenu(_ sender: Any?) {
        windowController?.splitUpAction(sender)
    }

    @objc func mirrorRightFromMenu(_ sender: Any?) {
        windowController?.mirrorRightAction(sender)
    }

    @objc func mirrorDownFromMenu(_ sender: Any?) {
        windowController?.mirrorDownAction(sender)
    }

    @objc func focusLeftFromMenu(_ sender: Any?) {
        windowController?.focusLeftAction(sender)
    }

    @objc func focusRightFromMenu(_ sender: Any?) {
        windowController?.focusRightAction(sender)
    }

    @objc func focusUpFromMenu(_ sender: Any?) {
        windowController?.focusUpAction(sender)
    }

    @objc func focusDownFromMenu(_ sender: Any?) {
        windowController?.focusDownAction(sender)
    }

    private func startLocalSession() {
        Task { @MainActor [weak self] in
            do {
                let daemon = try await DaemonLauncher.ensureRunning()
                self?.daemonClient = daemon
                LoginItemManager.registerOnFirstLaunch()

                let client = try await Task.detached(priority: .userInitiated) {
                    try HostProcess.ensureRunning()
                }.value
                self?.hostClient = client

                let model = try await AppModel.load(host: client, daemon: daemon)
                self?.appModel = model
                let controller = MainWindowController(model: model)
                self?.windowController = controller
                controller.showWindow(nil)
                self?.startDaemonActionPolling()
            } catch {
                self?.presentStartupFailure(error)
            }
        }
    }

    private func startDaemonActionPolling() {
        daemonActionTask?.cancel()
        daemonActionTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                if self.daemonClient == nil {
                    do {
                        let replacement = try await DaemonLauncher.ensureRunning()
                        if Task.isCancelled {
                            replacement.close()
                            return
                        }
                        self.daemonClient = replacement
                        self.appModel?.replaceDaemon(replacement)
                    } catch {
                        try? await Task.sleep(for: .seconds(1))
                        continue
                    }
                }
                guard let daemon = self.daemonClient else { continue }
                do {
                    if let action = try await daemon.takeUIAction() {
                        self.handleDaemonUIAction(action)
                    }
                    try? await Task.sleep(for: .milliseconds(300))
                } catch {
                    daemon.close()
                    if self.daemonClient === daemon {
                        self.daemonClient = nil
                    }
                    try? await Task.sleep(for: .milliseconds(200))
                }
            }
        }
    }

    private func handleDaemonUIAction(_ action: DaemonUIAction) {
        guard let controller = windowController else { return }
        NSApp.activate(ignoringOtherApps: true)
        controller.showWindow(nil)
        switch action.kind {
        case .openWorkspace:
            guard let target = action.target, let id = UUID(uuidString: target) else { return }
            controller.openWorkspace(id)
        case .openSession:
            guard let target = action.target, !target.isEmpty else { return }
            controller.openSession(target)
        case .searchSessions:
            controller.quickOpenAction(nil)
        }
    }

    private func presentStartupFailure(_ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = L10n.tr("Athenal could not start.")
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: L10n.tr("Quit"))
        alert.runModal()
        NSApp.terminate(nil)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool {
        true
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard menuItem.target === self else { return true }
        if menuItem.action == #selector(showSettingsFromMenu(_:)) {
            return true
        }
        // Custom commands act on the main Window's active Screen. Do not let a
        // Settings window's Cmd-W (or similar) close a terminal view behind it.
        return windowController?.window?.isKeyWindow == true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let appModel, appModel.hasPendingSave else { return .terminateNow }
        guard !isFlushingForTermination else { return .terminateCancel }
        isFlushingForTermination = true
        let model = appModel
        Task { @MainActor [weak self] in
            let saved = await model.flushForTermination()
            self?.isFlushingForTermination = false
            NSApp.reply(toApplicationShouldTerminate: saved)
        }
        return .terminateLater
    }

    func applicationSupportsSecureRestorableState(_: NSApplication) -> Bool {
        true
    }
}
