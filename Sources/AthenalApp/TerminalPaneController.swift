import AppKit
import AthenalCore
import GhosttyTerminal

final class TerminalIOGate: @unchecked Sendable {
    private let lock = NSLock()
    private var authoritative: Bool

    init(authoritative: Bool) {
        self.authoritative = authoritative
    }

    func setAuthoritative(_ value: Bool) {
        lock.lock()
        authoritative = value
        lock.unlock()
    }

    func canSend() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return authoritative
    }
}

/// One-shot bridge from the terminal's IO thread to the main actor: the first
/// real grid resize is the point at which a new surface is ready to receive
/// reconstructed output at the right width.
private final class TerminalResizeSignal: @unchecked Sendable {
    private let lock = NSLock()
    private var handler: (@Sendable () -> Void)?
    private var fired = false

    func install(_ handler: @escaping @Sendable () -> Void) {
        lock.lock()
        if fired {
            lock.unlock()
            handler()
            return
        }
        self.handler = handler
        lock.unlock()
    }

    func fire() {
        lock.lock()
        fired = true
        let handler = handler
        self.handler = nil
        lock.unlock()
        handler?()
    }
}

/// One attached terminal view. The view is detached (but the process and
/// Session Host session keep running) when its tab closes or its window goes
/// away.
@MainActor
final class TerminalPaneController: NSViewController,
    TerminalSurfaceTitleDelegate,
    TerminalSurfaceGridResizeDelegate,
    TerminalSurfacePwdDelegate,
    TerminalSurfaceCloseDelegate
{
    let sessionID: String
    private let host: HostClient
    private let viewID = UUID().uuidString
    private let terminalSession: InMemoryTerminalSession
    private let sink: TerminalSink
    private let ioGate: TerminalIOGate
    private let resizeSignal: TerminalResizeSignal
    private let terminalView = TerminalView(frame: .zero)
    // Athenal owns the application-level Command shortcuts (new tab, close,
    // splits, workspace navigation). Ghostty's macOS defaults bind many of the
    // same chords inside the terminal surface, so start from an empty binding
    // table and add back only the terminal-local actions Athenal still wants
    // Ghostty to perform.
    private let controller = TerminalController(theme: AthenalTerminalTheme.theme) { builder in
        builder.withBackgroundOpacity(1)
        builder.withWindowPaddingX(12)
        builder.withWindowPaddingY(10)
        builder.withFontFamily("IBM Plex Mono")
        builder.withFontSize(14)
        builder.withCustom("keybind", "clear")
        // Athenal presents exited Sessions itself (status bar, sidebar,
        // Reconnect, final screen). Ghostty's built-in "command failed to
        // launch" panel treats any exit faster than this threshold as a failed
        // launch. Set the threshold to zero and report at least 1 ms so an
        // exited Session is never misreported as a launch failure.
        builder.withCustom("abnormal-command-exit-runtime", "0")
        // Keep the final screen visible after a Session exits instead of
        // letting Ghostty close the view immediately. Acknowledge the exit
        // message with a key press, which becomes a close-view request.
        builder.withCustom("wait-after-command", "true")
        builder.withCustom("keybind", "super+c=copy_to_clipboard:mixed")
        builder.withCustom("keybind", "super+v=paste_from_clipboard")
        builder.withCustom("keybind", "super+a=select_all")
        builder.withCustom("keybind", "super+==increase_font_size:1")
        builder.withCustom("keybind", "super++=increase_font_size:1")
        builder.withCustom("keybind", "super+-=decrease_font_size:1")
        builder.withCustom("keybind", "super+0=reset_font_size")
        builder.withCustom("keybind", "super+k=clear_screen")
    }

    var onCwdChange: ((String) -> Void)?
    var onGridSizeChange: ((Int, Int) -> Void)?
    var onExitAcknowledged: (() -> Void)?

    private(set) var columns: Int
    private(set) var rows: Int
    private var attached = false
    private var detached = false
    private var requestedExitCleanup = false
    private var visible = true
    private var isAuthoritative: Bool

    init(
        host: HostClient,
        sessionID: String,
        columns: Int = 100,
        rows: Int = 30,
        authoritative: Bool = true,
    ) {
        self.host = host
        self.sessionID = sessionID
        self.columns = max(1, columns)
        self.rows = max(1, rows)
        self.isAuthoritative = authoritative

        let gate = TerminalIOGate(authoritative: authoritative)
        ioGate = gate
        let resizeSignal = TerminalResizeSignal()
        self.resizeSignal = resizeSignal
        let session = InMemoryTerminalSession(
            write: { data in
                guard gate.canSend() else { return }
                host.input(sessionID: sessionID, data: data)
            },
            resize: { viewport in
                guard viewport.columns > 0, viewport.rows > 0 else { return }
                resizeSignal.fire()
                guard gate.canSend() else { return }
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
        resizeSignal.install { [weak self] in
            Task { @MainActor [weak self] in
                // The resize callback runs just before Ghostty applies the
                // new grid on its IO thread. Leave that resize a moment to
                // land before asking the Host for replay bytes.
                try? await Task.sleep(for: .milliseconds(50))
                self?.attachIfNeeded()
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        view = FlippedView()
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        terminalView.translatesAutoresizingMaskIntoConstraints = false
        terminalView.controller = controller
        terminalView.configuration = TerminalSurfaceOptions(backend: .inMemory(terminalSession))
        terminalView.delegate = self
        terminalView.setAccessibilityIdentifier("terminal.surface")
        terminalView.setAccessibilityLabel(L10n.tr("Terminal"))
        view.addSubview(terminalView)

        NSLayoutConstraint.activate([
            terminalView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            terminalView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            terminalView.topAnchor.constraint(equalTo: view.topAnchor),
            terminalView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        if !visible {
            terminalView.setSurfaceVisible(false)
        }
    }

    func setVisible(_ visible: Bool) {
        self.visible = visible
        view.isHidden = !visible
        if isViewLoaded {
            terminalView.setSurfaceVisible(visible)
        }
    }

    /// Mirrored views still render the same stream but only the focused pane
    /// may send input, terminal responses, or PTY resize requests.
    func setAuthoritative(_ value: Bool) {
        guard isAuthoritative != value else { return }
        isAuthoritative = value
        ioGate.setAuthoritative(value)
        if value {
            host.resize(sessionID: sessionID, columns: columns, rows: rows)
        }
    }

    func focus() {
        guard visible, isViewLoaded, view.window != nil else { return }
        view.window?.makeFirstResponder(terminalView)
    }

    func detach() {
        guard !detached else { return }
        detached = true
        if attached {
            host.detach(viewID: viewID)
        }
        if isViewLoaded {
            terminalView.delegate = nil
        }
    }

    // MARK: - TerminalSurface delegates

    private func attachIfNeeded() {
        guard !attached, !detached else { return }
        attached = true
        host.attach(sessionID: sessionID, viewID: viewID, sink: sink)
    }

    func terminalDidChangeTitle(_ title: String) {
        // Session titles are owned by the Host's foreground-process tracking;
        // shell-provided titles such as the working directory must not replace
        // them. User-chosen display names live in the Daemon state document.
    }

    func terminalDidResize(_ size: TerminalGridMetrics) {
        columns = Int(size.columns)
        rows = Int(size.rows)
        // A reattached Session receives its raw journal immediately after
        // attach. The attach itself waits for the surface's first real IO
        // resize; local metrics can still describe the old default grid.
        onGridSizeChange?(columns, rows)
    }

    func terminalDidChangeWorkingDirectory(_ path: String) {
        onCwdChange?(path)
    }

    func terminalDidClose(processAlive: Bool) {
        // Ghostty asks to close the view when the user presses a key on the
        // exited-terminal overlay. A local exited Session is ended immediately;
        // a remote connection only detaches its view so tmux stays reconnectable.
        // A live process is never closed by this path.
        guard !processAlive, !requestedExitCleanup else { return }
        requestedExitCleanup = true
        onExitAcknowledged?()
    }

    func resetExitCleanupRequest() {
        requestedExitCleanup = false
    }
}
