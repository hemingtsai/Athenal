import Foundation

/// Wire protocol between the Athenal GUI and the per-user Session Host.
///
/// The transport is a Unix domain socket carrying length-prefixed JSON frames.
/// Terminal bytes are carried as `Data` fields, which JSONEncoder encodes as
/// base64. The protocol is deliberately event-oriented: control requests may
/// carry an `id`, and the matching reply has the same `id`.
public enum HostWire {
    public static let version = 1
    public static let maxFrameBytes = 16 * 1024 * 1024
    public static let portName = "session-host-v1.sock"

    public static func encode<T: Encodable>(_ value: T) throws -> Data {
        let body = try JSONEncoder().encode(value)
        guard body.count <= maxFrameBytes else {
            throw HostProtocolError.frameTooLarge(body.count)
        }
        var frame = Data(capacity: 4 + body.count)
        var length = UInt32(body.count).bigEndian
        withUnsafeBytes(of: &length) { frame.append(contentsOf: $0) }
        frame.append(body)
        return frame
    }

    public static func decode<T: Decodable>(_ type: T.Type, from body: Data) throws -> T {
        try JSONDecoder().decode(type, from: body)
    }
}

public enum HostProtocolError: Error, LocalizedError, Sendable {
    case frameTooLarge(Int)
    case invalidFrame
    case hostUnavailable
    case requestTimedOut

    public var errorDescription: String? {
        switch self {
        case let .frameTooLarge(size): AthenalL10n.fmt("Host message is too large (%d bytes).", size)
        case .invalidFrame: AthenalL10n.tr("The Session Host sent an invalid frame.")
        case .hostUnavailable: AthenalL10n.tr("The Session Host is not available.")
        case .requestTimedOut: AthenalL10n.tr("The Session Host did not answer in time.")
        }
    }
}

public enum HostOperation {
    public static let list = "list"
    public static let create = "create"
    public static let attach = "attach"
    public static let detach = "detach"
    public static let input = "input"
    public static let resize = "resize"
    public static let setTitle = "setTitle"
    public static let setCwd = "setCwd"
    public static let reconnect = "reconnect"
    public static let remoteCwd = "remoteCwd"
    public static let setSnapshotPolicy = "setSnapshotPolicy"
    public static let end = "end"
    public static let shutdown = "shutdown"
}

public enum HostEventName {
    public static let reply = "reply"
    public static let sessions = "sessions"
    public static let session = "session"
    public static let replay = "replay"
    public static let output = "output"
    public static let exit = "exit"
    public static let ended = "ended"
    public static let notify = "notify"
    public static let cwd = "cwd"
    public static let title = "title"
    public static let error = "error"
}

public struct HostRequest: Codable, Sendable {
    public var id: String?
    public var op: String
    public var session: String?
    public var view: String?
    public var cwd: String?
    public var shell: String?
    public var args: [String]?
    public var environment: [String: String]?
    public var startupCommand: String?
    public var profileID: String?
    public var cols: Int?
    public var rows: Int?
    public var data: Data?
    public var title: String?
    public var runnerID: String?
    public var runnerName: String?
    public var sshTarget: String?
    public var remoteAttachOnly: Bool?
    public var killRemoteSessions: Bool?
    public var snapshotRetentionDays: Int?
    public var snapshotTotalMegabytes: Int?
    public var snapshotPerSessionMegabytes: Int?

    public init(
        id: String? = nil,
        op: String,
        session: String? = nil,
        view: String? = nil,
        cwd: String? = nil,
        shell: String? = nil,
        args: [String]? = nil,
        environment: [String: String]? = nil,
        startupCommand: String? = nil,
        profileID: String? = nil,
        cols: Int? = nil,
        rows: Int? = nil,
        data: Data? = nil,
        title: String? = nil,
        runnerID: String? = nil,
        runnerName: String? = nil,
        sshTarget: String? = nil,
        remoteAttachOnly: Bool? = nil,
        killRemoteSessions: Bool? = nil,
        snapshotRetentionDays: Int? = nil,
        snapshotTotalMegabytes: Int? = nil,
        snapshotPerSessionMegabytes: Int? = nil,
    ) {
        self.id = id
        self.op = op
        self.session = session
        self.view = view
        self.cwd = cwd
        self.shell = shell
        self.args = args
        self.environment = environment
        self.startupCommand = startupCommand
        self.profileID = profileID
        self.cols = cols
        self.rows = rows
        self.data = data
        self.title = title
        self.runnerID = runnerID
        self.runnerName = runnerName
        self.sshTarget = sshTarget
        self.remoteAttachOnly = remoteAttachOnly
        self.killRemoteSessions = killRemoteSessions
        self.snapshotRetentionDays = snapshotRetentionDays
        self.snapshotTotalMegabytes = snapshotTotalMegabytes
        self.snapshotPerSessionMegabytes = snapshotPerSessionMegabytes
    }
}

public struct HostSessionSummary: Codable, Sendable, Equatable {
    public var id: String
    public var title: String
    public var cwd: String
    public var shell: String
    public var profileID: String?
    public var cols: Int
    public var rows: Int
    public var isRunning: Bool
    public var createdAt: Date
    public var exitCode: Int32?
    public var exitSignal: Int32?
    public var exitAt: Date?
    public var journalBytes: Int
    public var journalTruncated: Bool?
    public var runnerID: String?
    public var runnerName: String?
    public var sshTarget: String?
    public var tmuxSession: String?

    public init(
        id: String,
        title: String,
        cwd: String,
        shell: String,
        profileID: String? = nil,
        cols: Int,
        rows: Int,
        isRunning: Bool,
        createdAt: Date,
        exitCode: Int32? = nil,
        exitSignal: Int32? = nil,
        exitAt: Date? = nil,
        journalBytes: Int = 0,
        journalTruncated: Bool? = nil,
        runnerID: String? = nil,
        runnerName: String? = nil,
        sshTarget: String? = nil,
        tmuxSession: String? = nil,
    ) {
        self.id = id
        self.title = title
        self.cwd = cwd
        self.shell = shell
        self.profileID = profileID
        self.cols = cols
        self.rows = rows
        self.isRunning = isRunning
        self.createdAt = createdAt
        self.exitCode = exitCode
        self.exitSignal = exitSignal
        self.exitAt = exitAt
        self.journalBytes = journalBytes
        self.journalTruncated = journalTruncated
        self.runnerID = runnerID
        self.runnerName = runnerName
        self.sshTarget = sshTarget
        self.tmuxSession = tmuxSession
    }
}

public struct HostEvent: Codable, Sendable {
    public var event: String
    public var id: String?
    public var session: String?
    public var view: String?
    public var data: Data?
    public var last: Bool?
    public var summary: HostSessionSummary?
    public var sessions: [HostSessionSummary]?
    public var error: String?
    public var exitCode: Int32?
    public var exitSignal: Int32?
    public var runtimeMilliseconds: UInt64?
    public var notificationTitle: String?
    public var notificationBody: String?
    public var cwd: String?
    public var title: String?

    public init(
        event: String,
        id: String? = nil,
        session: String? = nil,
        view: String? = nil,
        data: Data? = nil,
        last: Bool? = nil,
        summary: HostSessionSummary? = nil,
        sessions: [HostSessionSummary]? = nil,
        error: String? = nil,
        exitCode: Int32? = nil,
        exitSignal: Int32? = nil,
        runtimeMilliseconds: UInt64? = nil,
        notificationTitle: String? = nil,
        notificationBody: String? = nil,
        cwd: String? = nil,
        title: String? = nil,
    ) {
        self.event = event
        self.id = id
        self.session = session
        self.view = view
        self.data = data
        self.last = last
        self.summary = summary
        self.sessions = sessions
        self.error = error
        self.exitCode = exitCode
        self.exitSignal = exitSignal
        self.runtimeMilliseconds = runtimeMilliseconds
        self.notificationTitle = notificationTitle
        self.notificationBody = notificationBody
        self.cwd = cwd
        self.title = title
    }
}

/// One frame reader per connection. Frames are a 4-byte big-endian length
/// followed by a JSON body.
public struct HostFrameReader: Sendable {
    private var buffer = Data()

    public init() {}

    public mutating func append(_ data: Data) {
        buffer.append(data)
    }

    public mutating func nextFrame() throws -> Data? {
        guard buffer.count >= 4 else { return nil }
        let length = buffer.withUnsafeBytes { raw -> UInt32 in
            let bytes = raw.bindMemory(to: UInt8.self)
            return (UInt32(bytes[0]) << 24)
                | (UInt32(bytes[1]) << 16)
                | (UInt32(bytes[2]) << 8)
                | UInt32(bytes[3])
        }
        guard length <= HostWire.maxFrameBytes else {
            throw HostProtocolError.frameTooLarge(Int(length))
        }
        let total = 4 + Int(length)
        guard buffer.count >= total else { return nil }
        let body = buffer.subdata(in: 4 ..< total)
        buffer.removeSubrange(0 ..< total)
        return body
    }
}
