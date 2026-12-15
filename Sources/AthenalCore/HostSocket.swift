import Darwin
import Foundation

public enum HostSocketError: Error, LocalizedError, Sendable {
    case pathTooLong(String)
    case system(String, Int32)
    case peerNotUser(uid_t)

    public var errorDescription: String? {
        switch self {
        case let .pathTooLong(path):
            AthenalL10n.fmt("Socket path is too long: %@", path)
        case let .system(operation, code):
            AthenalL10n.fmt("%@ failed: %@", operation, String(cString: strerror(code)))
        case let .peerNotUser(uid):
            AthenalL10n.fmt("Rejected a local connection from uid %d.", Int(uid))
        }
    }
}

public enum HostPaths {
    public static var runtimeDirectoryURL: URL {
        URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appendingPathComponent("athenal-\(getuid())", isDirectory: true)
    }

    public static var socketURL: URL {
        runtimeDirectoryURL.appendingPathComponent(HostWire.portName)
    }

    public static var lockURL: URL {
        runtimeDirectoryURL.appendingPathComponent("session-host.lock")
    }

    public static var daemonSocketURL: URL {
        runtimeDirectoryURL.appendingPathComponent(DaemonWire.portName)
    }

    public static var daemonLockURL: URL {
        runtimeDirectoryURL.appendingPathComponent("daemon.lock")
    }

    public static var supportDirectoryURL: URL {
        let base = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
        ).first ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Athenal", isDirectory: true)
    }

    public static func ensureRuntimeDirectory() throws {
        let url = runtimeDirectoryURL
        try FileManager.default.createDirectory(
            at: url,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700],
        )
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    }

    public static func ensureSupportDirectory() throws {
        try FileManager.default.createDirectory(
            at: supportDirectoryURL,
            withIntermediateDirectories: true,
        )
    }
}

public enum HostSocket {
    private static func address(for path: String) throws -> sockaddr_un {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let bytes = Array(path.utf8)
        let capacity = MemoryLayout.size(ofValue: addr.sun_path)
        guard bytes.count < capacity else {
            throw HostSocketError.pathTooLong(path)
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        return addr
    }

    public static func listen(at path: String) throws -> Int32 {
        try? FileManager.default.removeItem(atPath: path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw HostSocketError.system("socket", errno) }
        var keepAlive: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &keepAlive, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)

        var addr = try address(for: path)
        let bindResult = withUnsafePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindResult == 0 else {
            let code = errno
            close(fd)
            throw HostSocketError.system("bind(\(path))", code)
        }

        guard Darwin.listen(fd, 16) == 0 else {
            let code = errno
            close(fd)
            throw HostSocketError.system("listen", code)
        }
        chmod(path, 0o600)
        return fd
    }

    public static func connect(at path: String) throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw HostSocketError.system("socket", errno) }
        var keepAlive: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &keepAlive, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)

        var addr = try address(for: path)
        let result = withUnsafePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            let code = errno
            close(fd)
            throw HostSocketError.system("connect(\(path))", code)
        }
        return fd
    }

    public static func accept(from listener: Int32) throws -> Int32 {
        var addr = sockaddr_un()
        var length = socklen_t(MemoryLayout<sockaddr_un>.size)
        let fd = withUnsafeMutablePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.accept(listener, sockPtr, &length)
            }
        }
        guard fd >= 0 else { throw HostSocketError.system("accept", errno) }
        var keepAlive: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &keepAlive, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        return fd
    }

    public static func checkPeerIsCurrentUser(_ fd: Int32) throws {
        var uid: uid_t = 0
        var gid: gid_t = 0
        guard getpeereid(fd, &uid, &gid) == 0 else {
            throw HostSocketError.system("getpeereid", errno)
        }
        guard uid == getuid() else {
            throw HostSocketError.peerNotUser(uid)
        }
    }

    public static func writeAll(fd: Int32, data: Data) throws {
        try data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var offset = 0
            while offset < raw.count {
                let written = Darwin.write(fd, base.advanced(by: offset), raw.count - offset)
                if written > 0 {
                    offset += written
                } else if written < 0, errno == EINTR {
                    continue
                } else if written < 0, errno == EAGAIN || errno == EWOULDBLOCK {
                    continue
                } else {
                    throw HostSocketError.system("write", errno)
                }
            }
        }
    }
}
