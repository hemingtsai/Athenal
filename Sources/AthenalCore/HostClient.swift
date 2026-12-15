import Darwin
import Foundation

public enum HostClientError: Error, LocalizedError, Sendable {
    case host(String)
    case disconnected

    public var errorDescription: String? {
        switch self {
        case let .host(message): message
        case .disconnected: AthenalL10n.tr("The Session Host connection closed.")
        }
    }
}

/// Receives terminal events for one attached view. Implementations are called
/// on the Host client's reader queue, never on the main actor.
public protocol HostTerminalSink: AnyObject, Sendable {
    func hostReceiveReplay(_ data: Data)
    func hostReceiveOutput(_ data: Data)
    func hostFinish(exitCode: Int32?, signal: Int32?, runtimeMilliseconds: UInt64)
}

/// Client for the local Session Host. One client owns one socket and can
/// multiplex any number of views and sessions.
public final class HostClient: @unchecked Sendable {
    public let path: String
    public var onLifecycleEvent: (@Sendable (HostEvent) -> Void)?
    public var onDisconnect: (@Sendable (Error?) -> Void)?

    private let fd: Int32
    private let state = NSLock()
    private var closed = false
    private var pending: [String: CheckedContinuation<HostEvent, Error>] = [:]
    private var attachments: [String: Attachment] = [:]
    private var viewsBySession: [String: Set<String>] = [:]
    private let sendQueue: DispatchQueue
    private let readQueue: DispatchQueue
    private let requestTimeout: TimeInterval

    private struct Attachment {
        let session: String
        let sink: HostTerminalSink
    }

    public init(path: String = HostPaths.socketURL.path, requestTimeout: TimeInterval = 8) throws {
        self.path = path
        self.requestTimeout = requestTimeout
        fd = try HostSocket.connect(at: path)
        sendQueue = DispatchQueue(label: "app.athenal.host.client.write", qos: .userInitiated)
        readQueue = DispatchQueue(label: "app.athenal.host.client.read", qos: .userInitiated)
        readQueue.async { [weak self] in
            self?.readLoop()
        }
    }

    public func close() {
        state.lock()
        if closed {
            state.unlock()
            return
        }
        closed = true
        let callbacks = Array(pending.values)
        pending.removeAll()
        attachments.removeAll()
        viewsBySession.removeAll()
        state.unlock()
        Darwin.shutdown(fd, SHUT_RDWR)
        Darwin.close(fd)
        for continuation in callbacks {
            continuation.resume(throwing: HostClientError.disconnected)
        }
        onDisconnect?(nil)
    }

    // MARK: - Control requests

    public func listSessions() async throws -> [HostSessionSummary] {
        let reply = try await request(HostRequest(op: HostOperation.list))
        return reply.sessions ?? []
    }

    public func createSession(
        id: UUID,
        cwd: String? = nil,
        shell: String? = nil,
        arguments: [String]? = nil,
        environment: [String: String]? = nil,
        startupCommand: String? = nil,
        profileID: String? = nil,
        runnerID: String? = nil,
        runnerName: String? = nil,
        sshTarget: String? = nil,
        remoteAttachOnly: Bool? = nil,
        columns: Int = 80,
        rows: Int = 24,
    ) async throws -> HostSessionSummary {
        let message = HostRequest(
            op: HostOperation.create,
            session: id.uuidString,
            cwd: cwd,
            shell: shell,
            args: arguments,
            environment: environment,
            startupCommand: startupCommand,
            profileID: profileID,
            cols: columns,
            rows: rows,
            runnerID: runnerID,
            runnerName: runnerName,
            sshTarget: sshTarget,
            remoteAttachOnly: remoteAttachOnly,
        )
        let reply = try await request(message)
        guard let summary = reply.summary else {
            throw HostClientError.host(AthenalL10n.tr("Session Host returned no summary."))
        }
        return summary
    }

    public func reconnectSession(_ sessionID: String) async throws -> HostSessionSummary {
        let reply = try await request(HostRequest(op: HostOperation.reconnect, session: sessionID))
        guard let summary = reply.summary else {
            throw HostClientError.host(AthenalL10n.tr("Session Host returned no summary."))
        }
        return summary
    }

    public func request(_ request: HostRequest) async throws -> HostEvent {
        let id = request.id ?? UUID().uuidString
        var request = request
        request.id = id
        let frame = try HostWire.encode(request)
        let timeout = requestTimeout

        return try await withCheckedThrowingContinuation { continuation in
            state.lock()
            guard !closed else {
                state.unlock()
                continuation.resume(throwing: HostClientError.disconnected)
                return
            }
            pending[id] = continuation
            state.unlock()

            sendQueue.async { [weak self] in
                guard let self else { return }
                self.state.lock()
                let alive = !self.closed
                self.state.unlock()
                guard alive else { return }
                do {
                    try HostSocket.writeAll(fd: self.fd, data: frame)
                } catch {
                    self.finishWithError(error)
                }
            }

            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) { [weak self] in
                guard let self else { return }
                self.state.lock()
                let waiter = self.pending.removeValue(forKey: id)
                self.state.unlock()
                waiter?.resume(throwing: HostProtocolError.requestTimedOut)
            }
        }
    }

    // MARK: - Views

    public func attach(sessionID: String, viewID: String, sink: HostTerminalSink) {
        state.lock()
        if let previous = attachments.removeValue(forKey: viewID) {
            viewsBySession[previous.session]?.remove(viewID)
        }
        attachments[viewID] = Attachment(session: sessionID, sink: sink)
        viewsBySession[sessionID, default: []].insert(viewID)
        state.unlock()

        guard let frame = try? HostWire.encode(HostRequest(
            op: HostOperation.attach,
            session: sessionID,
            view: viewID,
        )) else { return }
        sendQueue.async { [weak self] in
            guard let self else { return }
            do {
                try HostSocket.writeAll(fd: self.fd, data: frame)
            } catch {
                self.finishWithError(error)
            }
        }
    }

    public func detach(viewID: String) {
        state.lock()
        guard let attachment = attachments.removeValue(forKey: viewID) else {
            state.unlock()
            return
        }
        viewsBySession[attachment.session]?.remove(viewID)
        state.unlock()
        guard let frame = try? HostWire.encode(HostRequest(
            op: HostOperation.detach,
            session: attachment.session,
            view: viewID,
        )) else { return }
        sendQueue.async { [weak self] in
            guard let self else { return }
            try? HostSocket.writeAll(fd: self.fd, data: frame)
        }
    }

    public func input(sessionID: String, data: Data) {
        guard !data.isEmpty else { return }
        guard let frame = try? HostWire.encode(HostRequest(
            op: HostOperation.input,
            session: sessionID,
            data: data,
        )) else { return }
        sendQueue.async { [weak self] in
            guard let self else { return }
            do {
                try HostSocket.writeAll(fd: self.fd, data: frame)
            } catch {
                self.finishWithError(error)
            }
        }
    }

    public func resize(sessionID: String, columns: Int, rows: Int) {
        guard let frame = try? HostWire.encode(HostRequest(
            op: HostOperation.resize,
            session: sessionID,
            cols: columns,
            rows: rows,
        )) else { return }
        sendQueue.async { [weak self] in
            guard let self else { return }
            try? HostSocket.writeAll(fd: self.fd, data: frame)
        }
    }

    public func setTitle(sessionID: String, title: String) {
        sendFireAndForget(HostRequest(
            op: HostOperation.setTitle,
            session: sessionID,
            title: title,
        ))
    }

    public func setCwd(sessionID: String, cwd: String) {
        sendFireAndForget(HostRequest(
            op: HostOperation.setCwd,
            session: sessionID,
            cwd: cwd,
        ))
    }

    private func sendFireAndForget(_ request: HostRequest) {
        guard let frame = try? HostWire.encode(request) else { return }
        sendQueue.async { [weak self] in
            guard let self else { return }
            do {
                try HostSocket.writeAll(fd: self.fd, data: frame)
            } catch {
                self.finishWithError(error)
            }
        }
    }

    public func setSnapshotPolicy(
        retentionDays: Int,
        totalMegabytes: Int,
        perSessionMegabytes: Int = 4,
    ) async throws {
        _ = try await request(HostRequest(
            op: HostOperation.setSnapshotPolicy,
            snapshotRetentionDays: retentionDays,
            snapshotTotalMegabytes: totalMegabytes,
            snapshotPerSessionMegabytes: perSessionMegabytes,
        ))
    }

    public func remoteCwd(sessionID: String) async throws -> String? {
        let event = try await request(HostRequest(
            op: HostOperation.remoteCwd,
            session: sessionID,
        ))
        return event.cwd
    }

    public func endSession(_ sessionID: String) async throws {
        _ = try await request(HostRequest(op: HostOperation.end, session: sessionID))
    }

    /// Ask the Session Host to terminate every local session and exit. The Host
    /// acknowledges before shutting down, so callers can wait for this method
    /// and know that sessions have been ended.
    public func shutdown(killRemoteSessions: Bool = false) async throws {
        _ = try await request(HostRequest(
            op: HostOperation.shutdown,
            killRemoteSessions: killRemoteSessions,
        ))
    }

    // MARK: - Reading

    private func readLoop() {
        var reader = HostFrameReader()
        var buffer = [UInt8](repeating: 0, count: 32 * 1024)
        defer { finishWithError(nil) }

        while true {
            state.lock()
            let isClosed = closed
            state.unlock()
            if isClosed { return }

            let count = buffer.withUnsafeMutableBytes { raw -> Int in
                guard let base = raw.baseAddress else { return -1 }
                return Darwin.read(fd, base, raw.count)
            }
            if count > 0 {
                reader.append(Data(buffer[0 ..< count]))
                do {
                    while let body = try reader.nextFrame() {
                        let event = try HostWire.decode(HostEvent.self, from: body)
                        route(event)
                    }
                } catch {
                    finishWithError(error)
                    return
                }
            } else if count == 0 {
                return
            } else if errno == EINTR {
                continue
            } else {
                return
            }
        }
    }

    private func route(_ event: HostEvent) {
        if let id = event.id, let waiter = takeWaiter(id) {
            if let error = event.error {
                waiter.resume(throwing: HostClientError.host(error))
            } else {
                waiter.resume(returning: event)
            }
            return
        }

        switch event.event {
        case HostEventName.replay:
            guard let viewID = event.view else { return }
            let sink = sink(forView: viewID)
            if let data = event.data {
                sink?.hostReceiveReplay(data)
            }
        case HostEventName.output:
            guard let sessionID = event.session, let data = event.data else { return }
            for sink in sinks(forSession: sessionID) {
                sink.hostReceiveOutput(data)
            }
        case HostEventName.exit:
            guard let sessionID = event.session else { return }
            for sink in sinks(forSession: sessionID) {
                sink.hostFinish(
                    exitCode: event.exitCode,
                    signal: event.exitSignal,
                    runtimeMilliseconds: event.runtimeMilliseconds ?? 0,
                )
            }
            onLifecycleEvent?(event)
        case HostEventName.error:
            onLifecycleEvent?(event)
        default:
            onLifecycleEvent?(event)
        }
    }

    private func takeWaiter(_ id: String) -> CheckedContinuation<HostEvent, Error>? {
        state.lock()
        defer { state.unlock() }
        return pending.removeValue(forKey: id)
    }

    private func sink(forView viewID: String) -> HostTerminalSink? {
        state.lock()
        defer { state.unlock() }
        return attachments[viewID]?.sink
    }

    private func sinks(forSession sessionID: String) -> [HostTerminalSink] {
        state.lock()
        defer { state.unlock() }
        guard let views = viewsBySession[sessionID] else { return [] }
        return views.compactMap { attachments[$0]?.sink }
    }

    private func finishWithError(_ error: Error?) {
        state.lock()
        let wasClosed = closed
        guard !wasClosed else {
            state.unlock()
            return
        }
        closed = true
        let callbacks = Array(pending.values)
        pending.removeAll()
        attachments.removeAll()
        viewsBySession.removeAll()
        state.unlock()

        Darwin.shutdown(fd, SHUT_RDWR)
        Darwin.close(fd)
        for continuation in callbacks {
            continuation.resume(throwing: error ?? HostClientError.disconnected)
        }
        onDisconnect?(error)
    }
}
