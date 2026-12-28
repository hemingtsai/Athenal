import Darwin
import Foundation

/// Runs a short-lived remote control helper without ever inheriting an
/// unbounded wait. Output is written to an unlinked temporary file so a child
/// cannot fill a pipe and deadlock the worker waiting for it to exit.
enum RemoteCommand {
    private static let maximumOutputBytes = 64 * 1024

    static func run(
        executable: URL,
        arguments: [String],
        timeout: TimeInterval,
    ) -> Data? {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        var template = Array("/tmp/athenal-remote-command.XXXXXX".utf8CString)
        let outputFD = template.withUnsafeMutableBufferPointer { buffer -> Int32 in
            guard let base = buffer.baseAddress else { return -1 }
            return mkstemp(base)
        }
        guard outputFD >= 0 else { return nil }
        template.withUnsafeBufferPointer { buffer in
            if let base = buffer.baseAddress {
                unlink(base)
            }
        }
        let outputHandle = FileHandle(fileDescriptor: outputFD, closeOnDealloc: true)
        process.standardOutput = outputHandle

        do {
            try process.run()
        } catch {
            try? outputHandle.close()
            return nil
        }

        let deadline = DispatchTime.now() + max(0.01, timeout)
        while process.isRunning, DispatchTime.now() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        if process.isRunning {
            process.terminate()
            let terminationGrace = DispatchTime.now() + 0.25
            while process.isRunning, DispatchTime.now() < terminationGrace {
                Thread.sleep(forTimeInterval: 0.02)
            }
            if process.isRunning {
                _ = Darwin.kill(process.processIdentifier, SIGKILL)
            }
        }
        process.waitUntilExit()
        let terminatedNormally = !process.isRunning && process.terminationStatus == 0

        _ = lseek(outputFD, 0, SEEK_SET)
        var output = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while output.count < Self.maximumOutputBytes {
            let count = buffer.withUnsafeMutableBytes { raw -> Int in
                guard let base = raw.baseAddress else { return 0 }
                return Darwin.read(outputFD, base, raw.count)
            }
            guard count > 0 else { break }
            output.append(contentsOf: buffer[0 ..< count])
            if output.count >= Self.maximumOutputBytes {
                output = output.prefix(Self.maximumOutputBytes)
                break
            }
        }
        try? outputHandle.close()
        return terminatedNormally ? output : nil
    }
}
