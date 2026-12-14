import Darwin
import Foundation

/// Server-side connection to one GUI. Every connection owns a reader thread
/// (through a serial dispatch queue) and a serial writer queue, so a slow
/// reader cannot block the PTY loops and a slow writer only blocks its own
/// queue.
final class HostConnection: @unchecked Sendable {
    let fd: Int32
    let id = UUID().uuidString

    private let state = NSLock()
    private var closed = false
    private let readQueue: DispatchQueue
    private let sendQueue: DispatchQueue

    var onRequest: (@Sendable (HostRequest, HostConnection) -> Void)?
    var onClose: (@Sendable (HostConnection) -> Void)?

    init(fd: Int32) {
        self.fd = fd
        readQueue = DispatchQueue(label: "app.athenal.host.connection.read.\(UUID().uuidString)", qos: .userInitiated)
        sendQueue = DispatchQueue(label: "app.athenal.host.connection.write.\(UUID().uuidString)", qos: .userInitiated)
    }

    func start() {
        readQueue.async { [weak self] in
            self?.readLoop()
        }
    }

    func send(_ event: HostEvent) {
        guard let frame = try? HostWire.encode(event) else { return }
        sendQueue.async { [weak self] in
            guard let self else { return }
            self.state.lock()
            let alive = !self.closed
            self.state.unlock()
            guard alive else { return }
            do {
                try HostSocket.writeAll(fd: self.fd, data: frame)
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
        state.unlock()
        shutdown(fd, SHUT_RDWR)
        Darwin.close(fd)
        onClose?(self)
    }

    private var isClosed: Bool {
        state.lock()
        defer { state.unlock() }
        return closed
    }

    private func readLoop() {
        var reader = HostFrameReader()
        var buffer = [UInt8](repeating: 0, count: 32 * 1024)
        defer { close() }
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
}
