import Darwin
import Foundation

public enum PTYError: Error, LocalizedError, Sendable {
    case helperMissing(String)
    case system(String, Int32)
    case spawnFailed(Int32)

    public var errorDescription: String? {
        switch self {
        case let .helperMissing(path):
            AthenalL10n.fmt("The PTY exec helper is missing at %@.", path)
        case let .system(operation, code):
            AthenalL10n.fmt("%@ failed: %@", operation, String(cString: strerror(code)))
        case let .spawnFailed(code):
            AthenalL10n.fmt("posix_spawn failed with code %d.", Int(code))
        }
    }
}

public struct PTYProcess: Sendable {
    public let masterFD: Int32
    public let pid: pid_t

    public static func defaultShell() -> String {
        if let pw = getpwuid(getuid()), let shell = pw.pointee.pw_shell {
            return String(cString: shell)
        }
        if let shell = ProcessInfo.processInfo.environment["SHELL"], !shell.isEmpty {
            return shell
        }
        return "/bin/zsh"
    }

    public static func defaultEnvironment(shell: String) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["SHELL"] = shell
        env["TERM"] = "xterm-256color"
        env["COLORTERM"] = "truecolor"
        env["TERM_PROGRAM"] = "Athenal"
        env["TERM_PROGRAM_VERSION"] = HostWire.version.description
        if env["LANG"] == nil, env["LC_ALL"] == nil {
            env["LANG"] = "en_US.UTF-8"
        }
        return env
    }

    public static func helperExecutableURL() -> URL? {
        if let override = ProcessInfo.processInfo.environment["ATHENAL_PTY_EXEC"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        let executable: URL
        if let path = Bundle.main.executableURL {
            executable = path
        } else {
            executable = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        }
        let directory = executable.deletingLastPathComponent()
        let candidates = [
            directory.appendingPathComponent("athenal-pty-exec"),
            directory.deletingLastPathComponent().appendingPathComponent("Helpers/athenal-pty-exec"),
            directory.deletingLastPathComponent().appendingPathComponent("athenal-pty-exec"),
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    public static func spawn(
        cwd: String,
        shell: String,
        arguments: [String],
        environment: [String: String],
        columns: Int,
        rows: Int,
    ) throws -> PTYProcess {
        guard let helper = helperExecutableURL() else {
            throw PTYError.helperMissing("athenal-pty-exec")
        }

        let master = posix_openpt(O_RDWR | O_NOCTTY)
        guard master >= 0 else { throw PTYError.system("posix_openpt", errno) }
        _ = fcntl(master, F_SETFD, FD_CLOEXEC)

        guard grantpt(master) == 0 else {
            let code = errno
            close(master)
            throw PTYError.system("grantpt", code)
        }
        guard unlockpt(master) == 0 else {
            let code = errno
            close(master)
            throw PTYError.system("unlockpt", code)
        }
        var nameBuffer = [CChar](repeating: 0, count: 1024)
        guard ptsname_r(master, &nameBuffer, nameBuffer.count) == 0 else {
            let code = errno
            close(master)
            throw PTYError.system("ptsname_r", code)
        }
        let name = String(
            decoding: nameBuffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) },
            as: UTF8.self,
        )

        var size = winsize(
            ws_row: UInt16(clamping: rows),
            ws_col: UInt16(clamping: columns),
            ws_xpixel: 0,
            ws_ypixel: 0,
        )
        _ = ioctl(master, TIOCSWINSZ, &size)

        let slave = name.withCString { open($0, O_RDWR | O_NOCTTY | O_CLOEXEC) }
        guard slave >= 0 else {
            let code = errno
            close(master)
            throw PTYError.system("open(\(name))", code)
        }

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_adddup2(&actions, slave, STDIN_FILENO)
        posix_spawn_file_actions_adddup2(&actions, slave, STDOUT_FILENO)
        posix_spawn_file_actions_adddup2(&actions, slave, STDERR_FILENO)

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT))

        let arguments = [helper.path, cwd, shell] + arguments
        var argv: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) }
        argv.append(nil)
        defer { argv.forEach { if let ptr = $0 { free(ptr) } } }

        var envp: [UnsafeMutablePointer<CChar>?] = environment
            .map { strdup("\($0.key)=\($0.value)") }
        envp.append(nil)
        defer { envp.forEach { if let ptr = $0 { free(ptr) } } }

        var pid: pid_t = 0
        let result = argv.withUnsafeBufferPointer { argvBuffer in
            envp.withUnsafeBufferPointer { envBuffer in
                posix_spawn(
                    &pid,
                    helper.path,
                    &actions,
                    &attributes,
                    argvBuffer.baseAddress,
                    envBuffer.baseAddress,
                )
            }
        }

        close(slave)
        guard result == 0 else {
            close(master)
            throw PTYError.spawnFailed(result)
        }
        return PTYProcess(masterFD: master, pid: pid)
    }

    public static func setWindowSize(fd: Int32, columns: Int, rows: Int) throws {
        var size = winsize(
            ws_row: UInt16(clamping: rows),
            ws_col: UInt16(clamping: columns),
            ws_xpixel: 0,
            ws_ypixel: 0,
        )
        guard ioctl(fd, TIOCSWINSZ, &size) == 0 else {
            throw PTYError.system("ioctl(TIOCSWINSZ)", errno)
        }
    }
}
