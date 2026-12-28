import Foundation

/// Builds the system SSH invocation that attaches a Session Host terminal to
/// one dedicated tmux session on a remote host. No Athenal code is installed
/// on the remote; the remote side only needs a POSIX shell and tmux.
enum RemoteSessionLaunch {
    static let sshPath = "/usr/bin/ssh"
    static let tmuxSocketName = "athenal"

    static func tmuxSessionName(for sessionID: String) -> String {
        "athenal-\(sessionID.lowercased())"
    }

    static func sshArguments(
        sessionID: String,
        sshTarget: String,
        attachOnly: Bool,
        workingDirectory: String? = nil,
    ) -> [String] {
        [
            "-tt",
            "-o", "ServerAliveInterval=15",
            "-o", "ServerAliveCountMax=3",
            "--",
            sshTarget,
            remoteCommand(
                sessionID: sessionID,
                attachOnly: attachOnly,
                workingDirectory: workingDirectory,
            ),
        ]
    }

    static func cwdArguments(sessionID: String, sshTarget: String) -> [String] {
        [
            "-o", "BatchMode=yes",
            "-o", "ConnectTimeout=4",
            "-o", "ServerAliveInterval=2",
            "-o", "ServerAliveCountMax=2",
            "--",
            sshTarget,
            cwdCommand(sessionID: sessionID),
        ]
    }

    static func cwdCommand(sessionID: String) -> String {
        let environment = "TMUX_TMPDIR=/tmp; export TMUX_TMPDIR; PATH=\"$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH\"; export PATH; "
        return "\(environment)tmux -L \(tmuxSocketName) display-message -p -t \(tmuxSessionName(for: sessionID)) '#{pane_current_path}'"
    }

    static func killArguments(sessionID: String, sshTarget: String) -> [String] {
        [
            "-o", "BatchMode=yes",
            "-o", "ConnectTimeout=8",
            "--",
            sshTarget,
            killCommand(sessionID: sessionID),
        ]
    }

    static func killCommand(sessionID: String) -> String {
        let environment = "TMUX_TMPDIR=/tmp; export TMUX_TMPDIR; PATH=\"$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH\"; export PATH; "
        return "\(environment)tmux -L \(tmuxSocketName) kill-session -t \(tmuxSessionName(for: sessionID)) >/dev/null 2>&1"
    }

    static func remoteCommand(
        sessionID: String,
        attachOnly: Bool,
        workingDirectory: String? = nil,
    ) -> String {
        let script = remoteScript(
            sessionID: sessionID,
            attachOnly: attachOnly,
            workingDirectory: workingDirectory,
        )
        let escaped = script.replacingOccurrences(of: "'", with: "'\\''")
        return "sh -c '\(escaped)'"
    }

    static func remoteScript(
        sessionID: String,
        attachOnly: Bool,
        workingDirectory: String? = nil,
    ) -> String {
        let session = tmuxSessionName(for: sessionID)
        let tmuxMissingMessage = AthenalL10n.tr("Athenal: tmux is required on this host. Install tmux (for example: brew install tmux, sudo apt install tmux, or sudo dnf install tmux) and start the remote session again.")
        let sessionMissingMessage = AthenalL10n.tr("Athenal: the remote tmux session is no longer running.")
        var lines: [String] = [
            "TMUX_TMPDIR=/tmp; export TMUX_TMPDIR",
            "PATH=\"$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH\"; export PATH",
            "if ! command -v tmux >/dev/null 2>&1; then",
            "  printf '%s\\n' \(shellQuote(tmuxMissingMessage)) >&2",
            "  exit 127",
            "fi",
            "SESSION=\"\(session)\"",
            "if tmux -L \(tmuxSocketName) has-session -t \"$SESSION\" 2>/dev/null; then",
            "  tmux -L \(tmuxSocketName) set-option -g status off >/dev/null 2>&1",
            "  tmux -L \(tmuxSocketName) set-option -g default-terminal tmux-256color >/dev/null 2>&1",
            "  tmux -L \(tmuxSocketName) set-option -g allow-passthrough on >/dev/null 2>&1",
            "  exec tmux -L \(tmuxSocketName) attach-session -t \"$SESSION\"",
            "fi",
        ]
        if attachOnly {
            lines += [
                "printf '%s\\n' \(shellQuote(sessionMissingMessage)) >&2",
                "exit 1",
            ]
        } else {
            let startDirectory = workingDirectory
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .flatMap { $0.hasPrefix("/") ? shellQuote($0) : nil }
            if let startDirectory {
                lines.append(
                    "tmux -L \(tmuxSocketName) -f /dev/null new-session -d -s \"$SESSION\" -c \(startDirectory) >/dev/null 2>&1 || tmux -L \(tmuxSocketName) -f /dev/null new-session -d -s \"$SESSION\" >/dev/null 2>&1 || exit 1",
                )
            } else {
                lines.append(
                    "tmux -L \(tmuxSocketName) -f /dev/null new-session -d -s \"$SESSION\" >/dev/null 2>&1 || exit 1",
                )
            }
            lines += [
                "tmux -L \(tmuxSocketName) set-option -g status off >/dev/null 2>&1",
                "tmux -L \(tmuxSocketName) set-option -g mouse on >/dev/null 2>&1",
                "tmux -L \(tmuxSocketName) set-option -g default-terminal tmux-256color >/dev/null 2>&1",
                "tmux -L \(tmuxSocketName) set-option -g focus-events on >/dev/null 2>&1",
                "tmux -L \(tmuxSocketName) set-option -g allow-passthrough on >/dev/null 2>&1",
                "exec tmux -L \(tmuxSocketName) attach-session -t \"$SESSION\"",
            ]
        }
        return lines.joined(separator: "\n")
    }

    private static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
