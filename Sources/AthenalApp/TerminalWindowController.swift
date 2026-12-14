import AppKit
import GhosttyTerminal

@MainActor
final class TerminalWindowController: NSViewController {
    private let terminalView = TerminalView(frame: .zero)
    private let controller = TerminalController { builder in
        builder.withBackgroundOpacity(1)
        builder.withWindowPaddingX(12)
        builder.withWindowPaddingY(10)
    }

    override func loadView() {
        view = NSView()
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        terminalView.translatesAutoresizingMaskIntoConstraints = false
        terminalView.controller = controller
        terminalView.configuration = TerminalSurfaceOptions(backend: .exec)
        terminalView.setAccessibilityLabel("Terminal")
        view.addSubview(terminalView)

        NSLayoutConstraint.activate([
            terminalView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            terminalView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            terminalView.topAnchor.constraint(equalTo: view.topAnchor),
            terminalView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(terminalView)
    }
}
