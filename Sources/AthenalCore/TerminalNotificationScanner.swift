import Foundation

public struct TerminalNotificationEvent: Sendable, Equatable {
    public var title: String?
    public var body: String

    public init(title: String? = nil, body: String) {
        self.title = title
        self.body = body
    }
}

/// Incrementally watches a session's byte stream for desktop-notification
/// sequences. It never modifies or delays terminal output.
public final class TerminalNotificationScanner {
    private var pending = Data()
    private var commandStartedAt: Date?
    private let commandThreshold: TimeInterval
    private let now: () -> Date
    private static let maxPendingBytes = 64 * 1024

    public init(commandThreshold: TimeInterval = 2.0, now: @escaping () -> Date = Date.init) {
        self.commandThreshold = commandThreshold
        self.now = now
    }

    public func consume(_ data: Data) -> [TerminalNotificationEvent] {
        pending.append(data)
        var events: [TerminalNotificationEvent] = []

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
            if let event = parse(content) {
                events.append(event)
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
        return events
    }

    private func parse(_ content: Data) -> TerminalNotificationEvent? {
        guard let string = String(data: content, encoding: .utf8) else { return nil }
        let trimmed = string.trimmingCharacters(in: CharacterSet(charactersIn: "\0"))

        if let message = Self.message(after: "9;", in: trimmed) {
            // OSC 9;4 is the progress-reporting extension, not a notification.
            if message.hasPrefix("4;") { return nil }
            let body = Self.clean(message)
            return body.isEmpty ? nil : TerminalNotificationEvent(body: body)
        }

        if let message = Self.message(after: "777;notify;", in: trimmed) {
            if let separator = message.firstIndex(of: ";") {
                let title = Self.clean(String(message[..<separator]))
                let body = Self.clean(String(message[message.index(after: separator)...]))
                return TerminalNotificationEvent(
                    title: title.isEmpty ? nil : title,
                    body: body.isEmpty ? AthenalL10n.tr("Notification") : body,
                )
            }
            let body = Self.clean(message)
            return TerminalNotificationEvent(body: body.isEmpty ? AthenalL10n.tr("Notification") : body)
        }

        if let message = Self.message(after: "133;", in: trimmed) {
            let parts = message.split(separator: ";", omittingEmptySubsequences: false)
            guard let marker = parts.first else { return nil }
            switch marker {
            case "C":
                commandStartedAt = now()
                return nil
            case "D":
                guard let startedAt = commandStartedAt else { return nil }
                commandStartedAt = nil
                let duration = now().timeIntervalSince(startedAt)
                guard duration >= commandThreshold else { return nil }
                return TerminalNotificationEvent(body: AthenalL10n.fmt("Command finished in %@.", Self.duration(duration)))
            default:
                return nil
            }
        }

        return nil
    }

    private static func message(after prefix: String, in string: String) -> String? {
        guard string.hasPrefix(prefix) else { return nil }
        return String(string.dropFirst(prefix.count))
    }

    private static func clean(_ message: String) -> String {
        let scalarView = message.unicodeScalars.map { scalar -> Character in
            if scalar.value < 0x20 || scalar.value == 0x7F {
                return " "
            }
            return Character(scalar)
        }
        return String(scalarView).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func duration(_ interval: TimeInterval) -> String {
        if interval < 60 {
            return AthenalL10n.fmt("%.1fs", interval)
        }
        let total = Int(interval)
        return AthenalL10n.fmt("%dm %ds", total / 60, total % 60)
    }
}
