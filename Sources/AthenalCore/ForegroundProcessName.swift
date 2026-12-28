import Darwin
import Foundation

/// Resolves the program currently in the foreground of a local Session's PTY.
/// Local terminals use this for their automatic Session title; a user-chosen
/// display name still takes precedence in the GUI.
enum ForegroundProcessName {
    private static let ptyHelperName = "athenal-pty-exec"

    static func name(forForegroundOf masterFD: Int32) -> String? {
        let group = tcgetpgrp(masterFD)
        guard group > 0 else { return nil }
        return name(forProcessGroup: group)
    }

    static func name(forProcessGroup group: pid_t) -> String? {
        guard group > 0 else { return nil }
        guard let name = processName(pid: group), name != ptyHelperName else { return nil }
        return name
    }

    private static func processName(pid: pid_t) -> String? {
        // proc_pidpath's maximum result is four times PATH_MAX on macOS.
        var pathBuffer = [CChar](repeating: 0, count: 4096)
        if proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count)) > 0 {
            let name = URL(fileURLWithPath: string(from: pathBuffer)).lastPathComponent
            if !name.isEmpty {
                return name
            }
        }

        var nameBuffer = [CChar](repeating: 0, count: 1024)
        if proc_name(pid, &nameBuffer, UInt32(nameBuffer.count)) > 0 {
            let name = string(from: nameBuffer)
            if !name.isEmpty {
                return name
            }
        }
        return nil
    }

    private static func string(from buffer: [CChar]) -> String {
        String(
            decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) },
            as: UTF8.self,
        )
    }
}
