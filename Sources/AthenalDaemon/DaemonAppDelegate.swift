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
            presentFatal("Athenal's background service could not start.", error.localizedDescription)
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
            button.setAccessibilityLabel("Athenal background service")
        }

        let menu = NSMenu()
        let open = NSMenuItem(
            title: "Open Athenal",
            action: #selector(openAthenal),
            keyEquivalent: "",
        )
        open.target = self
        menu.addItem(open)
        menu.addItem(.separator())
        let quit = NSMenuItem(
            title: "Quit Athenal…",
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
            button.toolTip = "Athenal — \(unreadCount) unread"
            button.setAccessibilityLabel("Athenal background service, \(unreadCount) unread")
        } else {
            button.imagePosition = .imageOnly
            button.title = hasStatusImage ? "" : "A"
            item.length = NSStatusItem.squareLength
            button.toolTip = "Athenal"
            button.setAccessibilityLabel("Athenal background service")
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
            presentAlert(title: "Athenal", message: "The Athenal application could not be located.")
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
            if let candidate = try? HostClient() {
                host = candidate
                sessions = (try? await candidate.listSessions()) ?? []
            }

            if !sessions.isEmpty {
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = "Quit Athenal?"
                alert.informativeText = "This ends \(sessions.count) local terminal session(s). Remote sessions are not managed yet."
                alert.addButton(withTitle: "Quit")
                alert.addButton(withTitle: "Cancel")
                NSApp.activate(ignoringOtherApps: true)
                let response = alert.runModal()
                guard response == .alertFirstButtonReturn else {
                    host?.close()
                    return
                }
            }

            if let host {
                do {
                    try await host.shutdown()
                } catch {
                    // If the Host already disappeared there is nothing left to
                    // end; otherwise quit still proceeds so the user is not
                    // trapped in a menu-bar app that cannot close.
                }
                host.close()
            }

            for application in NSRunningApplication.runningApplications(
                withBundleIdentifier: "app.athenal.desktop"
            ) {
                application.terminate()
            }

            self.server?.stop()
            NSApp.terminate(nil)
        }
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
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
