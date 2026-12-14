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

final class FlippedView: NSView {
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
