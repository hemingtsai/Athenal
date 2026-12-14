import AppKit

/// A label that does not take mouse events so the row or titlebar behind it can
/// handle selection and window dragging.
final class PassthroughLabel: NSTextField {
    init(text: String = "", font: NSFont, color: NSColor, alignment: NSTextAlignment = .left) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = true
        stringValue = text
        self.font = font
        textColor = color
        self.alignment = alignment
        isEditable = false
        isSelectable = false
        isBezeled = false
        drawsBackground = false
        isBordered = false
        lineBreakMode = .byTruncatingTail
        maximumNumberOfLines = 1
        usesSingleLineMode = true
        refusesFirstResponder = true
        cell?.truncatesLastVisibleLine = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}


@MainActor
final class AthenalCheckbox: NSView {
    var title: String {
        didSet {
            setAccessibilityLabel(title)
            needsDisplay = true
        }
    }
    var isOn: Bool {
        didSet {
            setAccessibilityValue(NSNumber(value: isOn ? 1 : 0))
            needsDisplay = true
        }
    }
    var isEnabled = true {
        didSet {
            setAccessibilityEnabled(isEnabled)
            needsDisplay = true
            if !isEnabled, window?.firstResponder === self {
                window?.makeFirstResponder(nil)
            }
        }
    }
    var onChange: ((Bool) -> Void)?
    private var hovered = false
    private var trackingArea: NSTrackingArea?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { isEnabled }
    override var canBecomeKeyView: Bool { isEnabled }

    init(title: String, isOn: Bool) {
        self.title = title
        self.isOn = isOn
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.checkBox)
        setAccessibilityLabel(title)
        setAccessibilityValue(NSNumber(value: isOn ? 1 : 0))
        setAccessibilityEnabled(true)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil,
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        hovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        hovered = false
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let boxRect = NSRect(x: 1, y: (bounds.height - 14) / 2, width: 14, height: 14)
        let boxColor = isEnabled ? AthenalColor.text : AthenalColor.muted

        if isOn {
            boxColor.setFill()
            boxRect.fill()
            let path = NSBezierPath()
            path.lineWidth = 1.6
            path.lineCapStyle = .square
            AthenalColor.background.setStroke()
            path.move(to: NSPoint(x: boxRect.minX + 3.2, y: boxRect.midY))
            path.line(to: NSPoint(x: boxRect.minX + 6.0, y: boxRect.maxY - 3.4))
            path.line(to: NSPoint(x: boxRect.minX + 10.8, y: boxRect.minY + 3.6))
            path.stroke()
        } else {
            boxColor.withAlphaComponent(hovered ? 0.9 : 0.55).setStroke()
            let path = NSBezierPath(rect: boxRect.insetBy(dx: 0.5, dy: 0.5))
            path.lineWidth = 1
            path.stroke()
        }

        let attributes: [NSAttributedString.Key: Any] = [
            .font: AthenalFont.serif(size: 13),
            .foregroundColor: isEnabled ? AthenalColor.text : AthenalColor.muted,
        ]
        let titleRect = NSRect(
            x: 24,
            y: (bounds.height - 18) / 2,
            width: max(0, bounds.width - 24),
            height: 18,
        )
        (title as NSString).draw(in: titleRect, withAttributes: attributes)

        if window?.firstResponder === self {
            let titleWidth = (title as NSString).size(withAttributes: attributes).width
            let focusWidth = min(bounds.width, 28 + ceil(titleWidth) + 4)
            AthenalColor.text.setStroke()
            let focus = NSBezierPath(
                rect: NSRect(x: 0.5, y: 1.5, width: max(0, focusWidth - 1), height: max(0, bounds.height - 3)),
            )
            focus.lineWidth = 1
            focus.stroke()
        }
    }

    private func toggle() {
        guard isEnabled else { return }
        isOn.toggle()
        onChange?(isOn)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        toggle()
    }

    override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers == " " {
            toggle()
        } else {
            super.keyDown(with: event)
        }
    }

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        toggle()
        return true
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


final class AthenalLineTextField: NSTextField {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        isBezeled = false
        drawsBackground = false
        focusRingType = .none
        font = AthenalFont.mono(size: 12)
        textColor = AthenalColor.text
        backgroundColor = AthenalColor.surfaceMuted
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        AthenalColor.surfaceMuted.setFill()
        bounds.fill()
        super.draw(dirtyRect)
        AthenalColor.hairline.setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

final class HairlineView: NSView {
    var color: NSColor = AthenalColor.hairline {
        didSet { needsDisplay = true }
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        color.setFill()
        bounds.fill()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

final class AthenalBackgroundView: NSView {
    var color: NSColor = AthenalColor.background {
        didSet { needsDisplay = true }
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        color.setFill()
        bounds.fill()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

@MainActor
func athenalTextButton(
    title: String,
    font: NSFont,
    color: NSColor,
    target: AnyObject?,
    action: Selector,
) -> NSButton {
    let button = NSButton(title: title, target: target, action: action)
    button.isBordered = false
    button.bezelStyle = .regularSquare
    button.font = font
    button.contentTintColor = color
    button.setButtonType(.momentaryChange)
    button.focusRingType = .none
    button.translatesAutoresizingMaskIntoConstraints = true
    return button
}

@MainActor
func athenalSymbolButton(
    symbol: String,
    accessibilityLabel: String,
    target: AnyObject?,
    action: Selector,
) -> NSButton {
    let image = NSImage(
        systemSymbolName: symbol,
        accessibilityDescription: accessibilityLabel,
    ) ?? NSImage()
    let button = NSButton(image: image, target: target, action: action)
    button.isBordered = false
    button.imagePosition = .imageOnly
    button.contentTintColor = AthenalColor.textSecondary
    button.focusRingType = .none
    button.toolTip = accessibilityLabel
    button.setAccessibilityLabel(accessibilityLabel)
    button.translatesAutoresizingMaskIntoConstraints = true
    return button
}

extension NSEvent {
    var isCommandOnlyModifier: Bool {
        modifierFlags.intersection([.command, .option, .control, .shift]) == [.command]
    }
}
