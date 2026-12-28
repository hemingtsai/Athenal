import Darwin
import Foundation

public enum HostProcessError: Error, LocalizedError, Sendable {
    case hostExecutableMissing
    case startFailed(String)
    case socketUnavailable(String)

    public var errorDescription: String? {
        switch self {
        case .hostExecutableMissing:
            AthenalL10n.tr("Could not find the Athenal Session Host executable.")
        case let .startFailed(message):
            AthenalL10n.fmt("Could not start the Session Host: %@", message)
        case let .socketUnavailable(message):
            AthenalL10n.fmt("The Session Host did not become available: %@", message)
        }
    }
}

public enum HostProcess {
    /// Returns a connected client, launching the detached Session Host when no
    /// live Host is reachable. The Host is intentionally left running after
    /// the GUI exits; it owns the sessions.
    public static func ensureRunning() throws -> HostClient {
        if let client = try? HostClient() {
            return client
        }

        // Prepare and, when upgrading, migrate the runtime directory before
        // deciding that no Host exists. A migrated live Host must be reused;
        // launching a second one would replace its listener and strand every
        // Session that the first Host still owns.
        do {
            try HostPaths.ensureRuntimeDirectory()
        } catch {
            throw HostProcessError.startFailed(error.localizedDescription)
        }
        if let client = try? HostClient() {
            return client
        }

        let executable = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])

        let process = Process()
        process.executableURL = executable
        process.arguments = ["--session-host"]
        do {
            try process.run()
        } catch {
            throw HostProcessError.startFailed(error.localizedDescription)
        }

        let deadline = Date().addingTimeInterval(5)
        var lastError: Error?
        repeat {
            if let client = try? HostClient() {
                return client
            }
            lastError = HostClientError.disconnected
            usleep(50_000)
        } while Date() < deadline

        throw HostProcessError.socketUnavailable(lastError?.localizedDescription ?? AthenalL10n.tr("timed out"))
    }

    /// Entry point for `athenal --session-host`.
    public static func runHost() -> Never {
        signal(SIGPIPE, SIG_IGN)
        _ = setsid()
        do {
            try HostPaths.ensureRuntimeDirectory()
        } catch {
            writeHostError("Cannot create the Session Host runtime directory: \(error.localizedDescription)")
            exit(1)
        }

        let lockFD = acquireSingletonLock()
        guard lockFD >= 0 else {
            // Another Host already owns this login session's socket.
            exit(0)
        }

        do {
            let server = try HostServer()
            server.start()
            withExtendedLifetime((server, lockFD)) {
                dispatchMain()
            }
        } catch {
            writeHostError("Cannot start the Session Host: \(error.localizedDescription)")
            exit(1)
        }
    }

    private static func acquireSingletonLock() -> Int32 {
        let path = HostPaths.lockURL.path
        let fd = open(path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { return -1 }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            close(fd)
            return -1
        }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        return fd
    }

    private static func writeHostError(_ message: String) {
        if let data = "athenal-session-host: \(message)\n".data(using: .utf8) {
            _ = data.withUnsafeBytes { raw in
                Darwin.write(STDERR_FILENO, raw.baseAddress, raw.count)
            }
        }
    }
}
