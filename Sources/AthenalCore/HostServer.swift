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
    let runnerID: String?
    let runnerName: String?
    let sshTarget: String?
    let tmuxSession: String?
    let createdAt: Date
    var pty: PTYProcess?
    var cwd: String
    var title: String
    var cols: Int
    var rows: Int
    var isRunning: Bool
    var exitCode: Int32?
    var exitSignal: Int32?
    var exitAt: Date?
    var journal = Data()
    var journalTruncated = false
    var subscriptions: [String: HostSubscription] = [:]
    let processLock = NSLock()
    var processReaped = false
    var ptyGeneration: UInt64 = 0
    let writeQueue: DispatchQueue
    var notificationScanner = TerminalNotificationScanner()
    var cwdScanner = TerminalCwdScanner()

    init(
        id: String,
        shell: String,
        arguments: [String],
        profileID: String?,
        runnerID: String?,
        runnerName: String?,
        sshTarget: String?,
        tmuxSession: String?,
        cwd: String,
        title: String,
        cols: Int,
        rows: Int,
        pty: PTYProcess?,
        createdAt: Date = Date(),
        isRunning: Bool = true,
        exitCode: Int32? = nil,
        exitSignal: Int32? = nil,
        exitAt: Date? = nil,
        journal: Data = Data(),
        journalTruncated: Bool = false,
    ) {
        self.id = id
        self.shell = shell
        self.arguments = arguments
        self.profileID = profileID
        self.runnerID = runnerID
        self.runnerName = runnerName
        self.sshTarget = sshTarget
        self.tmuxSession = tmuxSession
        self.cwd = cwd
        self.title = title
        self.cols = cols
        self.rows = rows
        self.pty = pty
        self.createdAt = createdAt
        self.isRunning = isRunning
        self.exitCode = exitCode
        self.exitSignal = exitSignal
        self.exitAt = exitAt
        self.journal = journal
        self.journalTruncated = journalTruncated
        ptyGeneration = pty == nil ? 0 : 1
        writeQueue = DispatchQueue(label: "app.athenal.host.session.write.\(id)", qos: .userInitiated)
    }

    var isRemote: Bool { sshTarget != nil }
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
    private let snapshotLock = NSLock()
    private let snapshotStore: LocalSessionSnapshotStore
    private var sessions: [String: HostSession] = [:]
    private var creatingSessionIDs = Set<String>()
    private var connections: [String: HostConnection] = [:]
    private let listenerFD: Int32
    private let acceptQueue = DispatchQueue(label: "app.athenal.host.accept", qos: .userInitiated)
    private let titleQueue = DispatchQueue(label: "app.athenal.host.title", qos: .utility)
    private let remoteCwdQueue = DispatchQueue(
        label: "app.athenal.host.remote-cwd",
        qos: .utility,
        attributes: .concurrent,
    )
    private let listenerPath: String
    private var titleTimer: DispatchSourceTimer?
    private var stopped = false

    public init(
        socketPath: String = HostPaths.socketURL.path,
        snapshotStore: LocalSessionSnapshotStore? = nil,
        workspaceStateURL: URL = HostPaths.supportDirectoryURL
            .appendingPathComponent("workspace-state.json"),
        snapshotDirectoryURL: URL = HostPaths.supportDirectoryURL
            .appendingPathComponent("Snapshots", isDirectory: true),
    ) throws {
        self.listenerPath = socketPath
        if let snapshotStore {
            self.snapshotStore = snapshotStore
        } else {
            let savedLimits = Self.savedSnapshotLimits(at: workspaceStateURL)
            let backupURL = AthenalWorkspaceStore(fileURL: workspaceStateURL).backupURL
            let hasStateDocument = FileManager.default.fileExists(atPath: workspaceStateURL.path)
                || FileManager.default.fileExists(atPath: backupURL.path)
            self.snapshotStore = LocalSessionSnapshotStore(
                directoryURL: snapshotDirectoryURL,
                // If a saved document exists but neither copy yields a policy,
                // preserve history with the widest policy until the Daemon can
                // supply the real settings. Applying the factory default here
                // could permanently prune snapshots the user asked to keep.
                limits: savedLimits
                    ?? (hasStateDocument
                        ? .policy(
                            retentionDays: 3650,
                            totalMegabytes: 1_000_000,
                            perSessionMegabytes: 64,
                        )
                        : .default),
            )
        }
        listenerFD = try HostSocket.listen(at: socketPath)
        loadSnapshots()
    }

    /// Snapshot retention belongs to the saved Workspace document. Read it
    /// before the first prune so a Host cold start never applies the 7-day
    /// factory default to history the user asked to retain longer.
    private static func savedSnapshotLimits(at url: URL) -> LocalSessionSnapshotStore.Limits? {
        let backupURL = AthenalWorkspaceStore(fileURL: url).backupURL
        for candidate in [url, backupURL] {
            guard let data = try? Data(contentsOf: candidate),
                  let state = try? JSONDecoder().decode(AthenalUIState.self, from: data)
            else { continue }
            return .policy(
                retentionDays: state.settings.sessionSnapshotRetentionDays,
                totalMegabytes: state.settings.sessionSnapshotTotalMegabytes,
                perSessionMegabytes: 4,
            )
        }
        return nil
    }

    public func start() {
        startTitleMonitor()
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
        let timer = titleTimer
        titleTimer = nil
        let now = Date()
        let snapshots = openSessions.compactMap { session -> LocalSessionSnapshot? in
            guard session.sshTarget == nil, session.isRunning else { return nil }
            return makeLocalSnapshot(
                session,
                exitAt: now,
                exitCode: nil,
                exitSignal: nil,
            )
        }
        sessions.removeAll()
        connections.removeAll()
        lock.unlock()

        timer?.cancel()
        for snapshot in snapshots {
            _ = try? snapshotStore.save(snapshot)
        }
        for session in openSessions {
            if let pty = session.pty {
                signalIfNotReaped(session: session, pty: pty)
            }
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
        case HostOperation.reconnect:
            handleReconnect(request, connection)
        case HostOperation.remoteCwd:
            handleRemoteCwd(request, connection)
        case HostOperation.setSnapshotPolicy:
            handleSetSnapshotPolicy(request, connection)
        case HostOperation.end:
            handleEnd(request, connection)
        case HostOperation.shutdown:
            handleShutdown(request, connection)
        default:
            reply(to: request, on: connection, error: AthenalL10n.fmt("Unknown request: %@", request.op))
        }
    }

    private func handleShutdown(_ request: HostRequest, _ connection: HostConnection) {
        let endRemoteSessions = request.killRemoteSessions ?? false
        if endRemoteSessions {
            lock.lock()
            let remotes = sessions.values.compactMap { session -> (id: String, target: String)? in
                guard let target = session.sshTarget else { return nil }
                return (session.id, target)
            }
            lock.unlock()
            if !remotes.isEmpty {
                Self.terminateRemoteSessions(remotes)
            }
        }
        reply(to: request, on: connection, error: nil)
        // Let the acknowledgement reach the client, then terminate every
        // session and exit. Ending a session's PTY is deliberately part of
        // Quit Athenal, and the client waits for this reply before it
        // tears down the Daemon.
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.stop()
            exit(0)
        }
    }

    private static func terminateRemoteSessions(_ sessions: [(id: String, target: String)]) {
        let group = DispatchGroup()
        for session in sessions {
            group.enter()
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: RemoteSessionLaunch.sshPath)
                process.arguments = RemoteSessionLaunch.killArguments(
                    sessionID: session.id,
                    sshTarget: session.target,
                )
                process.standardInput = FileHandle.nullDevice
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                try? process.run()
                process.waitUntilExit()
                group.leave()
            }
        }
        _ = group.wait(timeout: .now() + 6)
    }

    private func loadSnapshots() {
        do {
            let snapshots = try snapshotStore.loadAll()
            for snapshot in snapshots {
                guard UUID(uuidString: snapshot.sessionID) != nil,
                      sessions[snapshot.sessionID] == nil
                else { continue }
                let cols = max(1, min(snapshot.cols, 1000))
                let rows = max(1, min(snapshot.rows, 1000))
                sessions[snapshot.sessionID] = HostSession(
                    id: snapshot.sessionID,
                    shell: snapshot.shell,
                    arguments: snapshot.arguments,
                    profileID: snapshot.profileID,
                    runnerID: snapshot.runnerID,
                    runnerName: snapshot.runnerName,
                    sshTarget: nil,
                    tmuxSession: nil,
                    cwd: snapshot.cwd,
                    title: String(snapshot.title.prefix(512)),
                    cols: cols,
                    rows: rows,
                    pty: nil,
                    createdAt: snapshot.createdAt,
                    isRunning: false,
                    exitCode: snapshot.exitCode,
                    exitSignal: snapshot.exitSignal,
                    exitAt: snapshot.exitAt,
                    journal: snapshot.journal,
                    journalTruncated: snapshot.journalTruncated,
                )
            }
        } catch {
            // History is best-effort; never prevent the Host from starting.
        }
    }

    private func makeLocalSnapshot(
        _ session: HostSession,
        exitAt: Date,
        exitCode: Int32?,
        exitSignal: Int32?,
    ) -> LocalSessionSnapshot {
        LocalSessionSnapshot(
            sessionID: session.id,
            title: session.title,
            cwd: session.cwd,
            shell: session.shell,
            arguments: session.arguments,
            profileID: session.profileID,
            runnerID: session.runnerID,
            runnerName: session.runnerName,
            createdAt: session.createdAt,
            exitAt: exitAt,
            exitCode: exitCode,
            exitSignal: exitSignal,
            cols: session.cols,
            rows: session.rows,
            journal: session.journal,
            journalTruncated: session.journalTruncated,
        )
    }

    private func removeSnapshotBackedSessions(_ sessionIDs: Set<String>) {
        guard !sessionIDs.isEmpty else { return }
        lock.lock()
        var removed: [String] = []
        for id in sessionIDs {
            guard let session = sessions[id],
                  session.sshTarget == nil,
                  !session.isRunning,
                  session.pty == nil
            else { continue }
            sessions.removeValue(forKey: id)
            removed.append(id)
        }
        let audience = Array(connections.values)
        lock.unlock()
        for id in removed {
            let event = HostEvent(event: HostEventName.ended, session: id)
            for connection in audience {
                connection.send(event)
            }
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
            reply(to: request, on: connection, error: AthenalL10n.tr("create requires a UUID session id"))
            return
        }

        let cols = max(1, min(request.cols ?? 80, 1000))
        let rows = max(1, min(request.rows ?? 24, 1000))

        lock.lock()
        let duplicate = sessions[id] != nil || creatingSessionIDs.contains(id)
        if !duplicate {
            creatingSessionIDs.insert(id)
        }
        lock.unlock()
        if duplicate {
            reply(to: request, on: connection, error: AthenalL10n.tr("Session already exists"))
            return
        }
        defer {
            lock.lock()
            creatingSessionIDs.remove(id)
            lock.unlock()
        }

        let home = NSHomeDirectory()
        let remoteTarget = request.sshTarget?.trimmingCharacters(in: .whitespacesAndNewlines)
        let isRemote = remoteTarget?.isEmpty == false
        let runnerName = request.runnerName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedRunnerName = (runnerName?.isEmpty == false) ? runnerName : nil

        let pty: PTYProcess
        let title: String
        let cwd: String
        let shell: String
        let arguments: [String]

        if isRemote, let remoteTarget {
            guard remoteTarget.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else {
                reply(to: request, on: connection, error: AthenalL10n.tr("SSH target cannot contain whitespace."))
                return
            }
            let attachOnly = request.remoteAttachOnly ?? false
            let requestedCwd = request.cwd?.trimmingCharacters(in: .whitespacesAndNewlines)
            let remoteCwd: String? = attachOnly
                ? nil
                : (requestedCwd?.hasPrefix("/") == true ? requestedCwd : nil)
            do {
                pty = try Self.spawnRemoteSSH(
                    sessionID: id,
                    sshTarget: remoteTarget,
                    attachOnly: attachOnly,
                    workingDirectory: remoteCwd,
                    columns: cols,
                    rows: rows,
                )
            } catch {
                reply(to: request, on: connection, error: error.localizedDescription)
                return
            }
            title = resolvedRunnerName ?? remoteTarget
            cwd = remoteCwd ?? "~"
            shell = RemoteSessionLaunch.sshPath
            arguments = []
        } else {
            let localCwd = request.cwd?.isEmpty == false ? request.cwd! : home
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: localCwd, isDirectory: &isDirectory),
                  isDirectory.boolValue
            else {
                reply(to: request, on: connection, error: AthenalL10n.fmt("Working directory does not exist: %@", localCwd))
                return
            }

            let localShell = request.shell?.isEmpty == false ? request.shell! : PTYProcess.defaultShell()
            var localArguments = request.args ?? ["-l"]
            var environment = PTYProcess.defaultEnvironment(shell: localShell)
            if let overrides = request.environment {
                environment.merge(overrides) { _, override in override }
            }
            let integrated = Self.integratedShellLaunch(
                shell: localShell,
                arguments: localArguments,
                environment: environment,
            )
            localArguments = integrated.arguments
            environment = integrated.environment
            do {
                pty = try PTYProcess.spawn(
                    cwd: localCwd,
                    shell: localShell,
                    arguments: localArguments,
                    environment: environment,
                    columns: cols,
                    rows: rows,
                )
            } catch {
                reply(to: request, on: connection, error: error.localizedDescription)
                return
            }
            let shellName = (localShell as NSString).lastPathComponent
            title = shellName.isEmpty ? "zsh" : shellName
            cwd = localCwd
            shell = localShell
            arguments = localArguments
        }

        let session = HostSession(
            id: id,
            shell: shell,
            arguments: arguments,
            profileID: isRemote ? nil : request.profileID,
            runnerID: request.runnerID,
            runnerName: isRemote ? (resolvedRunnerName ?? remoteTarget) : resolvedRunnerName,
            sshTarget: isRemote ? remoteTarget : nil,
            tmuxSession: isRemote ? RemoteSessionLaunch.tmuxSessionName(for: id) : nil,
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
            self?.readLoop(session: session, pty: pty, generation: session.ptyGeneration)
        }
        reader.name = "athenal.pty.\(id.prefix(8))"
        reader.start()

        if !isRemote,
           let startup = request.startupCommand?.trimmingCharacters(in: .whitespacesAndNewlines),
           !startup.isEmpty
        {
            let data = Data((startup + "\n").utf8)
            lock.lock()
            let output = sessions[id] === session
                ? session.pty.map { dup($0.masterFD) }.flatMap { $0 >= 0 ? $0 : nil }
                : nil
            lock.unlock()
            if let output {
                session.writeQueue.async {
                    defer { close(output) }
                    try? HostSocket.writeAll(fd: output, data: data)
                }
            }
        }

        if let requestID = request.id {
            connection.send(HostEvent(event: HostEventName.reply, id: requestID, summary: summary))
        }
    }

    private func handleReconnect(_ request: HostRequest, _ connection: HostConnection) {
        guard let sessionID = request.session else {
            reply(to: request, on: connection, error: AthenalL10n.tr("reconnect requires a session id"))
            return
        }

        snapshotLock.lock()
        defer { snapshotLock.unlock() }
        lock.lock()
        guard let session = sessions[sessionID] else {
            lock.unlock()
            reply(to: request, on: connection, error: AthenalL10n.tr("Session not found"))
            return
        }
        guard let sshTarget = session.sshTarget else {
            lock.unlock()
            reply(to: request, on: connection, error: AthenalL10n.tr("Only remote sessions can be reconnected."))
            return
        }
        guard !session.isRunning else {
            lock.unlock()
            reply(to: request, on: connection, error: AthenalL10n.tr("Session is already running."))
            return
        }

        let pty: PTYProcess
        do {
            pty = try Self.spawnRemoteSSH(
                sessionID: sessionID,
                sshTarget: sshTarget,
                attachOnly: true,
                columns: session.cols,
                rows: session.rows,
            )
        } catch {
            lock.unlock()
            reply(to: request, on: connection, error: error.localizedDescription)
            return
        }

        session.pty = pty
        session.ptyGeneration &+= 1
        let generation = session.ptyGeneration
        session.processLock.lock()
        session.processReaped = false
        session.processLock.unlock()
        session.isRunning = true
        session.exitCode = nil
        session.exitSignal = nil
        session.exitAt = nil
        session.journal.removeAll(keepingCapacity: true)
        session.journalTruncated = false
        session.subscriptions.removeAll()
        session.notificationScanner = TerminalNotificationScanner()
        session.cwdScanner = TerminalCwdScanner()
        let summary = makeSummary(session)
        lock.unlock()

        let reader = Thread { [weak self] in
            self?.readLoop(session: session, pty: pty, generation: generation)
        }
        reader.name = "athenal.pty.\(sessionID.prefix(8))"
        reader.start()

        if let requestID = request.id {
            connection.send(HostEvent(event: HostEventName.reply, id: requestID, summary: summary))
        } else {
            connection.send(HostEvent(event: HostEventName.session, summary: summary))
        }
    }

    private static func spawnRemoteSSH(
        sessionID: String,
        sshTarget: String,
        attachOnly: Bool,
        workingDirectory: String? = nil,
        columns: Int,
        rows: Int,
    ) throws -> PTYProcess {
        let environment = PTYProcess.defaultEnvironment(shell: PTYProcess.defaultShell())
        return try PTYProcess.spawn(
            cwd: NSHomeDirectory(),
            shell: RemoteSessionLaunch.sshPath,
            arguments: RemoteSessionLaunch.sshArguments(
                sessionID: sessionID,
                sshTarget: sshTarget,
                attachOnly: attachOnly,
                workingDirectory: workingDirectory,
            ),
            environment: environment,
            columns: columns,
            rows: rows,
        )
    }

    private func handleAttach(_ request: HostRequest, _ connection: HostConnection) {
        guard let sessionID = request.session, let viewID = request.view, !viewID.isEmpty else {
            reply(to: request, on: connection, error: AthenalL10n.tr("attach requires session and view ids"))
            return
        }

        lock.lock()
        guard let session = sessions[sessionID] else {
            lock.unlock()
            reply(to: request, on: connection, error: AthenalL10n.tr("Session not found"))
            return
        }

        let journal = session.journalTruncated
            && !session.journal.starts(with: TerminalJournalTail.resetPrefix)
            ? TerminalJournalTail.resetPrefix + session.journal
            : session.journal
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
                runtimeMilliseconds: Self.runtimeMilliseconds(
                    createdAt: session.createdAt,
                    exitAt: session.exitAt,
                ),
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
            reply(to: request, on: connection, error: AthenalL10n.tr("detach requires a view id"))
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
        let output = running ? session?.pty.map { dup($0.masterFD) } : nil
        lock.unlock()
        guard let session, let output else { return }
        session.writeQueue.async {
            defer { close(output) }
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
        let masterFD = session.pty.map { dup($0.masterFD) }
        lock.unlock()
        if let masterFD {
            defer { close(masterFD) }
            try? PTYProcess.setWindowSize(fd: masterFD, columns: cols, rows: rows)
        }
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
            reply(to: request, on: connection, error: AthenalL10n.tr("Session not found"))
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
            reply(to: request, on: connection, error: AthenalL10n.tr("Session not found"))
        }
    }

    private func handleSetSnapshotPolicy(_ request: HostRequest, _ connection: HostConnection) {
        let limits = LocalSessionSnapshotStore.Limits.policy(
            retentionDays: request.snapshotRetentionDays ?? 7,
            totalMegabytes: request.snapshotTotalMegabytes ?? 256,
            perSessionMegabytes: request.snapshotPerSessionMegabytes ?? 4,
        )
        snapshotLock.lock()
        defer { snapshotLock.unlock() }
        do {
            let evicted = try snapshotStore.setLimits(limits)
            removeSnapshotBackedSessions(evicted)
            reply(to: request, on: connection, error: nil)
        } catch {
            reply(to: request, on: connection, error: error.localizedDescription)
        }
    }

    private func handleRemoteCwd(_ request: HostRequest, _ connection: HostConnection) {
        guard let sessionID = request.session else {
            reply(to: request, on: connection, error: AthenalL10n.tr("remoteCwd requires a session id"))
            return
        }
        lock.lock()
        guard let session = sessions[sessionID], let target = session.sshTarget else {
            lock.unlock()
            reply(to: request, on: connection, error: AthenalL10n.tr("Only remote sessions have a remote working directory."))
            return
        }
        let storedCwd = session.cwd
        let generation = session.ptyGeneration
        lock.unlock()

        remoteCwdQueue.async { [weak self] in
            guard let self else { return }
            let queriedCwd = Self.queryRemoteCwd(sessionID: sessionID, target: target)
            self.finishRemoteCwd(
                request: request,
                connection: connection,
                sessionID: sessionID,
                target: target,
                storedCwd: storedCwd,
                generation: generation,
                queriedCwd: queriedCwd,
            )
        }
    }

    private func finishRemoteCwd(
        request: HostRequest,
        connection: HostConnection,
        sessionID: String,
        target: String,
        storedCwd: String,
        generation: UInt64,
        queriedCwd: String?,
    ) {
        lock.lock()
        var changedCwd: String?
        var summary: HostSessionSummary?
        if let session = sessions[sessionID] {
            if session.sshTarget == target,
               session.ptyGeneration == generation,
               let queriedCwd,
               queriedCwd != session.cwd
            {
                session.cwd = queriedCwd
                changedCwd = queriedCwd
            }
            summary = makeSummary(session)
        }
        let audience = Array(connections.values)
        lock.unlock()

        if let changedCwd {
            let event = HostEvent(event: HostEventName.cwd, session: sessionID, cwd: changedCwd)
            for connection in audience {
                connection.send(event)
            }
        }

        if let requestID = request.id {
            connection.send(HostEvent(
                event: HostEventName.reply,
                id: requestID,
                session: sessionID,
                summary: summary,
                cwd: changedCwd ?? queriedCwd ?? storedCwd,
            ))
        } else {
            connection.send(HostEvent(
                event: HostEventName.session,
                session: sessionID,
                summary: summary,
                cwd: changedCwd ?? queriedCwd ?? storedCwd,
            ))
        }
    }

    private static func queryRemoteCwd(sessionID: String, target: String) -> String? {
        guard let data = RemoteCommand.run(
            executable: URL(fileURLWithPath: RemoteSessionLaunch.sshPath),
            arguments: RemoteSessionLaunch.cwdArguments(sessionID: sessionID, sshTarget: target),
            timeout: 5,
        ),
              let output = String(data: data, encoding: .utf8)
        else { return nil }
        let path = output
            .split(separator: "\n")
            .last
            .map(String.init)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let path, path.hasPrefix("/") else { return nil }
        return path
    }

    private func handleEnd(_ request: HostRequest, _ connection: HostConnection) {
        guard let sessionID = request.session else { return }
        snapshotLock.lock()
        lock.lock()
        guard let session = sessions.removeValue(forKey: sessionID) else {
            lock.unlock()
            snapshotLock.unlock()
            reply(to: request, on: connection, error: AthenalL10n.tr("Session not found"))
            return
        }
        let audience = Array(connections.values)
        session.subscriptions.removeAll()
        lock.unlock()

        if session.sshTarget != nil {
            requestRemoteTmuxTermination(for: session)
        }
        if let pty = session.pty {
            signalIfNotReaped(session: session, pty: pty)
        }
        try? snapshotStore.remove(sessionID: sessionID)
        snapshotLock.unlock()
        for connection in audience {
            connection.send(HostEvent(event: HostEventName.ended, session: sessionID))
        }
        reply(to: request, on: connection, error: nil)
    }

    /// Ending a remote Session asks the remote tmux server to destroy its
    /// per-Session tmux session. BatchMode keeps this non-interactive; if the
    /// host cannot be reached without a password the tmux session may remain.
    private func requestRemoteTmuxTermination(for session: HostSession) {
        guard let sshTarget = session.sshTarget else { return }
        let arguments = RemoteSessionLaunch.killArguments(sessionID: session.id, sshTarget: sshTarget)
        DispatchQueue.global(qos: .utility).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: RemoteSessionLaunch.sshPath)
            process.arguments = arguments
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try? process.run()
            process.waitUntilExit()
        }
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

    /// Injects the shell integration scripts bundled with GhosttyTerminal. The
    /// shell's own environment contract restores the user's ZDOTDIR and startup
    /// files, so this does not replace the user's shell configuration.
    private static func integratedShellLaunch(
        shell: String,
        arguments: [String],
        environment: [String: String],
    ) -> (arguments: [String], environment: [String: String]) {
        let name = (shell as NSString).lastPathComponent
        guard name == "zsh" || name == "bash",
              let resources = shellIntegrationResources()
        else { return (arguments, environment) }

        if name == "zsh" {
            let directory = resources.appendingPathComponent("shell-integration/zsh").path
            guard FileManager.default.fileExists(atPath: directory) else {
                return (arguments, environment)
            }
            var env = environment
            if let userZDotDir = env["ZDOTDIR"], !userZDotDir.isEmpty {
                env["GHOSTTY_ZSH_ZDOTDIR"] = userZDotDir
            } else {
                env.removeValue(forKey: "GHOSTTY_ZSH_ZDOTDIR")
            }
            env["ZDOTDIR"] = directory
            return (arguments, env)
        }

        let script = resources.appendingPathComponent("shell-integration/bash/ghostty.bash").path
        guard FileManager.default.fileExists(atPath: script),
              !arguments.contains("-c"),
              // macOS's /bin/bash 3.2 ignores ENV in POSIX mode. Adding
              // --posix without the bootstrap would silently change the
              // user's shell semantics, so only inject into bash 4+.
              (bashMajorVersion(at: shell) ?? 0) >= 4
        else { return (arguments, environment) }

        var remaining: [String] = []
        var norc = false
        var noprofile = false
        var rcfile: String?
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            switch argument {
            case "--norc":
                norc = true
            case "--noprofile":
                noprofile = true
            case "--rcfile", "--init-file":
                if index + 1 < arguments.count {
                    rcfile = arguments[index + 1]
                    index += 1
                }
            default:
                if argument.hasPrefix("--rcfile=") {
                    rcfile = String(argument.dropFirst("--rcfile=".count))
                } else if argument.hasPrefix("--init-file=") {
                    rcfile = String(argument.dropFirst("--init-file=".count))
                } else {
                    remaining.append(argument)
                }
            }
            index += 1
        }

        if !remaining.contains("--posix") {
            remaining.insert("--posix", at: 0)
        }
        var env = environment
        if let previousENV = env["ENV"], !previousENV.isEmpty {
            env["GHOSTTY_BASH_ENV"] = previousENV
        } else {
            env.removeValue(forKey: "GHOSTTY_BASH_ENV")
        }
        env["ENV"] = script
        var inject = "1"
        if norc { inject += " --norc" }
        if noprofile { inject += " --noprofile" }
        env["GHOSTTY_BASH_INJECT"] = inject
        if let rcfile, !rcfile.isEmpty {
            env["GHOSTTY_BASH_RCFILE"] = rcfile
        } else {
            env.removeValue(forKey: "GHOSTTY_BASH_RCFILE")
        }
        if env["HISTFILE"] == nil, let home = env["HOME"], !home.isEmpty {
            env["HISTFILE"] = home + "/.bash_history"
            env["GHOSTTY_BASH_UNEXPORT_HISTFILE"] = "1"
        }
        return (remaining, env)
    }

    private static func bashMajorVersion(at path: String) -> Int? {
        guard FileManager.default.isExecutableFile(atPath: path) else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = ["--version"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            return nil
        }
        process.waitUntilExit()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        guard let output = String(data: data, encoding: .utf8) else { return nil }
        for line in output.split(separator: "\n") {
            guard let marker = line.range(of: "version ") else { continue }
            let remainder = line[marker.upperBound...]
            let digits = remainder.prefix(while: { $0.isNumber })
            if let major = Int(digits) {
                return major
            }
        }
        return nil
    }

    private static func shellIntegrationResources() -> URL? {
        let fileManager = FileManager.default
        let candidates: [URL?] = [Bundle.main.resourceURL, Bundle.main.bundleURL]
        for candidate in candidates {
            guard let root = candidate,
                  let names = try? fileManager.contentsOfDirectory(atPath: root.path),
                  let bundleName = names.sorted().first(where: { $0.hasSuffix("_GhosttyTerminal.bundle") })
            else { continue }
            let resources = root
                .appendingPathComponent(bundleName, isDirectory: true)
                .appendingPathComponent("Contents", isDirectory: true)
                .appendingPathComponent("Resources", isDirectory: true)
                .appendingPathComponent("Ghostty", isDirectory: true)
            if fileManager.fileExists(atPath: resources.path) {
                return resources
            }
        }
        return nil
    }

    private static func runtimeMilliseconds(createdAt: Date, exitAt: Date?) -> UInt64 {
        let elapsed = (exitAt ?? Date()).timeIntervalSince(createdAt)
        return UInt64(max(0, elapsed) * 1000)
    }

    // MARK: - Automatic Session titles

    private func startTitleMonitor() {
        let timer = DispatchSource.makeTimerSource(queue: titleQueue)
        timer.schedule(
            deadline: .now() + .milliseconds(250),
            repeating: .milliseconds(250),
            leeway: .milliseconds(60),
        )
        timer.setEventHandler { [weak self] in
            self?.refreshForegroundTitles()
        }

        lock.lock()
        guard !stopped else {
            lock.unlock()
            return
        }
        titleTimer?.cancel()
        titleTimer = timer
        lock.unlock()
        timer.resume()
    }

    private func refreshForegroundTitles() {
        var changes: [(session: String, title: String)] = []
        lock.lock()
        if !stopped {
            for session in sessions.values {
                guard session.isRunning,
                      !session.isRemote,
                      let masterFD = session.pty?.masterFD,
                      let name = ForegroundProcessName.name(forForegroundOf: masterFD),
                      session.title != name
                else { continue }
                session.title = name
                changes.append((session.id, name))
            }
        }
        let audience = changes.isEmpty ? [] : Array(connections.values)
        lock.unlock()
        guard !changes.isEmpty, !audience.isEmpty else { return }

        for change in changes {
            let event = HostEvent(
                event: HostEventName.title,
                session: change.session,
                title: change.title,
            )
            for connection in audience {
                connection.send(event)
            }
        }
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
            journalTruncated: session.journalTruncated,
            runnerID: session.runnerID,
            runnerName: session.runnerName,
            sshTarget: session.sshTarget,
            tmuxSession: session.tmuxSession,
        )
    }

    // MARK: - PTY reading

    private func readLoop(
        session: HostSession,
        pty: PTYProcess,
        generation: UInt64,
    ) {
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        let fd = pty.masterFD
        defer { close(fd) }

        while true {
            let count = buffer.withUnsafeMutableBytes { raw -> Int in
                guard let base = raw.baseAddress else { return -1 }
                return Darwin.read(fd, base, raw.count)
            }

            if count > 0 {
                let data = Data(buffer[0 ..< count])
                let notifications = session.notificationScanner.consume(data)
                let detectedCwds = session.cwdScanner.consume(data)
                lock.lock()
                guard sessions[session.id] === session else {
                    lock.unlock()
                    // The Session was ended while output was still arriving.
                    // Keep draining and, crucially, fall through to reaping
                    // after EOF instead of returning with a live child.
                    continue
                }
                session.journal.append(data)
                let wasTruncated = session.journalTruncated
                if session.journal.count > Self.maxJournalBytes {
                    session.journal = TerminalJournalTail.trim(
                        session.journal,
                        maxBytes: Self.maxJournalBytes,
                    ).data
                    session.journalTruncated = true
                }
                let truncationSummary = !wasTruncated && session.journalTruncated
                    ? makeSummary(session)
                    : nil
                var changedCwd: String?
                if let cwd = detectedCwds.last, cwd != session.cwd {
                    session.cwd = cwd
                    changedCwd = cwd
                }
                let subscriptions = Array(session.subscriptions.values)
                let audience = Array(connections.values)
                lock.unlock()

                if let changedCwd {
                    let cwdEvent = HostEvent(
                        event: HostEventName.cwd,
                        session: session.id,
                        cwd: changedCwd,
                    )
                    for connection in audience {
                        connection.send(cwdEvent)
                    }
                }

                if let truncationSummary {
                    let event = HostEvent(
                        event: HostEventName.session,
                        session: session.id,
                        summary: truncationSummary,
                    )
                    for connection in audience {
                        connection.send(event)
                    }
                }

                let event = HostEvent(event: HostEventName.output, session: session.id, data: data)
                for subscription in subscriptions {
                    subscription.connection.send(event)
                }
                for notification in notifications {
                    let notificationEvent = HostEvent(
                        event: HostEventName.notify,
                        session: session.id,
                        notificationTitle: notification.title,
                        notificationBody: notification.body,
                    )
                    for connection in audience {
                        connection.send(notificationEvent)
                    }
                }
            } else if count == 0 {
                break
            } else if errno == EINTR {
                continue
            } else {
                break
            }
        }

        var waitInfo = siginfo_t()
        var waitResult: Int32
        repeat {
            waitResult = waitid(
                P_PID,
                id_t(pty.pid),
                &waitInfo,
                WEXITED | WNOWAIT,
            )
        } while waitResult < 0 && errno == EINTR

        var status: Int32 = 0
        var waited: pid_t
        session.processLock.lock()
        if waitResult == 0 {
            repeat {
                waited = waitpid(pty.pid, &status, WNOHANG)
            } while waited < 0 && errno == EINTR
        } else {
            waited = -1
        }
        if waited == pty.pid
            || (waited < 0 && errno == ECHILD)
            || (waitResult < 0 && errno == ECHILD)
        {
            session.processReaped = true
        }
        session.processLock.unlock()
        let exitCode: Int32?
        let exitSignal: Int32?
        if waited == pty.pid {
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

        snapshotLock.lock()
        lock.lock()
        guard sessions[session.id] === session,
              session.ptyGeneration == generation
        else {
            lock.unlock()
            snapshotLock.unlock()
            return
        }
        let exitDate = Date()
        session.pty = nil
        session.isRunning = false
        session.exitCode = exitCode
        session.exitSignal = exitSignal
        session.exitAt = exitDate
        let snapshot: LocalSessionSnapshot? = session.sshTarget == nil
            ? makeLocalSnapshot(session, exitAt: exitDate, exitCode: exitCode, exitSignal: exitSignal)
            : nil
        let audience = Array(connections.values)
        let runtimeMilliseconds = Self.runtimeMilliseconds(
            createdAt: session.createdAt,
            exitAt: exitDate,
        )
        lock.unlock()

        if let snapshot {
            if let evicted = try? snapshotStore.save(snapshot) {
                removeSnapshotBackedSessions(evicted)
            }
        }

        let event = HostEvent(
            event: HostEventName.exit,
            session: session.id,
            exitCode: exitCode,
            exitSignal: exitSignal,
            runtimeMilliseconds: runtimeMilliseconds,
        )
        for connection in audience {
            connection.send(event)
        }
        snapshotLock.unlock()
    }

    private func signalIfNotReaped(session: HostSession, pty: PTYProcess) {
        session.processLock.lock()
        if !session.processReaped {
            kill(-pty.pid, SIGHUP)
        }
        session.processLock.unlock()
    }
}
