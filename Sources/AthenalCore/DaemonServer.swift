import Darwin
import Foundation

/// JSON-over-Unix-socket server for the menu-bar Daemon. It currently owns the
/// workspace document; terminal and session control continues to live in the
/// separate Session Host.
public final class DaemonServer: @unchecked Sendable {
    private let service: DaemonStateService
    private let listenerFD: Int32
    private let listenerPath: String
    private let acceptQueue = DispatchQueue(label: "app.athenal.daemon.accept", qos: .userInitiated)
    private let lock = NSLock()
    private let actionLock = NSLock()
    private var pendingActions: [DaemonUIAction] = []
    private var stopped = false
    public var onUnreadCountChange: (@Sendable (Int) -> Void)?

    public init(
        socketPath: String = HostPaths.daemonSocketURL.path,
        service: DaemonStateService = DaemonStateService(),
    ) throws {
        self.service = service
        listenerPath = socketPath
        listenerFD = try HostSocket.listen(at: socketPath)
    }

    public func start() {
        acceptQueue.async { [weak self] in
            self?.acceptLoop()
        }
    }

    /// Current persisted document, used by the Daemon's own menu without
    /// opening another IPC connection.
    public func currentState() -> AthenalUIState? {
        guard let loaded = try? service.load() else { return nil }
        return loaded.state
    }

    /// Queues a command for the GUI. The menu may be clicked while the GUI is
    /// closed; the newly launched GUI polls and consumes the action.
    public func enqueueUIAction(_ action: DaemonUIAction) {
        actionLock.lock()
        pendingActions.append(action)
        if pendingActions.count > 32 {
            pendingActions.removeFirst(pendingActions.count - 32)
        }
        actionLock.unlock()
    }

    private func takeNextUIAction() -> DaemonUIAction? {
        actionLock.lock()
        defer { actionLock.unlock() }
        guard !pendingActions.isEmpty else { return nil }
        return pendingActions.removeFirst()
    }

    /// Removes remote Session records after the user explicitly chose to end
    /// remote sessions during Quit. Called after the GUI is terminated so no
    /// client can overwrite the cleared document.
    public func clearRemoteSessionRecords() throws {
        try service.update { state in
            state.remoteSessions.removeAll()
        }
    }

    public func stop() {
        lock.lock()
        let alreadyStopped = stopped
        stopped = true
        lock.unlock()
        if alreadyStopped { return }
        shutdown(listenerFD, SHUT_RDWR)
        close(listenerFD)
        try? FileManager.default.removeItem(atPath: listenerPath)
    }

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
                usleep(20_000)
                continue
            }
            do {
                try HostSocket.checkPeerIsCurrentUser(fd)
            } catch {
                close(fd)
                continue
            }

            DispatchQueue(
                label: "app.athenal.daemon.connection.\(UUID().uuidString)",
                qos: .userInitiated,
            ).async { [weak self] in
                self?.serve(fd: fd)
            }
        }
    }

    private func serve(fd: Int32) {
        defer { close(fd) }
        var reader = HostFrameReader()
        var buffer = [UInt8](repeating: 0, count: 32 * 1024)

        while true {
            let count = buffer.withUnsafeMutableBytes { raw -> Int in
                guard let base = raw.baseAddress else { return -1 }
                return Darwin.read(fd, base, raw.count)
            }
            if count > 0 {
                reader.append(Data(buffer[0 ..< count]))
                do {
                    while let body = try reader.nextFrame() {
                        let request = try HostWire.decode(DaemonRequest.self, from: body)
                        let reply = handle(request)
                        let frame = try HostWire.encode(reply)
                        try HostSocket.writeAll(fd: fd, data: frame)
                    }
                } catch {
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

    private func handle(_ request: DaemonRequest) -> DaemonReply {
        switch request.op {
        case DaemonOperation.ping:
            return DaemonReply(id: request.id, ok: true)
        case DaemonOperation.loadState:
            do {
                let loaded = try service.load()
                return DaemonReply(
                    id: request.id,
                    ok: true,
                    state: loaded.state,
                    hasState: loaded.hadState,
                )
            } catch {
                return DaemonReply(id: request.id, ok: false, error: error.localizedDescription)
            }
        case DaemonOperation.saveState:
            guard let state = request.state else {
                return DaemonReply(id: request.id, ok: false, error: AthenalL10n.tr("saveState requires a state document"))
            }
            do {
                try service.save(state)
                return DaemonReply(id: request.id, ok: true, hasState: true)
            } catch {
                return DaemonReply(id: request.id, ok: false, error: error.localizedDescription)
            }
        case DaemonOperation.setUnreadCount:
            onUnreadCountChange?(max(0, request.unreadCount ?? 0))
            return DaemonReply(id: request.id, ok: true)
        case DaemonOperation.takeAction:
            return DaemonReply(id: request.id, ok: true, action: takeNextUIAction())
        default:
            return DaemonReply(id: request.id, ok: false, error: AthenalL10n.fmt("Unknown daemon operation: %@", request.op))
        }
    }
}
