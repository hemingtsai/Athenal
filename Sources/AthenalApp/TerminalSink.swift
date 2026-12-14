import AthenalCore
import Foundation
import GhosttyTerminal

/// Bridges the Session Host's byte streams into libghostty's host-managed
/// terminal backend for one view.
final class TerminalSink: HostTerminalSink, @unchecked Sendable {
    let terminal: InMemoryTerminalSession

    init(terminal: InMemoryTerminalSession) {
        self.terminal = terminal
    }

    func hostReceiveReplay(_ data: Data) {
        guard !data.isEmpty else { return }
        terminal.receiveReplay(data)
    }

    func hostReceiveOutput(_ data: Data) {
        guard !data.isEmpty else { return }
        terminal.receive(data)
    }

    func hostFinish(exitCode: Int32?, signal: Int32?) {
        let status: UInt32
        if let exitCode {
            status = UInt32(bitPattern: exitCode)
        } else if let signal {
            status = 128 + UInt32(bitPattern: signal)
        } else {
            status = 0
        }
        terminal.finish(exitCode: status, runtimeMilliseconds: 0)
    }
}
