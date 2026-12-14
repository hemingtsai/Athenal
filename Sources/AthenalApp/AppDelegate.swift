import AppKit
import AthenalCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow?
    private var hostClient: HostClient?

    func applicationDidFinishLaunching(_: Notification) {
        NSApp.mainMenu = MainMenu.make()
        startLocalSession()
    }

    private func startLocalSession() {
        Task { @MainActor [weak self] in
            do {
                let client = try await Task.detached(priority: .userInitiated) {
                    try HostProcess.ensureRunning()
                }.value
                self?.hostClient = client

                let sessions = try await client.listSessions()
                let session: HostSessionSummary
                if let running = sessions
                    .filter(\.isRunning)
                    .max(by: { $0.createdAt < $1.createdAt })
                {
                    session = running
                } else {
                    session = try await client.createSession(
                        id: UUID(),
                        cwd: NSHomeDirectory(),
                        columns: 100,
                        rows: 30,
                    )
                }
                self?.openWindow(client: client, session: session)
            } catch {
                self?.presentStartupFailure(error)
            }
        }
    }

    private func openWindow(client: HostClient, session: HostSessionSummary) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1180, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false,
        )
        window.title = "Athenal — \(session.title)"
        window.minSize = NSSize(width: 720, height: 460)
        window.contentViewController = TerminalWindowController(host: client, sessionID: session.id)
        window.setContentSize(NSSize(width: 1180, height: 760))
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = window
    }

    private func presentStartupFailure(_ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "Athenal could not start a terminal session."
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: "Quit")
        alert.runModal()
        NSApp.terminate(nil)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool {
        true
    }

    func applicationSupportsSecureRestorableState(_: NSApplication) -> Bool {
        true
    }
}
