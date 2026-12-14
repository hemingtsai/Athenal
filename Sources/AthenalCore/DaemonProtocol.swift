import Foundation

public enum DaemonWire {
    public static let version = 1
    public static let portName = "daemon-v1.sock"
}

public enum DaemonOperation {
    public static let loadState = "loadState"
    public static let saveState = "saveState"
    public static let setUnreadCount = "setUnreadCount"
    public static let ping = "ping"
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

    public init(
        id: String? = nil,
        ok: Bool,
        error: String? = nil,
        state: AthenalUIState? = nil,
        hasState: Bool? = nil,
    ) {
        self.id = id
        self.ok = ok
        self.error = error
        self.state = state
        self.hasState = hasState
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
