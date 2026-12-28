import Darwin
import Foundation

/// Server-side connection to one GUI. Every connection owns a reader thread
/// (through a serial dispatch queue) and a serial writer queue, so a slow
/// reader cannot block the PTY loops and a slow writer only blocks its own
/// queue.
final class HostConnection: @unchecked Sendable {
    private static let defaultMaxPendingBytes = 64 * 1024 * 1024

    let fd: Int32
    let id = UUID().uuidString

    private let state = NSLock()
    private var closed = false
    private var notifiedClose = false
    private var readerStarted = false
    private var pendingBytes = 0
    private let maxPendingBytes: Int
    private let readQueue: DispatchQueue
    private let sendQueue: DispatchQueue

    var onRequest: (@Sendable (HostRequest, HostConnection) -> Void)?
    var onClose: (@Sendable (HostConnection) -> Void)?

    init(fd: Int32, maxPendingBytes: Int = HostConnection.defaultMaxPendingBytes) {
        self.fd = fd
        self.maxPendingBytes = max(1, maxPendingBytes)
        readQueue = DispatchQueue(label: "app.athenal.host.connection.read.\(UUID().uuidString)", qos: .userInitiated)
        sendQueue = DispatchQueue(label: "app.athenal.host.connection.write.\(UUID().uuidString)", qos: .userInitiated)
    }

    func start() {
        state.lock()
        guard !closed, !readerStarted else {
            state.unlock()
            return
        }
        readerStarted = true
        state.unlock()
        readQueue.async { [weak self] in
            self?.readLoop()
        }
    }

    func send(_ event: HostEvent) {
        guard let frame = try? HostWire.encode(event) else { return }
        let writeFD: Int32
        state.lock()
        guard !closed, pendingBytes + frame.count <= maxPendingBytes else {
            let shouldClose = !closed
            state.unlock()
            if shouldClose {
                close()
            }
            return
        }
        writeFD = dup(fd)
        guard writeFD >= 0 else {
            state.unlock()
            close()
            return
        }
        pendingBytes += frame.count
        state.unlock()

        sendQueue.async { [weak self] in
            guard let self else {
                Darwin.close(writeFD)
                return
            }
            defer {
                Darwin.close(writeFD)
                self.state.lock()
                self.pendingBytes = max(0, self.pendingBytes - frame.count)
                self.state.unlock()
            }
            guard !self.isClosed else { return }
            do {
                try HostSocket.writeAll(fd: writeFD, data: frame)
            } catch {
                self.close()
            }
        }
    }

    func close() {
        state.lock()
        if closed {
            state.unlock()
            return
        }
        closed = true
        let ownsReader = readerStarted
        let shouldNotify = !notifiedClose && !ownsReader
        if shouldNotify {
            notifiedClose = true
        }
        state.unlock()
        shutdown(fd, SHUT_RDWR)
        if !ownsReader {
            Darwin.close(fd)
            if shouldNotify {
                onClose?(self)
            }
        }
    }

    private var isClosed: Bool {
        state.lock()
        defer { state.unlock() }
        return closed
    }

    private func readLoop() {
        var reader = HostFrameReader()
        var buffer = [UInt8](repeating: 0, count: 32 * 1024)
        defer { finishReadLoop() }
        while !isClosed {
            let count = buffer.withUnsafeMutableBytes { raw -> Int in
                guard let base = raw.baseAddress else { return -1 }
                return Darwin.read(fd, base, raw.count)
            }
            if count > 0 {
                reader.append(Data(buffer[0 ..< count]))
                do {
                    while let body = try reader.nextFrame() {
                        let request = try HostWire.decode(HostRequest.self, from: body)
                        onRequest?(request, self)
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

    /// The reader is the only owner allowed to close the descriptor. Writes
    /// use duplicated descriptors, so shutdown wakes a blocked writer without
    /// closing the original while the reader may still be using it.
    private func finishReadLoop() {
        state.lock()
        closed = true
        let shouldNotify = !notifiedClose
        notifiedClose = true
        state.unlock()
        shutdown(fd, SHUT_RDWR)
        Darwin.close(fd)
        if shouldNotify {
            onClose?(self)
        }
    }
}
