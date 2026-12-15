import Foundation

/// Incrementally observes a session's terminal byte stream for OSC 7 working
/// directory reports. It does not modify or delay output.
///
/// The Session Host owns this scan because its view of the stream is
/// host-agnostic: a remote shell's OSC 7 may name the remote host, which the
/// terminal emulator may reject, while the path is still useful to the Host
/// for the status bar and for inheriting a directory into a new split.
public final class TerminalCwdScanner {
    private var pending = Data()
    private static let maxPendingBytes = 64 * 1024

    public init() {}

    public func consume(_ data: Data) -> [String] {
        pending.append(data)
        var paths: [String] = []

        while let start = pending.range(of: Data([0x1B, 0x5D])) {
            if start.lowerBound > pending.startIndex {
                pending.removeSubrange(pending.startIndex ..< start.lowerBound)
            }

            var terminator: (end: Int, next: Int)?
            var index = pending.startIndex + 2
            while index < pending.endIndex {
                let byte = pending[index]
                if byte == 0x07 {
                    terminator = (index, pending.index(after: index))
                    break
                }
                if byte == 0x1B {
                    let nextIndex = pending.index(after: index)
                    if nextIndex < pending.endIndex, pending[nextIndex] == 0x5C {
                        terminator = (index, pending.index(after: nextIndex))
                        break
                    }
                }
                index = pending.index(after: index)
            }

            guard let terminator else {
                if pending.count > Self.maxPendingBytes {
                    pending.removeAll(keepingCapacity: true)
                }
                break
            }

            let content = Data(pending[(pending.startIndex + 2) ..< terminator.end])
            if let path = parse(content) {
                paths.append(path)
            }
            pending.removeSubrange(pending.startIndex ..< terminator.next)
        }

        if pending.range(of: Data([0x1B, 0x5D])) == nil {
            if pending.last == 0x1B {
                pending = Data([0x1B])
            } else {
                pending.removeAll(keepingCapacity: true)
            }
        }
        if pending.count > Self.maxPendingBytes {
            pending.removeAll(keepingCapacity: true)
        }
        return paths
    }

    private func parse(_ content: Data) -> String? {
        guard let string = String(data: content, encoding: .utf8),
              string.hasPrefix("7;")
        else { return nil }
        let uri = String(string.dropFirst(2))
            .trimmingCharacters(in: CharacterSet(charactersIn: "\0\r\n"))
        guard uri.hasPrefix("file://") else { return nil }
        let remainder = uri.dropFirst("file://".count)
        guard let slash = remainder.firstIndex(of: "/") else { return nil }
        let rawPath = String(remainder[slash...])
        let path = rawPath.removingPercentEncoding ?? rawPath
        guard path.hasPrefix("/") else { return nil }
        return path
    }
}
