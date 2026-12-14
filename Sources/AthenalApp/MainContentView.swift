import AppKit

/// Root content view for the main window. It owns the fixed-height custom
/// titlebar, the collapsible sidebar, the terminal area, and the status bar.
@MainActor
final class MainContentView: NSView {
    let titlebar = TitlebarView(frame: .zero)
    let sidebar = SidebarView(frame: .zero)
    let terminalContainer = FlippedView()
    let statusBar = StatusBarView(frame: .zero)

    private var sidebarWidthConstraint: NSLayoutConstraint?

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = true
        titlebar.translatesAutoresizingMaskIntoConstraints = false
        sidebar.translatesAutoresizingMaskIntoConstraints = false
        terminalContainer.translatesAutoresizingMaskIntoConstraints = false
        statusBar.translatesAutoresizingMaskIntoConstraints = false

        addSubview(titlebar)
        addSubview(sidebar)
        addSubview(terminalContainer)
        addSubview(statusBar)

        let width = sidebar.widthAnchor.constraint(equalToConstant: AthenalMetrics.sidebarWidth)
        sidebarWidthConstraint = width

        NSLayoutConstraint.activate([
            titlebar.leadingAnchor.constraint(equalTo: leadingAnchor),
            titlebar.trailingAnchor.constraint(equalTo: trailingAnchor),
            titlebar.topAnchor.constraint(equalTo: topAnchor),
            titlebar.heightAnchor.constraint(equalToConstant: AthenalMetrics.titlebarHeight),

            sidebar.leadingAnchor.constraint(equalTo: leadingAnchor),
            sidebar.topAnchor.constraint(equalTo: titlebar.bottomAnchor),
            sidebar.bottomAnchor.constraint(equalTo: bottomAnchor),
            width,

            statusBar.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            statusBar.trailingAnchor.constraint(equalTo: trailingAnchor),
            statusBar.bottomAnchor.constraint(equalTo: bottomAnchor),
            statusBar.heightAnchor.constraint(equalToConstant: AthenalMetrics.statusBarHeight),

            terminalContainer.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            terminalContainer.trailingAnchor.constraint(equalTo: trailingAnchor),
            terminalContainer.topAnchor.constraint(equalTo: titlebar.bottomAnchor),
            terminalContainer.bottomAnchor.constraint(equalTo: statusBar.topAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setSidebarVisible(_ visible: Bool) {
        sidebar.isHidden = !visible
        sidebarWidthConstraint?.constant = visible ? AthenalMetrics.sidebarWidth : 0
        needsLayout = true
    }

    override func draw(_ dirtyRect: NSRect) {
        AthenalColor.background.setFill()
        bounds.fill()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}
