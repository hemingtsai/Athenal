import Darwin
import Foundation

public enum DaemonClientError: Error, LocalizedError, Sendable {
    case daemon(String)
    case disconnected
    case timedOut

    public var errorDescription: String? {
        switch self {
        case let .daemon(message): message
        case .disconnected: AthenalL10n.tr("The Athenal background service disconnected.")
        case .timedOut: AthenalL10n.tr("The Athenal background service did not answer in time.")
        }
    }
}

/// GUI-side connection to the Daemon's workspace document.
public final class DaemonClient: @unchecked Sendable {
    private let fd: Int32
    private let state = NSLock()
    private var closed = false
    private var pending: [String: CheckedContinuation<DaemonReply, Error>] = [:]
    private let sendQueue: DispatchQueue
    private let readQueue: DispatchQueue
    private let requestTimeout: TimeInterval

    public init(
        path: String = HostPaths.daemonSocketURL.path,
        requestTimeout: TimeInterval = 8,
    ) throws {
        self.requestTimeout = requestTimeout
        fd = try HostSocket.connect(at: path)
        sendQueue = DispatchQueue(label: "app.athenal.daemon.client.write", qos: .userInitiated)
        readQueue = DispatchQueue(label: "app.athenal.daemon.client.read", qos: .userInitiated)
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
        state.unlock()
        closeSocket(error: nil, closeDescriptor: false)
    }

    public func ping() async throws {
        _ = try await request(op: DaemonOperation.ping, state: nil)
    }

    public func loadState() async throws -> (state: AthenalUIState?, hadState: Bool) {
        let reply = try await request(op: DaemonOperation.loadState, state: nil)
        return (reply.state, reply.hasState ?? (reply.state != nil))
    }

    public func saveState(_ state: AthenalUIState) async throws {
        _ = try await request(op: DaemonOperation.saveState, state: state)
    }

    public func setUnreadCount(_ count: Int) async throws {
        _ = try await request(op: DaemonOperation.setUnreadCount, state: nil, unreadCount: max(0, count))
    }

    public func takeUIAction() async throws -> DaemonUIAction? {
        let reply = try await request(op: DaemonOperation.takeAction, state: nil)
        return reply.action
    }

    private func request(
        op: String,
        state: AthenalUIState?,
        unreadCount: Int? = nil,
    ) async throws -> DaemonReply {
        let id = UUID().uuidString
        let message = DaemonRequest(id: id, op: op, state: state, unreadCount: unreadCount)
        let frame = try HostWire.encode(message)
        let timeout = requestTimeout

        return try await withCheckedThrowingContinuation { continuation in
            self.state.lock()
            guard !closed else {
                self.state.unlock()
                continuation.resume(throwing: DaemonClientError.disconnected)
                return
            }
            pending[id] = continuation
            self.state.unlock()

            self.enqueueFrame(frame)

            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) { [weak self] in
                guard let self else { return }
                self.state.lock()
                let waiter = self.pending.removeValue(forKey: id)
                self.state.unlock()
                waiter?.resume(throwing: DaemonClientError.timedOut)
            }
        }
    }

    private func readLoop() {
        var reader = HostFrameReader()
        var buffer = [UInt8](repeating: 0, count: 32 * 1024)
        var terminalError: Error?
        defer { closeSocket(error: terminalError, closeDescriptor: true) }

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
                        let reply = try HostWire.decode(DaemonReply.self, from: body)
                        complete(reply)
                    }
                } catch {
                    terminalError = error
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

    private func complete(_ reply: DaemonReply) {
        guard let id = reply.id else { return }
        state.lock()
        let waiter = pending.removeValue(forKey: id)
        state.unlock()
        guard let waiter else { return }
        if reply.ok {
            waiter.resume(returning: reply)
        } else {
            waiter.resume(throwing: DaemonClientError.daemon(reply.error ?? AthenalL10n.tr("The background service rejected the request.")))
        }
    }

    private func enqueueFrame(_ frame: Data) {
        state.lock()
        guard !closed else {
            state.unlock()
            return
        }
        let writeFD = Darwin.dup(fd)
        state.unlock()
        guard writeFD >= 0 else {
            closeSocket(error: HostSocketError.system("dup", errno), closeDescriptor: false)
            return
        }
        sendQueue.async { [weak self] in
            defer { Darwin.close(writeFD) }
            guard let self else { return }
            self.state.lock()
            let alive = !self.closed
            self.state.unlock()
            guard alive else { return }
            do {
                try HostSocket.writeAll(fd: writeFD, data: frame)
            } catch {
                self.closeSocket(error: error, closeDescriptor: false)
            }
        }
    }

    private func closeSocket(error: Error?, closeDescriptor: Bool) {
        state.lock()
        closed = true
        let waiters = Array(pending.values)
        pending.removeAll()
        state.unlock()

        shutdown(fd, SHUT_RDWR)
        if closeDescriptor {
            Darwin.close(fd)
        }
        for waiter in waiters {
            waiter.resume(throwing: error ?? DaemonClientError.disconnected)
        }
    }
}
