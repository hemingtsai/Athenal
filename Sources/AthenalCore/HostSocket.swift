import Darwin
import Foundation

public enum HostSocketError: Error, LocalizedError, Sendable {
    case pathTooLong(String)
    case system(String, Int32)
    case peerNotUser(uid_t)
    case unsafeRuntimeDirectory(String)
    case addressInUse(String)

    public var errorDescription: String? {
        switch self {
        case let .pathTooLong(path):
            AthenalL10n.fmt("Socket path is too long: %@", path)
        case let .system(operation, code):
            AthenalL10n.fmt("%@ failed: %@", operation, String(cString: strerror(code)))
        case let .peerNotUser(uid):
            AthenalL10n.fmt("Rejected a local connection from uid %d.", Int(uid))
        case let .unsafeRuntimeDirectory(path):
            AthenalL10n.fmt("Refusing to use an unsafe Athenal runtime directory: %@", path)
        case let .addressInUse(path):
            AthenalL10n.fmt("An Athenal service is already listening at %@.", path)
        }
    }
}

public enum HostPaths {
    public static var runtimeDirectoryURL: URL {
        privateTemporaryDirectoryURL()
            .appendingPathComponent("athenal-\(getuid())", isDirectory: true)
    }

    static var legacyRuntimeDirectoryURL: URL {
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
        try ensureRuntimeDirectory(
            at: runtimeDirectoryURL,
            migratingLegacyAt: legacyRuntimeDirectoryURL,
        )
    }

    static func ensureRuntimeDirectory(
        at url: URL,
        migratingLegacyAt legacy: URL? = nil,
    ) throws {
        let path = url.path
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true,
        )

        if let fd = openDirectory(path) {
            defer { close(fd) }
            try validateRuntimeDirectory(fd: fd, path: path)
            return
        }

        let openError = errno
        guard openError == ENOENT else {
            if openError == ENOTDIR || openError == ELOOP {
                throw HostSocketError.unsafeRuntimeDirectory(path)
            }
            throw HostSocketError.system("open(\(path))", openError)
        }

        if let legacy {
            try migrateLegacyRuntimeDirectory(from: legacy, to: url)
        }

        if mkdir(path, 0o700) != 0 {
            let mkdirError = errno
            guard mkdirError == EEXIST else {
                throw HostSocketError.system("mkdir(\(path))", mkdirError)
            }
        }

        guard let fd = openDirectory(path) else {
            let error = errno
            if error == ENOTDIR || error == ELOOP {
                throw HostSocketError.unsafeRuntimeDirectory(path)
            }
            throw HostSocketError.system("open(\(path))", error)
        }
        defer { close(fd) }
        try validateRuntimeDirectory(fd: fd, path: path)
    }

    private static func privateTemporaryDirectoryURL() -> URL {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX) + 1)
        let length = confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, buffer.count)
        if length > 0, length <= buffer.count {
            let path = String(
                decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) },
                as: UTF8.self,
            )
            if !path.isEmpty {
                return URL(fileURLWithPath: path, isDirectory: true)
            }
        }
        return URL(
            fileURLWithPath: NSTemporaryDirectory(),
            isDirectory: true,
        )
    }

    private static func openDirectory(_ path: String) -> Int32? {
        let fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        return fd >= 0 ? fd : nil
    }

    private static func validateRuntimeDirectory(fd: Int32, path: String) throws {
        var info = stat()
        guard fstat(fd, &info) == 0 else {
            throw HostSocketError.system("fstat(\(path))", errno)
        }
        guard (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR),
              info.st_uid == getuid()
        else {
            throw HostSocketError.unsafeRuntimeDirectory(path)
        }
        guard fchmod(fd, 0o700) == 0 else {
            throw HostSocketError.system("fchmod(\(path))", errno)
        }
    }

    private static func migrateLegacyRuntimeDirectory(from legacy: URL, to destination: URL) throws {
        var info = stat()
        guard lstat(legacy.path, &info) == 0,
              (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFDIR),
              info.st_uid == getuid(),
              (info.st_mode & 0o077) == 0
        else { return }

        if rename(legacy.path, destination.path) != 0 {
            let error = errno
            // Another process may have migrated first, or removed the legacy
            // directory. In both cases the normal create/validate path below
            // decides whether the destination is usable.
            if error == ENOENT || error == EEXIST {
                return
            }
            throw HostSocketError.system("rename(\(legacy.path))", error)
        }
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
        try removeStaleListenerIfNeeded(at: path)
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
        let fd = try connectRaw(at: path)
        do {
            try checkPeerIsCurrentUser(fd)
        } catch {
            close(fd)
            throw error
        }
        return fd
    }

    private static func connectRaw(at path: String) throws -> Int32 {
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

    private static func removeStaleListenerIfNeeded(at path: String) throws {
        var info = stat()
        guard lstat(path, &info) == 0 else {
            if errno == ENOENT { return }
            throw HostSocketError.system("lstat(\(path))", errno)
        }
        guard (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFSOCK),
              info.st_uid == getuid()
        else {
            throw HostSocketError.unsafeRuntimeDirectory(path)
        }

        let probe: Int32
        do {
            probe = try connectRaw(at: path)
        } catch let error as HostSocketError {
            if case let .system(_, code) = error,
               code == ECONNREFUSED || code == ECONNRESET
            {
                try FileManager.default.removeItem(atPath: path)
                return
            }
            if case let .system(_, code) = error, code == ENOENT {
                return
            }
            throw error
        }
        close(probe)
        throw HostSocketError.addressInUse(path)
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
