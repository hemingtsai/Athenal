import AppKit
import AthenalCore

enum DaemonLauncherError: Error, LocalizedError {
    case helperMissing
    case timedOut

    var errorDescription: String? {
        switch self {
        case .helperMissing:
            L10n.tr("The Athenal Daemon helper is missing from this application bundle. Rebuild it with scripts/bundle-app.sh.")
        case .timedOut:
            L10n.tr("The Athenal background service did not start.")
        }
    }
}

@MainActor
enum DaemonLauncher {
    static var helperAppURL: URL? {
        let url = Bundle.main.bundleURL
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("LoginItems", isDirectory: true)
            .appendingPathComponent("Athenal Daemon.app", isDirectory: true)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Connect to the menu-bar Daemon, launching the login-item helper if it
    /// is not already running. The helper is a separate app bundle so opening
    /// the main app never activates the Daemon as if it were the GUI.
    static func ensureRunning() async throws -> DaemonClient {
        if let client = try? DaemonClient() {
            return client
        }
        guard let helperAppURL else {
            throw DaemonLauncherError.helperMissing
        }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.openApplication(at: helperAppURL, configuration: configuration) { _, _ in }

        let deadline = Date().addingTimeInterval(6)
        while Date() < deadline {
            if let client = try? DaemonClient() {
                return client
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        throw DaemonLauncherError.timedOut
    }
}
