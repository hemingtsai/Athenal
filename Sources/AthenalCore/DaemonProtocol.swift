import Foundation

public enum DaemonWire {
    public static let version = 1
    public static let portName = "daemon-v1.sock"
}

public enum DaemonOperation {
    public static let loadState = "loadState"
    public static let saveState = "saveState"
    public static let setUnreadCount = "setUnreadCount"
    public static let takeAction = "takeAction"
    public static let ping = "ping"
}

public enum DaemonUIActionKind: String, Codable, Sendable {
    case openWorkspace
    case openSession
    case searchSessions
}

/// One-shot commands raised by the menu-bar Daemon and consumed by the GUI.
public struct DaemonUIAction: Codable, Sendable, Equatable {
    public var kind: DaemonUIActionKind
    public var target: String?

    public init(kind: DaemonUIActionKind, target: String? = nil) {
        self.kind = kind
        self.target = target
    }
}

public struct DaemonRequest: Codable, Sendable {
    public var id: String?
    public var op: String
    public var state: AthenalUIState?
    public var unreadCount: Int?

    public init(
        id: String? = nil,
        op: String,
        state: AthenalUIState? = nil,
        unreadCount: Int? = nil,
    ) {
        self.id = id
        self.op = op
        self.state = state
        self.unreadCount = unreadCount
    }
}

public struct DaemonReply: Codable, Sendable {
    public var id: String?
    public var ok: Bool
    public var error: String?
    public var state: AthenalUIState?
    public var hasState: Bool?
    public var action: DaemonUIAction?

    public init(
        id: String? = nil,
        ok: Bool,
        error: String? = nil,
        state: AthenalUIState? = nil,
        hasState: Bool? = nil,
        action: DaemonUIAction? = nil,
    ) {
        self.id = id
        self.ok = ok
        self.error = error
        self.state = state
        self.hasState = hasState
        self.action = action
    }
}

/// The Daemon's authoritative local workspace document. It serialises load
/// and save so several clients (and the menu bar) can never interleave a
/// read-modify-write cycle on the same file.
public final class DaemonStateService: @unchecked Sendable {
    private let store: AthenalWorkspaceStore
    private let lock = NSLock()
    private var cached: AthenalUIState?
    private var didLoad = false

    public init(store: AthenalWorkspaceStore = AthenalWorkspaceStore()) {
        self.store = store
    }

    public func load() throws -> (state: AthenalUIState?, hadState: Bool) {
        lock.lock()
        defer { lock.unlock() }
        if !didLoad {
            cached = try store.load()
            didLoad = true
        }
        return (cached, cached != nil)
    }

    public func save(_ state: AthenalUIState) throws {
        lock.lock()
        defer { lock.unlock() }
        try store.save(state)
        cached = state
        didLoad = true
    }

    public func update(_ transform: (inout AthenalUIState) -> Void) throws {
        lock.lock()
        defer { lock.unlock() }
        if !didLoad {
            cached = try store.load()
            didLoad = true
        }
        guard var state = cached else { return }
        transform(&state)
        try store.save(state)
        cached = state
    }
}
