import AppKit
import AthenalCore
import Darwin

@MainActor
final class DaemonAppDelegate: NSObject, NSApplicationDelegate {
    private var server: DaemonServer?
    private var statusItem: NSStatusItem?
    private var singletonLockFD: Int32 = -1
    private var unreadCount = 0
    private var hasStatusImage = false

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
    }

    func applicationWillTerminate(_: Notification) {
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

        let menu = NSMenu()
        let open = NSMenuItem(
            title: AthenalL10n.tr("Open Athenal"),
            action: #selector(openAthenal),
            keyEquivalent: "",
        )
        open.target = self
        menu.addItem(open)
        menu.addItem(.separator())
        let quit = NSMenuItem(
            title: AthenalL10n.tr("Quit Athenal…"),
            action: #selector(quitAthenal),
            keyEquivalent: "",
        )
        quit.target = self
        menu.addItem(quit)
        item.menu = menu
        statusItem = item
        updateUnreadCount(0)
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
        if waitForExit(pids: pids, timeout: 1.5) {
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
            let result = kill(pid, SIGKILL)
        }
        let exited = waitForExit(pids: pids, timeout: 1.0)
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
