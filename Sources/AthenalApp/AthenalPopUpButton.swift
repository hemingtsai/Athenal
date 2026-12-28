import AppKit

/// A pop-up button drawn in the same flat, square language as the rest of the
/// Settings controls. The menu itself stays native so keyboard and trackpad
/// behaviour remain familiar.
@MainActor
final class AthenalPopUpButton: NSPopUpButton {
    override init(frame buttonFrame: NSRect, pullsDown flag: Bool) {
        super.init(frame: buttonFrame, pullsDown: flag)
        configure()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var acceptsFirstResponder: Bool { isEnabled }
    override var canBecomeKeyView: Bool { isEnabled }

    private func configure() {
        isBordered = false
        focusRingType = .none
        font = AthenalFont.serif(size: 13)
        contentTintColor = AthenalColor.text
        menu?.font = AthenalFont.serif(size: 13)
    }

    override func draw(_ dirtyRect: NSRect) {
        let background = isHighlighted ? AthenalColor.selected : AthenalColor.surfaceMuted
        background.setFill()
        bounds.fill()

        // AthenalLineTextField draws its hairline at y = 0 in this flipped view.
        // Matching it keeps a selector visually continuous with the other fields.
        AthenalColor.hairline.setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font ?? AthenalFont.serif(size: 13),
            .foregroundColor: isEnabled ? AthenalColor.text : AthenalColor.muted,
            .paragraphStyle: paragraph,
        ]
        let chevronArea: CGFloat = 24
        let textRect = NSRect(
            x: 4,
            y: (bounds.height - 18) / 2,
            width: max(0, bounds.width - 4 - chevronArea),
            height: 18,
        )
        let value = selectedItem?.title ?? title
        (value as NSString).draw(in: textRect, withAttributes: attributes)

        drawChevron(
            in: NSRect(
                x: bounds.width - chevronArea,
                y: 0,
                width: chevronArea,
                height: bounds.height,
            ),
        )

        if window?.firstResponder === self {
            AthenalColor.text.setStroke()
            let focus = NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5))
            focus.lineWidth = 1
            focus.stroke()
        }
    }

    private func drawChevron(in rect: NSRect) {
        let color = isEnabled ? AthenalColor.textSecondary : AthenalColor.muted
        color.setStroke()

        let path = NSBezierPath()
        path.lineWidth = 1.2
        path.lineCapStyle = .round
        path.lineJoinStyle = .round

        let centerX = rect.midX
        let centerY = rect.midY
        let halfWidth: CGFloat = 4
        let halfHeight: CGFloat = 2

        // The view is flipped, so smaller y values are higher on screen.
        path.move(to: NSPoint(x: centerX - halfWidth, y: centerY - halfHeight))
        path.line(to: NSPoint(x: centerX, y: centerY + halfHeight))
        path.line(to: NSPoint(x: centerX + halfWidth, y: centerY - halfHeight))
        path.stroke()
    }

    override func select(_ item: NSMenuItem?) {
        super.select(item)
        needsDisplay = true
    }

    override func selectItem(at index: Int) {
        super.selectItem(at: index)
        needsDisplay = true
    }

    override func selectItem(withTitle title: String) {
        super.selectItem(withTitle: title)
        needsDisplay = true
    }

    override func selectItem(withTag tag: Int) -> Bool {
        let selected = super.selectItem(withTag: tag)
        needsDisplay = true
        return selected
    }

    override func removeAllItems() {
        super.removeAllItems()
        needsDisplay = true
    }

    override func addItem(withTitle title: String) {
        super.addItem(withTitle: title)
        needsDisplay = true
    }

    override func insertItem(withTitle title: String, at index: Int) {
        super.insertItem(withTitle: title, at: index)
        needsDisplay = true
    }

    override func becomeFirstResponder() -> Bool {
        needsDisplay = true
        return true
    }

    override func resignFirstResponder() -> Bool {
        needsDisplay = true
        return true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}
