import AppKit
import AthenalCore
import GhosttyTerminal

@MainActor
final class TerminalWindowController: NSViewController {
    let sessionID: String
    private let host: HostClient
    private let viewID = UUID().uuidString
    private let terminalSession: InMemoryTerminalSession
    private let sink: TerminalSink
    private let terminalView = TerminalView(frame: .zero)
    private let controller = TerminalController { builder in
        builder.withBackgroundOpacity(1)
        builder.withWindowPaddingX(12)
        builder.withWindowPaddingY(10)
    }

    init(host: HostClient, sessionID: String) {
        self.host = host
        self.sessionID = sessionID

        let session = InMemoryTerminalSession(
            write: { data in
                host.input(sessionID: sessionID, data: data)
            },
            resize: { viewport in
                host.resize(
                    sessionID: sessionID,
                    columns: Int(viewport.columns),
                    rows: Int(viewport.rows),
                )
            },
        )
        terminalSession = session
        sink = TerminalSink(terminal: session)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        view = NSView()
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        terminalView.translatesAutoresizingMaskIntoConstraints = false
        terminalView.controller = controller
        terminalView.configuration = TerminalSurfaceOptions(backend: .inMemory(terminalSession))
        terminalView.setAccessibilityLabel("Terminal")
        view.addSubview(terminalView)

        NSLayoutConstraint.activate([
            terminalView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            terminalView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            terminalView.topAnchor.constraint(equalTo: view.topAnchor),
            terminalView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        host.attach(sessionID: sessionID, viewID: viewID, sink: sink)
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        view.window?.makeFirstResponder(terminalView)
    }
}
