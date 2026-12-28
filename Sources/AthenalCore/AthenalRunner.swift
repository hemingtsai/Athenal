import Foundation

public enum AthenalRunnerKind: String, Codable, Sendable {
    case local
    case remote
}

/// Semantic accent colors offered to Runners. The UI resolves each token to
/// light- and dark-appearance variants, so the stored state never contains
/// raw color values.
public enum AthenalRunnerAccent: String, CaseIterable, Codable, Sendable {
    case red
    case orange
    case amber
    case green
    case teal
    case blue
    case purple
    case pink
}

/// A place a Session can run: the built-in local shell or a remote SSH target
/// that Athenal connects to with `ssh` and `tmux`.
public struct AthenalRunner: Codable, Sendable, Equatable, Identifiable {
    public static let localID = UUID(uuidString: "A7B9C2D4-5E6F-4A8B-9C0D-1E2F3A4B5C6D")!

    public var id: UUID
    public var name: String
    public var kind: AthenalRunnerKind
    public var sshTarget: String?
    public var accent: AthenalRunnerAccent?

    public init(
        id: UUID = UUID(),
        name: String,
        kind: AthenalRunnerKind,
        sshTarget: String? = nil,
        accent: AthenalRunnerAccent? = nil,
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.sshTarget = sshTarget
        self.accent = accent
    }

    public static func local() -> AthenalRunner {
        AthenalRunner(id: localID, name: "Local", kind: .local, sshTarget: nil)
    }

    public var isLocal: Bool { kind == .local }

    public var resolvedSSHTarget: String? {
        guard let target = sshTarget?.trimmingCharacters(in: .whitespacesAndNewlines),
              !target.isEmpty
        else { return nil }
        return target
    }

    /// Keeps the built-in local runner first, removes duplicate ids or extra
    /// local entries, and trims remote fields. Incomplete remote entries stay
    /// editable in Settings until a target is entered.
    public static func normalized(_ runners: [AthenalRunner]) -> [AthenalRunner] {
        var result: [AthenalRunner] = []
        let local = runners.first(where: { $0.id == localID }) ?? .local()
        var builtin = local
        builtin.id = localID
        builtin.kind = .local
        builtin.sshTarget = nil
        if builtin.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            builtin.name = "Local"
        }
        result.append(builtin)

        var seen = Set([localID])
        for var runner in runners where runner.kind == .remote {
            guard seen.insert(runner.id).inserted else { continue }
            runner.name = runner.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if runner.name.isEmpty {
                runner.name = "Remote"
            }
            runner.sshTarget = runner.sshTarget?.trimmingCharacters(in: .whitespacesAndNewlines)
            result.append(runner)
        }
        return result
    }
}
