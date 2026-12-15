import AppKit
import AthenalCore

@MainActor
final class KeybindingRowView: NSView {
    let commandID: AthenalCommandID
    let title: String
    var comboText: String {
        didSet {
            if oldValue != comboText {
                needsDisplay = true
                setAccessibilityLabel(accessibilityText)
            }
        }
    }
    var isRecording: Bool {
        didSet {
            if oldValue != isRecording {
                needsDisplay = true
                setAccessibilityLabel(accessibilityText)
            }
        }
    }
    var onActivate: (() -> Void)?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var canBecomeKeyView: Bool { true }

    init(commandID: AthenalCommandID, title: String, comboText: String) {
        self.commandID = commandID
        self.title = title
        self.comboText = comboText
        isRecording = false
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(accessibilityText)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private var accessibilityText: String {
        isRecording ? L10n.fmt("%@: recording", title) : L10n.fmt("%@: %@", title, comboText)
    }

    override func draw(_ dirtyRect: NSRect) {
        if isRecording {
            AthenalColor.selected.setFill()
            bounds.fill()
            AthenalColor.text.setFill()
            NSRect(x: 0, y: 0, width: 2, height: bounds.height).fill()
        }

        let titleAttributes: [NSAttributedString.Key: Any] = [
            .font: AthenalFont.serif(size: 13),
            .foregroundColor: AthenalColor.text,
        ]
        let comboAttributes: [NSAttributedString.Key: Any] = [
            .font: AthenalFont.mono(size: 11),
            .foregroundColor: isRecording ? AthenalColor.text : AthenalColor.textSecondary,
        ]
        let comboWidth = min(
            ceil((comboText as NSString).size(withAttributes: comboAttributes).width),
            bounds.width * 0.55,
        )
        let comboRect = NSRect(
            x: bounds.width - 10 - comboWidth,
            y: (bounds.height - 16) / 2,
            width: comboWidth,
            height: 16,
        )
        let comboParagraph = NSMutableParagraphStyle()
        comboParagraph.alignment = .right
        comboParagraph.lineBreakMode = .byTruncatingTail
        var rightAligned = comboAttributes
        rightAligned[.paragraphStyle] = comboParagraph
        (comboText as NSString).draw(in: comboRect, withAttributes: rightAligned)

        let titleParagraph = NSMutableParagraphStyle()
        titleParagraph.lineBreakMode = .byTruncatingTail
        var titleAttrs = titleAttributes
        titleAttrs[.paragraphStyle] = titleParagraph
        let titleRect = NSRect(
            x: 12,
            y: (bounds.height - 17) / 2,
            width: max(0, comboRect.minX - 12 - 12),
            height: 17,
        )
        (title as NSString).draw(in: titleRect, withAttributes: titleAttrs)

        if window?.firstResponder === self {
            AthenalColor.text.setStroke()
            let focus = NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5))
            focus.lineWidth = 1
            focus.stroke()
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        onActivate?()
    }

    override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers == " " || event.keyCode == 36 || event.keyCode == 76 {
            onActivate?()
        } else {
            super.keyDown(with: event)
        }
    }

    override func accessibilityPerformPress() -> Bool {
        onActivate?()
        return true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

@MainActor
final class KeybindingsSettingsView: FlippedView {
    var onApply: (([String: AthenalKeyCombo]) -> [String: AthenalKeyCombo])?

    private var bindings: [String: AthenalKeyCombo] = [:]
    private var rowViews: [AthenalCommandID: KeybindingRowView] = [:]
    private var recordingCommandID: AthenalCommandID?
    private var keyMonitor: Any?

    private let titleLabel = PassthroughLabel(
        text: L10n.tr("Keybindings"),
        font: AthenalFont.serif(size: 22, weight: .semibold),
        color: AthenalColor.text,
    )
    private let subtitleLabel = PassthroughLabel(
        text: L10n.tr("Click a command to record. Escape cancels; Delete clears."),
        font: AthenalFont.serif(size: 12),
        color: AthenalColor.textSecondary,
    )
    private let topHairline = HairlineView()
    private let rowsScrollView = NSScrollView()
    private let rowsDocumentView = FlippedView()
    private let messageLabel = PassthroughLabel(
        text: "",
        font: AthenalFont.serif(size: 12),
        color: AthenalColor.muted,
    )
    private let restoreDefaultsButton = athenalTextButton(
        title: L10n.tr("Restore Defaults"),
        font: AthenalFont.serif(size: 12, weight: .medium),
        color: AthenalColor.textSecondary,
        target: nil,
        action: #selector(KeybindingsSettingsView.restoreDefaults),
    )

    private let defaultMessage = L10n.tr("Changes save automatically. Shortcuts use ⌘, ⌥, or ⌃.")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        restoreDefaultsButton.target = self
        rowsScrollView.drawsBackground = false
        rowsScrollView.borderType = .noBorder
        rowsScrollView.hasVerticalScroller = true
        rowsScrollView.autohidesScrollers = true
        rowsScrollView.scrollerStyle = .overlay
        rowsScrollView.documentView = rowsDocumentView
        for definition in AthenalCommands.all {
            let row = KeybindingRowView(
                commandID: definition.id,
                title: definition.title,
                comboText: AthenalCommands.binding(
                    for: definition.id,
                    in: AthenalSettings(),
                ).display,
            )
            row.onActivate = { [weak self] in self?.startRecording(definition.id) }
            rowViews[definition.id] = row
            rowsDocumentView.addSubview(row)
        }
        addSubview(titleLabel)
        addSubview(subtitleLabel)
        addSubview(topHairline)
        addSubview(rowsScrollView)
        addSubview(messageLabel)
        addSubview(restoreDefaultsButton)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func reload(settings: AthenalSettings) {
        cancelRecording(message: nil)
        bindings = settings.keybindings
        refreshRows()
        setMessage(defaultMessage, isError: false)
        needsLayout = true
    }

    func cancelRecording() {
        cancelRecording(message: defaultMessage)
    }

    private func cancelRecording(message: String?) {
        removeKeyMonitor()
        recordingCommandID = nil
        refreshRows()
        if let message {
            setMessage(message, isError: false)
        }
    }

    private func refreshRows() {
        let settings = AthenalSettings(keybindings: bindings)
        for definition in AthenalCommands.all {
            guard let row = rowViews[definition.id] else { continue }
            row.isRecording = definition.id == recordingCommandID
            row.comboText = row.isRecording
                ? L10n.tr("Press a shortcut…")
                : AthenalCommands.binding(for: definition.id, in: settings).display
        }
    }

    private func startRecording(_ commandID: AthenalCommandID) {
        if recordingCommandID == commandID { return }
        removeKeyMonitor()
        recordingCommandID = commandID
        refreshRows()
        installKeyMonitor()
        if let row = rowViews[commandID] {
            window?.makeFirstResponder(row)
            row.scrollToVisible(row.bounds)
        }
        setMessage(L10n.fmt("Press a shortcut for %@.", AthenalCommands.definition(for: commandID).title), isError: false)
    }

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            let consumed = MainActor.assumeIsolated {
                self?.handleRecordingKeyDown(event) ?? false
            }
            return consumed ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    private func handleRecordingKeyDown(_ event: NSEvent) -> Bool {
        guard let window, event.window === window else {
            cancelRecording(message: defaultMessage)
            return false
        }
        guard let commandID = recordingCommandID else { return false }

        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if event.keyCode == 53, flags.isEmpty {
            cancelRecording(message: defaultMessage)
            return true
        }
        if (event.keyCode == 51 || event.keyCode == 117), flags.isEmpty {
            updateBinding(.unbound, for: commandID)
            finishRecording()
            return true
        }

        guard let key = normalizedKey(from: event) else {
            setMessage(L10n.tr("That key can't be used for a shortcut."), isError: true)
            return true
        }
        guard flags.contains(.command) || flags.contains(.option) || flags.contains(.control) else {
            setMessage(L10n.tr("Include Command, Option, or Control in the shortcut."), isError: true)
            return true
        }

        var modifiers: Set<AthenalModifier> = []
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.command) { modifiers.insert(.command) }
        let combo = AthenalKeyCombo(key: key, modifiers: modifiers)

        let currentSettings = AthenalSettings(keybindings: bindings)
        if let conflict = AthenalCommands.command(for: combo, in: currentSettings, excluding: commandID) {
            setMessage(L10n.fmt("Shortcut already used by %@.", AthenalCommands.definition(for: conflict).title), isError: true)
            return true
        }
        updateBinding(combo, for: commandID)
        finishRecording()
        return true
    }

    private func updateBinding(_ combo: AthenalKeyCombo, for commandID: AthenalCommandID) {
        let definition = AthenalCommands.definition(for: commandID)
        if combo == definition.defaultCombo {
            bindings.removeValue(forKey: commandID.rawValue)
        } else {
            bindings[commandID.rawValue] = combo
        }
        bindings = onApply?(bindings) ?? bindings
    }

    private func finishRecording() {
        removeKeyMonitor()
        recordingCommandID = nil
        refreshRows()
        setMessage(defaultMessage, isError: false)
    }

    private func normalizedKey(from event: NSEvent) -> String? {
        switch event.keyCode {
        case 123: return "left"
        case 124: return "right"
        case 125: return "down"
        case 126: return "up"
        case 36, 76: return "return"
        case 48: return "tab"
        case 49: return "space"
        case 115: return "home"
        case 119: return "end"
        case 116: return "pageUp"
        case 121: return "pageDown"
        case 117: return "forwardDelete"
        case 51: return "delete"
        case 53: return "escape"
        default:
            guard let characters = event.charactersIgnoringModifiers,
                  characters.count == 1,
                  let character = characters.first
            else { return nil }
            return String(character).lowercased()
        }
    }

    @objc private func restoreDefaults() {
        cancelRecording(message: nil)
        if bindings.isEmpty {
            setMessage(L10n.tr("Already using the default shortcuts."), isError: false)
            return
        }
        bindings = onApply?([:]) ?? [:]
        refreshRows()
        setMessage(defaultMessage, isError: false)
    }

    private func setMessage(_ text: String, isError: Bool) {
        messageLabel.stringValue = text
        messageLabel.textColor = isError ? AthenalColor.danger : AthenalColor.muted
    }

    override func layout() {
        super.layout()
        titleLabel.frame = NSRect(x: 28, y: 28, width: bounds.width - 56, height: 30)
        subtitleLabel.frame = NSRect(x: 28, y: 64, width: bounds.width - 56, height: 16)
        let buttonSize = restoreDefaultsButton.intrinsicContentSize
        restoreDefaultsButton.frame = NSRect(
            x: bounds.width - 28 - max(110, buttonSize.width),
            y: 31,
            width: max(110, buttonSize.width),
            height: max(22, buttonSize.height),
        )
        topHairline.frame = NSRect(x: 28, y: 94, width: bounds.width - 56, height: 1)
        rowsScrollView.frame = NSRect(
            x: 0,
            y: 100,
            width: bounds.width,
            height: max(0, 432),
        )
        let documentWidth = max(0, rowsScrollView.contentSize.width)
        let documentHeight = max(
            CGFloat(AthenalCommands.all.count) * 25 + 8,
            rowsScrollView.contentSize.height,
        )
        rowsDocumentView.frame = NSRect(x: 0, y: 0, width: documentWidth, height: documentHeight)
        for (index, definition) in AthenalCommands.all.enumerated() {
            rowViews[definition.id]?.frame = NSRect(
                x: 20,
                y: 4 + CGFloat(index) * 25,
                width: max(0, documentWidth - 40),
                height: 25,
            )
        }
        messageLabel.frame = NSRect(x: 28, y: 540, width: bounds.width - 56, height: 16)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
        needsLayout = true
    }
}
