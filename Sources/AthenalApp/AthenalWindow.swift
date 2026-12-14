import AppKit

/// The window tells the controller whenever AppKit gives terminal focus to a
/// different view. That keeps the model's focused pane in sync with clicks,
/// keyboard focus, and programmatic focus transfer.
@MainActor
final class AthenalWindow: NSWindow {
    var onFirstResponderChange: ((NSResponder?) -> Void)?

    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        let accepted = super.makeFirstResponder(responder)
        if accepted {
            onFirstResponderChange?(responder)
        }
        return accepted
    }
}
