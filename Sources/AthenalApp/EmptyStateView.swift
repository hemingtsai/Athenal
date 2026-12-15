import AppKit

@MainActor
final class EmptyStateView: NSView {
    var onNewSession: (() -> Void)?

    private let titleLabel = PassthroughLabel(
        text: L10n.tr("No open views"),
        font: AthenalFont.serif(size: 18, weight: .medium),
        color: AthenalColor.text,
        alignment: .center,
    )
    private let messageLabel = PassthroughLabel(
        text: L10n.tr("Open a session from the sidebar or create a new one."),
        font: AthenalFont.serif(size: 13),
        color: AthenalColor.muted,
        alignment: .center,
    )
    private lazy var newSessionButton = athenalTextButton(
        title: L10n.tr("New Session"),
        font: AthenalFont.serif(size: 14, weight: .medium),
        color: AthenalColor.text,
        target: self,
        action: #selector(newSessionPressed),
    )

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(titleLabel)
        addSubview(messageLabel)
        addSubview(newSessionButton)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func newSessionPressed() {
        onNewSession?()
    }

    override func layout() {
        super.layout()
        let centerX = bounds.midX
        titleLabel.sizeToFit()
        messageLabel.sizeToFit()
        newSessionButton.sizeToFit()
        let totalHeight = titleLabel.frame.height + 6 + messageLabel.frame.height + 16 + newSessionButton.frame.height
        let top = (bounds.height - totalHeight) / 2
        titleLabel.frame = NSRect(
            x: centerX - titleLabel.frame.width / 2,
            y: top,
            width: titleLabel.frame.width,
            height: titleLabel.frame.height,
        )
        messageLabel.frame = NSRect(
            x: centerX - messageLabel.frame.width / 2,
            y: titleLabel.frame.maxY + 6,
            width: messageLabel.frame.width,
            height: messageLabel.frame.height,
        )
        newSessionButton.frame = NSRect(
            x: centerX - newSessionButton.frame.width / 2,
            y: messageLabel.frame.maxY + 16,
            width: newSessionButton.frame.width,
            height: newSessionButton.frame.height,
        )
    }
}
