import Darwin
import Foundation

private struct HostSubscription {
    let connection: HostConnection
    let view: String
}

private final class HostSession: @unchecked Sendable {
    let id: String
    let shell: String
    let arguments: [String]
    let profileID: String?
    let createdAt: Date
    let pty: PTYProcess
    var cwd: String
    var title: String
    var cols: Int
    var rows: Int
    var isRunning = true
    var exitCode: Int32?
    var exitSignal: Int32?
    var exitAt: Date?
    var journal = Data()
    var journalTruncated = false
    var subscriptions: [String: HostSubscription] = [:]
    let writeQueue: DispatchQueue

    init(
        id: String,
        shell: String,
        arguments: [String],
        profileID: String?,
        cwd: String,
        title: String,
        cols: Int,
        rows: Int,
        pty: PTYProcess,
    ) {
        self.id = id
        self.shell = shell
        self.arguments = arguments
        self.profileID = profileID
        self.cwd = cwd
        self.title = title
        self.cols = cols
        self.rows = rows
        self.pty = pty
        self.createdAt = Date()
        writeQueue = DispatchQueue(label: "app.athenal.host.session.write.\(id)", qos: .userInitiated)
    }
}

/// The Session Host server. One process owns all live local terminals for one
/// logged-in user. GUI clients connect over a user-only Unix socket and may
/// attach, detach, and reconnect without affecting the processes.
public final class HostServer: @unchecked Sendable {
    /// A guard against a runaway process filling memory with replay output.
    /// The journal will be replaced by a bounded terminal snapshot in a later
    /// milestone; until then this cap keeps a single session from consuming
    /// unbounded memory.
    private static let maxJournalBytes = 32 * 1024 * 1024
    private static let replayChunkBytes = 64 * 1024

    private let lock = NSLock()
    private var sessions: [String: HostSession] = [:]
    private var connections: [String: HostConnection] = [:]
    private let listenerFD: Int32
    private let acceptQueue = DispatchQueue(label: "app.athenal.host.accept", qos: .userInitiated)
    private let listenerPath: String
    private var stopped = false

    public init(socketPath: String = HostPaths.socketURL.path) throws {
        self.listenerPath = socketPath
        listenerFD = try HostSocket.listen(at: socketPath)
    }

    public func start() {
        acceptQueue.async { [weak self] in
            self?.acceptLoop()
        }
    }

    public func stop() {
        lock.lock()
        if stopped {
            lock.unlock()
            return
        }
        stopped = true
        let openSessions = Array(sessions.values)
        let openConnections = Array(connections.values)
        sessions.removeAll()
        connections.removeAll()
        lock.unlock()

        for session in openSessions {
            kill(-session.pty.pid, SIGHUP)
            close(session.pty.masterFD)
        }
        for connection in openConnections {
            connection.close()
        }
        shutdown(listenerFD, SHUT_RDWR)
        close(listenerFD)
        try? FileManager.default.removeItem(atPath: listenerPath)
    }

    private var socketPath: String { listenerPath }

    // MARK: - Accepting clients

    private func acceptLoop() {
        while true {
            lock.lock()
            let isStopped = stopped
            lock.unlock()
            if isStopped { return }

            let fd: Int32
            do {
                fd = try HostSocket.accept(from: listenerFD)
            } catch {
                // A bad accept should not take the Host down. Stop if the
                // listener itself is gone.
                usleep(20_000)
                continue
            }

            do {
                try HostSocket.checkPeerIsCurrentUser(fd)
            } catch {
                close(fd)
                continue
            }

            let connection = HostConnection(fd: fd)
            connection.onRequest = { [weak self] request, connection in
                self?.handle(request, from: connection)
            }
            connection.onClose = { [weak self] connection in
                self?.connectionDidClose(connection)
            }
            lock.lock()
            if stopped {
                lock.unlock()
                connection.close()
                return
            }
            connections[connection.id] = connection
            lock.unlock()
            connection.start()
        }
    }

    private func connectionDidClose(_ connection: HostConnection) {
        lock.lock()
        connections.removeValue(forKey: connection.id)
        for session in sessions.values {
            session.subscriptions = session.subscriptions.filter { $0.value.connection !== connection }
        }
        lock.unlock()
    }

    // MARK: - Requests

    private func handle(_ request: HostRequest, from connection: HostConnection) {
        switch request.op {
        case HostOperation.list:
            handleList(request, connection)
        case HostOperation.create:
            handleCreate(request, connection)
        case HostOperation.attach:
            handleAttach(request, connection)
        case HostOperation.detach:
            handleDetach(request, connection)
        case HostOperation.input:
            handleInput(request, connection)
        case HostOperation.resize:
            handleResize(request, connection)
        case HostOperation.setTitle:
            handleSetTitle(request, connection)
        case HostOperation.setCwd:
            handleSetCwd(request, connection)
        case HostOperation.end:
            handleEnd(request, connection)
        case HostOperation.shutdown:
            reply(to: request, on: connection, error: nil)
            // Let the acknowledgement reach the client, then terminate every
            // session and exit. Ending a session's PTY is deliberately part of
            // Quit Athenal, and the client waits for this reply before it
            // tears down the Daemon.
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.1) { [weak self] in
                self?.stop()
                exit(0)
            }
        default:
            reply(to: request, on: connection, error: "Unknown request: \(request.op)")
        }
    }

    private func handleList(_ request: HostRequest, _ connection: HostConnection) {
        lock.lock()
        let all = sessions.values
            .map(makeSummary)
            .sorted { $0.createdAt < $1.createdAt }
        lock.unlock()
        connection.send(HostEvent(event: HostEventName.reply, id: request.id, sessions: all))
    }

    private func handleCreate(_ request: HostRequest, _ connection: HostConnection) {
        guard let id = request.session, UUID(uuidString: id) != nil else {
            reply(to: request, on: connection, error: "create requires a UUID session id")
            return
        }

        let home = NSHomeDirectory()
        let cwd = request.cwd?.isEmpty == false ? request.cwd! : home
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: cwd, isDirectory: &isDirectory), isDirectory.boolValue else {
            reply(to: request, on: connection, error: "Working directory does not exist: \(cwd)")
            return
        }

        let shell = request.shell?.isEmpty == false ? request.shell! : PTYProcess.defaultShell()
        let arguments = request.args ?? ["-l"]
        let cols = max(1, min(request.cols ?? 80, 1000))
        let rows = max(1, min(request.rows ?? 24, 1000))

        lock.lock()
        let duplicate = sessions[id] != nil
        lock.unlock()
        if duplicate {
            reply(to: request, on: connection, error: "Session already exists")
            return
        }

        var environment = PTYProcess.defaultEnvironment(shell: shell)
        if let overrides = request.environment {
            environment.merge(overrides) { _, override in override }
        }
        let pty: PTYProcess
        do {
            pty = try PTYProcess.spawn(
                cwd: cwd,
                shell: shell,
                arguments: arguments,
                environment: environment,
                columns: cols,
                rows: rows,
            )
        } catch {
            reply(to: request, on: connection, error: error.localizedDescription)
            return
        }

        let title = (cwd as NSString).lastPathComponent.isEmpty
            ? (shell as NSString).lastPathComponent
            : (cwd as NSString).lastPathComponent
        let session = HostSession(
            id: id,
            shell: shell,
            arguments: arguments,
            profileID: request.profileID,
            cwd: cwd,
            title: title,
            cols: cols,
            rows: rows,
            pty: pty,
        )

        lock.lock()
        sessions[id] = session
        let summary = makeSummary(session)
        lock.unlock()

        let reader = Thread { [weak self] in
            self?.readLoop(session: session)
        }
        reader.name = "athenal.pty.\(id.prefix(8))"
        reader.start()

        if let startup = request.startupCommand?.trimmingCharacters(in: .whitespacesAndNewlines),
           !startup.isEmpty
        {
            let data = Data((startup + "\n").utf8)
            session.writeQueue.async {
                try? HostSocket.writeAll(fd: session.pty.masterFD, data: data)
            }
        }

        if let requestID = request.id {
            connection.send(HostEvent(event: HostEventName.reply, id: requestID, summary: summary))
        }
    }

    private func handleAttach(_ request: HostRequest, _ connection: HostConnection) {
        guard let sessionID = request.session, let viewID = request.view, !viewID.isEmpty else {
            reply(to: request, on: connection, error: "attach requires session and view ids")
            return
        }

        lock.lock()
        guard let session = sessions[sessionID] else {
            lock.unlock()
            reply(to: request, on: connection, error: "Session not found")
            return
        }

        let journal = session.journal
        let running = session.isRunning
        let summary = makeSummary(session)

        // Replay is enqueued while the Host lock is held, and the subscription
        // is added under the same lock. Output that arrives after this point
        // can only be enqueued after the replay on the per-connection writer.
        var offset = 0
        var sentAny = false
        while offset < journal.count {
            let end = min(offset + Self.replayChunkBytes, journal.count)
            let chunk = journal.subdata(in: offset ..< end)
            offset = end
            let last = offset >= journal.count
            sentAny = true
            connection.send(HostEvent(
                event: HostEventName.replay,
                session: sessionID,
                view: viewID,
                data: chunk,
                last: last,
            ))
        }
        if !sentAny {
            connection.send(HostEvent(
                event: HostEventName.replay,
                session: sessionID,
                view: viewID,
                data: Data(),
                last: true,
            ))
        }

        session.subscriptions[viewID] = HostSubscription(connection: connection, view: viewID)

        if !running {
            connection.send(HostEvent(
                event: HostEventName.exit,
                session: sessionID,
                exitCode: session.exitCode,
                exitSignal: session.exitSignal,
            ))
        }

        lock.unlock()
        if let requestID = request.id {
            connection.send(HostEvent(
                event: HostEventName.reply,
                id: requestID,
                session: sessionID,
                view: viewID,
                summary: summary,
            ))
        }
    }

    private func handleDetach(_ request: HostRequest, _ connection: HostConnection) {
        guard let viewID = request.view else {
            reply(to: request, on: connection, error: "detach requires a view id")
            return
        }
        lock.lock()
        if let sessionID = request.session, let session = sessions[sessionID] {
            session.subscriptions.removeValue(forKey: viewID)
        } else {
            for session in sessions.values {
                session.subscriptions.removeValue(forKey: viewID)
            }
        }
        lock.unlock()
    }

    private func handleInput(_ request: HostRequest, _ connection: HostConnection) {
        guard let sessionID = request.session, let data = request.data, !data.isEmpty else { return }
        lock.lock()
        let session = sessions[sessionID]
        let running = session?.isRunning == true
        lock.unlock()
        guard let session, running else { return }
        let output = session.pty.masterFD
        session.writeQueue.async {
            try? HostSocket.writeAll(fd: output, data: data)
        }
    }

    private func handleResize(_ request: HostRequest, _ connection: HostConnection) {
        guard
            let sessionID = request.session,
            let cols = request.cols,
            let rows = request.rows,
            cols > 0, rows > 0
        else { return }

        lock.lock()
        guard let session = sessions[sessionID], session.isRunning else {
            lock.unlock()
            return
        }
        session.cols = cols
        session.rows = rows
        lock.unlock()
        try? PTYProcess.setWindowSize(fd: session.pty.masterFD, columns: cols, rows: rows)
    }

    private func handleSetTitle(_ request: HostRequest, _ connection: HostConnection) {
        guard let sessionID = request.session, let title = request.title else { return }
        lock.lock()
        let session = sessions[sessionID]
        if let session {
            session.title = String(title.prefix(512))
        }
        lock.unlock()
        if session != nil {
            reply(to: request, on: connection, error: nil)
        } else {
            reply(to: request, on: connection, error: "Session not found")
        }
    }

    private func handleSetCwd(_ request: HostRequest, _ connection: HostConnection) {
        guard let sessionID = request.session, let cwd = request.cwd, !cwd.isEmpty else { return }
        lock.lock()
        let session = sessions[sessionID]
        if let session {
            session.cwd = cwd
        }
        lock.unlock()
        if session != nil {
            reply(to: request, on: connection, error: nil)
        } else {
            reply(to: request, on: connection, error: "Session not found")
        }
    }

    private func handleEnd(_ request: HostRequest, _ connection: HostConnection) {
        guard let sessionID = request.session else { return }
        lock.lock()
        guard let session = sessions.removeValue(forKey: sessionID) else {
            lock.unlock()
            reply(to: request, on: connection, error: "Session not found")
            return
        }
        let subscriptions = Array(session.subscriptions.values)
        session.subscriptions.removeAll()
        lock.unlock()

        kill(-session.pty.pid, SIGHUP)
        close(session.pty.masterFD)
        for subscription in subscriptions {
            subscription.connection.send(HostEvent(event: HostEventName.ended, session: sessionID))
        }
        reply(to: request, on: connection, error: nil)
    }

    private func reply(to request: HostRequest, on connection: HostConnection, error: String?) {
        guard let id = request.id else {
            if let error {
                connection.send(HostEvent(event: HostEventName.error, session: request.session, error: error))
            }
            return
        }
        connection.send(HostEvent(
            event: HostEventName.reply,
            id: id,
            session: request.session,
            error: error,
        ))
    }

    private func makeSummary(_ session: HostSession) -> HostSessionSummary {
        HostSessionSummary(
            id: session.id,
            title: session.title,
            cwd: session.cwd,
            shell: session.shell,
            profileID: session.profileID,
            cols: session.cols,
            rows: session.rows,
            isRunning: session.isRunning,
            createdAt: session.createdAt,
            exitCode: session.exitCode,
            exitSignal: session.exitSignal,
            exitAt: session.exitAt,
            journalBytes: session.journal.count,
        )
    }

    // MARK: - PTY reading

    private func readLoop(session: HostSession) {
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        let fd = session.pty.masterFD

        while true {
            let count = buffer.withUnsafeMutableBytes { raw -> Int in
                guard let base = raw.baseAddress else { return -1 }
                return Darwin.read(fd, base, raw.count)
            }

            if count > 0 {
                let data = Data(buffer[0 ..< count])
                lock.lock()
                guard sessions[session.id] === session else {
                    lock.unlock()
                    return
                }
                session.journal.append(data)
                if session.journal.count > Self.maxJournalBytes {
                    let excess = session.journal.count - Self.maxJournalBytes
                    session.journal.removeSubrange(0 ..< excess)
                    session.journalTruncated = true
                }
                let subscriptions = Array(session.subscriptions.values)
                lock.unlock()

                let event = HostEvent(event: HostEventName.output, session: session.id, data: data)
                for subscription in subscriptions {
                    subscription.connection.send(event)
                }
            } else if count == 0 {
                break
            } else if errno == EINTR {
                continue
            } else {
                break
            }
        }

        var status: Int32 = 0
        let waited = waitpid(session.pty.pid, &status, 0)
        let exitCode: Int32?
        let exitSignal: Int32?
        if waited == session.pty.pid {
            if (status & 0x7f) == 0 {
                exitCode = (status >> 8) & 0xff
                exitSignal = nil
            } else if (status & 0x7f) != 0x7f {
                exitCode = nil
                exitSignal = status & 0x7f
            } else {
                exitCode = nil
                exitSignal = nil
            }
        } else {
            exitCode = nil
            exitSignal = nil
        }

        lock.lock()
        guard sessions[session.id] === session else {
            lock.unlock()
            return
        }
        session.isRunning = false
        session.exitCode = exitCode
        session.exitSignal = exitSignal
        session.exitAt = Date()
        let subscriptions = Array(session.subscriptions.values)
        lock.unlock()

        let event = HostEvent(
            event: HostEventName.exit,
            session: session.id,
            exitCode: exitCode,
            exitSignal: exitSignal,
        )
        for subscription in subscriptions {
            subscription.connection.send(event)
        }
    }
}
