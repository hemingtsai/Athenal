import AppKit
import AthenalCore
import Darwin

@MainActor
final class DaemonAppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var server: DaemonServer?
    private var statusItem: NSStatusItem?
    private let statusMenu = NSMenu()
    private var singletonLockFD: Int32 = -1
    private var unreadCount = 0
    private var hasStatusImage = false
    private var cachedHostSessions: [HostSessionSummary] = []
    private var hostConnected = false
    private var sessionRefreshTask: Task<Void, Never>?

    func applicationDidFinishLaunching(_: Notification) {
        guard acquireSingletonLock() else {
            // Another Daemon already owns this login session.
            NSApp.terminate(nil)
            return
        }

        do {
            try HostPaths.ensureRuntimeDirectory()
            let server = try DaemonServer()
            self.server = server
            server.onUnreadCountChange = { [weak self] count in
                Task { @MainActor in
                    self?.updateUnreadCount(count)
                }
            }
            server.start()
        } catch {
            presentFatal(AthenalL10n.tr("Athenal's background service could not start."), error.localizedDescription)
            return
        }

        installStatusItem()
        startSessionRefresh()
    }

    func applicationWillTerminate(_: Notification) {
        sessionRefreshTask?.cancel()
        server?.stop()
        if singletonLockFD >= 0 {
            close(singletonLockFD)
        }
    }

    private func acquireSingletonLock() -> Bool {
        try? HostPaths.ensureRuntimeDirectory()
        let path = HostPaths.daemonLockURL.path
        let fd = open(path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { return false }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            close(fd)
            return false
        }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        singletonLockFD = fd
        return true
    }

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            if let image = NSImage(systemSymbolName: "terminal", accessibilityDescription: "Athenal") {
                image.isTemplate = true
                button.image = image
                hasStatusImage = true
            } else {
                button.title = "A"
            }
            button.toolTip = "Athenal"
            button.setAccessibilityLabel(AthenalL10n.tr("Athenal background service"))
        }

        statusMenu.delegate = self
        statusMenu.autoenablesItems = false
        item.menu = statusMenu
        statusItem = item
        updateUnreadCount(0)
        rebuildMenu()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        rebuildMenu()
    }

    private func rebuildMenu() {
        statusMenu.removeAllItems()
        let state = server?.currentState()
        let workspaces = (state?.workspaces ?? []).sorted { $0.sortOrder < $1.sortOrder }
        let hostSessions = cachedHostSessions
        let runningCount = hostSessions.filter(\.isRunning).count

        var summaryParts = [
            AthenalL10n.fmt("%d workspaces", workspaces.count),
            AthenalL10n.fmt("%d sessions", hostSessions.count),
        ]
        if hostConnected {
            summaryParts.append(AthenalL10n.fmt("%d running", runningCount))
        } else {
            summaryParts.append(AthenalL10n.tr("Session Host offline"))
        }
        if unreadCount > 0 {
            summaryParts.append(AthenalL10n.fmt("%d unread", unreadCount))
        }
        addInfoItem(summaryParts.joined(separator: " · "))
        statusMenu.addItem(.separator())

        let open = NSMenuItem(
            title: AthenalL10n.tr("Open Athenal"),
            action: #selector(openAthenal),
            keyEquivalent: "",
        )
        open.target = self
        statusMenu.addItem(open)
        let search = NSMenuItem(
            title: AthenalL10n.tr("Search Sessions…"),
            action: #selector(searchSessionsFromMenu),
            keyEquivalent: "",
        )
        search.target = self
        statusMenu.addItem(search)

        if !workspaces.isEmpty {
            statusMenu.addItem(.separator())
            addInfoItem(AthenalL10n.tr("Workspaces"))
            for workspace in workspaces {
                let counts = "\(AthenalL10n.fmt("%d Screens", workspace.tabs.count)) · \(AthenalL10n.fmt("%d Sessions", workspace.sessionIDs.count))"
                let item = NSMenuItem(
                    title: "\(workspace.name) — \(counts)",
                    action: #selector(openWorkspaceFromMenu(_:)),
                    keyEquivalent: "",
                )
                item.target = self
                item.representedObject = workspace.id.uuidString
                item.state = workspace.id == state?.selectedWorkspaceID ? .on : .off
                statusMenu.addItem(item)
            }
        }

        let orderedSessions = orderedSessionsForMenu(
            sessions: hostSessions,
            workspaces: workspaces,
        )
        if !orderedSessions.isEmpty {
            statusMenu.addItem(.separator())
            addInfoItem(AthenalL10n.tr("Sessions"))
            let limit = 12
            for summary in orderedSessions.prefix(limit) {
                let override = state?.sessionTitles[summary.id]?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let title = (override?.isEmpty == false ? override! : summary.title)
                let workspaceName = workspaces.first(where: { $0.sessionIDs.contains(summary.id) })?.name
                let status = summary.isRunning ? "●" : "○"
                let label = workspaceName.map { "\(status)  \(title) — \($0)" } ?? "\(status)  \(title)"
                let item = NSMenuItem(
                    title: label,
                    action: #selector(openSessionFromMenu(_:)),
                    keyEquivalent: "",
                )
                item.target = self
                item.representedObject = summary.id
                item.toolTip = summary.cwd
                statusMenu.addItem(item)
            }
            if orderedSessions.count > limit {
                addInfoItem(AthenalL10n.fmt(
                    "…and %d more — use Search Sessions…",
                    orderedSessions.count - limit,
                ))
            }
        }

        statusMenu.addItem(.separator())
        let quit = NSMenuItem(
            title: AthenalL10n.tr("Quit Athenal…"),
            action: #selector(quitAthenal),
            keyEquivalent: "",
        )
        quit.target = self
        statusMenu.addItem(quit)
    }

    private func addInfoItem(_ title: String) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        statusMenu.addItem(item)
    }

    private func orderedSessionsForMenu(
        sessions: [HostSessionSummary],
        workspaces: [AthenalWorkspace],
    ) -> [HostSessionSummary] {
        let byID = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) })
        var ordered: [HostSessionSummary] = []
        var seen = Set<String>()
        for workspace in workspaces {
            for id in workspace.sessionIDs {
                guard let session = byID[id], seen.insert(id).inserted else { continue }
                ordered.append(session)
            }
        }
        for session in sessions where seen.insert(session.id).inserted {
            ordered.append(session)
        }
        return ordered
    }

    private func startSessionRefresh() {
        sessionRefreshTask?.cancel()
        sessionRefreshTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshSessionSnapshot()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func refreshSessionSnapshot() async {
        let snapshot: (connected: Bool, sessions: [HostSessionSummary]) = await Task.detached(
            priority: .utility,
        ) {
            guard let client = try? HostClient(requestTimeout: 2) else {
                return (false, [])
            }
            defer { client.close() }
            do {
                return (true, try await client.listSessions())
            } catch {
                return (false, [])
            }
        }.value
        hostConnected = snapshot.connected
        cachedHostSessions = snapshot.sessions
    }

    private func updateUnreadCount(_ count: Int) {
        unreadCount = max(0, count)
        guard let item = statusItem, let button = item.button else { return }
        if unreadCount > 0 {
            button.imagePosition = .imageLeading
            button.title = "\(unreadCount)"
            button.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
            item.length = NSStatusItem.variableLength
            button.toolTip = AthenalL10n.fmt("Athenal — %d unread", unreadCount)
            button.setAccessibilityLabel(AthenalL10n.fmt("Athenal background service, %d unread", unreadCount))
        } else {
            button.imagePosition = .imageOnly
            button.title = hasStatusImage ? "" : "A"
            item.length = NSStatusItem.squareLength
            button.toolTip = "Athenal"
            button.setAccessibilityLabel(AthenalL10n.tr("Athenal background service"))
        }
    }

    private var mainApplicationURL: URL? {
        if let override = ProcessInfo.processInfo.environment["ATHENAL_MAIN_APP"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        let helper = Bundle.main.bundleURL
        guard helper.pathExtension == "app" else { return nil }
        let main = helper
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        guard main.pathExtension == "app", FileManager.default.fileExists(atPath: main.path) else {
            return nil
        }
        return main
    }

    @objc private func openAthenal() {
        guard let mainApplicationURL else {
            presentAlert(title: "Athenal", message: AthenalL10n.tr("The Athenal application could not be located."))
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: mainApplicationURL, configuration: configuration) { _, error in
            if let error {
                Task { @MainActor in
                    self.presentAlert(title: "Athenal", message: error.localizedDescription)
                }
            }
        }
    }

    @objc private func searchSessionsFromMenu() {
        server?.enqueueUIAction(DaemonUIAction(kind: .searchSessions))
        openAthenal()
    }

    @objc private func openWorkspaceFromMenu(_ sender: NSMenuItem) {
        guard let target = sender.representedObject as? String,
              UUID(uuidString: target) != nil
        else { return }
        server?.enqueueUIAction(DaemonUIAction(kind: .openWorkspace, target: target))
        openAthenal()
    }

    @objc private func openSessionFromMenu(_ sender: NSMenuItem) {
        guard let target = sender.representedObject as? String, !target.isEmpty else { return }
        server?.enqueueUIAction(DaemonUIAction(kind: .openSession, target: target))
        openAthenal()
    }

    @objc private func quitAthenal() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            var host: HostClient?
            var sessions: [HostSessionSummary] = []
            if let candidate = try? HostClient(requestTimeout: 20) {
                host = candidate
                sessions = (try? await candidate.listSessions()) ?? []
            }

            let localSessions = sessions.filter { $0.sshTarget == nil }
            let remoteSessions = sessions.filter { $0.sshTarget != nil }

            if !localSessions.isEmpty {
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = AthenalL10n.tr("Quit Athenal?")
                alert.informativeText = remoteSessions.isEmpty
                    ? AthenalL10n.fmt("This ends %d local terminal session(s). Their final screens are kept in Closed Sessions.", localSessions.count)
                    : AthenalL10n.fmt("This ends %d local terminal session(s). Their final screens are kept in Closed Sessions. You will be asked about remote sessions next.", localSessions.count)
                alert.addButton(withTitle: AthenalL10n.tr("Quit"))
                alert.addButton(withTitle: AthenalL10n.tr("Cancel"))
                NSApp.activate(ignoringOtherApps: true)
                let response = alert.runModal()
                guard response == .alertFirstButtonReturn else {
                    host?.close()
                    return
                }
            }

            var endRemoteSessions = false
            if !remoteSessions.isEmpty {
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = AthenalL10n.tr("Remote Sessions")
                alert.informativeText = AthenalL10n.fmt("There are %d remote tmux session(s). Keep them running on their hosts so Athenal can reconnect after restart, or end them now?", remoteSessions.count)
                alert.addButton(withTitle: AthenalL10n.tr("Keep Remote Sessions"))
                alert.addButton(withTitle: AthenalL10n.tr("End Remote Sessions"))
                alert.addButton(withTitle: AthenalL10n.tr("Cancel"))
                NSApp.activate(ignoringOtherApps: true)
                let response = alert.runModal()
                if response == .alertSecondButtonReturn {
                    endRemoteSessions = true
                } else if response != .alertFirstButtonReturn {
                    host?.close()
                    return
                }
            }

            // Close the GUI first so late state writes cannot race the
            // Daemon's final state updates.
            self.terminateMainApplication()

            var shutdownSucceeded = true
            if let host {
                do {
                    try await host.shutdown(killRemoteSessions: endRemoteSessions)
                } catch {
                    // If the Host already disappeared there is nothing left to
                    // end; otherwise quit still proceeds so the user is not
                    // trapped in a menu-bar app that cannot close.
                    shutdownSucceeded = false
                }
                host.close()
            }

            if endRemoteSessions && shutdownSucceeded {
                try? self.server?.clearRemoteSessionRecords()
            }

            self.server?.stop()
            NSApp.terminate(nil)
        }
    }

    private func terminateMainApplication() {
        let pids = discoverMainApplicationPIDs()
        guard !pids.isEmpty else { return }
        for pid in pids {
            if let application = NSRunningApplication(processIdentifier: pid), !application.isTerminated {
                _ = application.terminate()
            } else {
                _ = kill(pid, SIGTERM)
            }
        }
        // Leave enough time for the GUI to finish its final state write before
        // force-terminating it. The GUI replies within its own five-second
        // flush window.
        if waitForExit(pids: pids, timeout: 6.0) {
            return
        }
        for pid in pids where isRunning(pid) {
            if let application = NSRunningApplication(processIdentifier: pid) {
                _ = application.forceTerminate()
            }
        }
        if waitForExit(pids: pids, timeout: 0.8) {
            return
        }
        for pid in pids where isRunning(pid) {
            _ = kill(pid, SIGKILL)
        }
        _ = waitForExit(pids: pids, timeout: 1.0)
    }

    // LaunchServices can briefly fail to list a newly launched GUI from the
    // login-item process. The process table is therefore authoritative for
    // Quit; LaunchServices remains the fallback when that path is unavailable.
    private func discoverMainApplicationPIDs() -> [pid_t] {
        if let mainApplicationURL {
            let pids = processTableMainApplicationPIDs(mainApp: mainApplicationURL)
            if !pids.isEmpty {
                return pids
            }
        }
        return NSRunningApplication.runningApplications(
            withBundleIdentifier: "app.athenal.desktop"
        ).map(\.processIdentifier)
    }

    private func processTableMainApplicationPIDs(mainApp: URL) -> [pid_t] {
        let executable = mainApp.appendingPathComponent("Contents/MacOS/Athenal").path
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-axww", "-o", "pid=,command="]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return []
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0,
              let output = String(data: data, encoding: .utf8)
        else {
            return []
        }
        var pids: [pid_t] = []
        for line in output.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let space = trimmed.firstIndex(where: { $0 == " " || $0 == "\t" }),
                  let pid = Int32(String(trimmed[..<space]))
            else {
                continue
            }
            let command = trimmed[trimmed.index(after: space)...].trimmingCharacters(in: .whitespaces)
            let matchesExecutable = command == executable
                || command.hasPrefix(executable + " ")
                || command.hasPrefix("\"" + executable + "\"")
            guard matchesExecutable, !command.contains("--session-host") else {
                continue
            }
            pids.append(pid)
        }
        return pids
    }

    private func waitForExit(pids: [pid_t], timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if !pids.contains(where: isRunning) {
                return true
            }
            usleep(50_000)
        }
        return !pids.contains(where: isRunning)
    }

    private func isRunning(_ pid: pid_t) -> Bool {
        guard pid > 0 else { return false }
        if kill(pid, 0) == 0 {
            return true
        }
        return errno == EPERM
    }

    private func presentFatal(_ title: String, _ message: String) {
        presentAlert(title: title, message: message)
        NSApp.terminate(nil)
    }

    private func presentAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: AthenalL10n.tr("OK"))
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
