import Foundation

/// Durable metadata for a remote Session. The Session Host can be restarted
/// while the tmux session on the remote keeps running; this record is enough
/// for the GUI to ask a fresh Host to attach to the same tmux session with the
/// same Session id and pinned Runner.
public struct AthenalRemoteSessionRecord: Codable, Sendable, Equatable {
    public var runnerID: String?
    public var runnerName: String
    public var sshTarget: String
    public var tmuxSession: String

    public init(
        runnerID: String?,
        runnerName: String,
        sshTarget: String,
        tmuxSession: String,
    ) {
        self.runnerID = runnerID
        self.runnerName = runnerName
        self.sshTarget = sshTarget
        self.tmuxSession = tmuxSession
    }
}
