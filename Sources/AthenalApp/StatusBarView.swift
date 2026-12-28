import AppKit

@MainActor
final class StatusBarView: NSView {
    private let dotView = StatusDotView()
    private let runnerLabel = PassthroughLabel(
        text: "",
        font: AthenalFont.mono(size: 10),
        color: AthenalColor.textSecondary,
    )
    private let cwdLabel = PassthroughLabel(
        text: "",
        font: AthenalFont.serif(size: 11),
        color: AthenalColor.textSecondary,
        alignment: .center,
    )
    private let sizeLabel = PassthroughLabel(
        text: "",
        font: AthenalFont.mono(size: 10),
        color: AthenalColor.muted,
        alignment: .right,
    )

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(dotView)
        addSubview(runnerLabel)
        addSubview(cwdLabel)
        addSubview(sizeLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(
        runner: String?,
        cwd: String?,
        columns: Int?,
        rows: Int?,
        dotColor: NSColor = AthenalColor.ok,
    ) {
        dotView.color = dotColor
        if let runner, let cwd, let columns, let rows {
            runnerLabel.stringValue = runner
            cwdLabel.stringValue = (cwd as NSString).abbreviatingWithTildeInPath
            sizeLabel.stringValue = "\(columns)×\(rows)"
            dotView.isHidden = false
            runnerLabel.isHidden = false
            cwdLabel.isHidden = false
            sizeLabel.isHidden = false
        } else {
            runnerLabel.stringValue = ""
            cwdLabel.stringValue = ""
            sizeLabel.stringValue = ""
            dotView.isHidden = true
            runnerLabel.isHidden = true
            cwdLabel.isHidden = true
            sizeLabel.isHidden = true
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let height = bounds.height
        // A label's frame is taller than its ink. These offsets optically center
        // the mono labels and the smaller tilde in the serif path label on the
        // same line as the status dot.
        let monoTextOffset: CGFloat = -2.5
        let cwdTextOffset: CGFloat = -0.5
        dotView.frame = NSRect(x: 12, y: (height - 6) / 2, width: 6, height: 6)
        runnerLabel.sizeToFit()
        runnerLabel.frame = NSRect(
            x: 24,
            y: (height - runnerLabel.frame.height) / 2 + monoTextOffset,
            width: min(runnerLabel.frame.width, 220),
            height: runnerLabel.frame.height,
        )
        sizeLabel.sizeToFit()
        let sizeWidth = min(sizeLabel.frame.width, 80)
        sizeLabel.frame = NSRect(
            x: bounds.width - sizeWidth - 12,
            y: (height - sizeLabel.frame.height) / 2 + monoTextOffset,
            width: sizeWidth,
            height: sizeLabel.frame.height,
        )
        let cwdX = runnerLabel.frame.maxX + 16
        let cwdRight = sizeLabel.frame.minX - 16
        cwdLabel.frame = NSRect(
            x: cwdX,
            y: (height - 16) / 2 + cwdTextOffset,
            width: max(0, cwdRight - cwdX),
            height: 16,
        )
    }

    override func draw(_ dirtyRect: NSRect) {
        AthenalColor.background.setFill()
        bounds.fill()
        AthenalColor.hairline.setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

@MainActor
final class StatusDotView: NSView {
    var color: NSColor = AthenalColor.ok {
        didSet { needsDisplay = true }
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        color.setFill()
        NSBezierPath(ovalIn: bounds.insetBy(dx: 1, dy: 1)).fill()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}
