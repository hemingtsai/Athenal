import AppKit
import AthenalCore

@MainActor
final class RunnerAccentSwatchButton: NSButton {
    let accent: AthenalRunnerAccent?
    var isChosen = false {
        didSet {
            needsDisplay = true
            setAccessibilityValue(isChosen ? L10n.tr("Selected") : nil)
        }
    }

    init(accent: AthenalRunnerAccent?, target: AnyObject?, action: Selector?) {
        self.accent = accent
        super.init(frame: .zero)
        isBordered = false
        title = ""
        focusRingType = .none
        self.target = target
        self.action = action
        let name = Self.name(for: accent)
        toolTip = name
        setAccessibilityLabel(name)
        setAccessibilityRole(.radioButton)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let dotRect = bounds.insetBy(dx: 4, dy: 4)
        let dot = NSBezierPath(ovalIn: dotRect)
        if let accent {
            AthenalAccentPalette.color(for: accent)?.setFill()
            dot.fill()
        } else {
            AthenalColor.surfaceMuted.setFill()
            dot.fill()
            AthenalColor.hairline.setStroke()
            dot.lineWidth = 1
            dot.stroke()
            let slash = NSBezierPath()
            slash.lineWidth = 1.2
            slash.move(to: NSPoint(x: dotRect.minX + 4, y: dotRect.maxY - 4))
            slash.line(to: NSPoint(x: dotRect.maxX - 4, y: dotRect.minY + 4))
            AthenalColor.muted.setStroke()
            slash.stroke()
        }
        if isChosen {
            let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 1.5, dy: 1.5))
            ring.lineWidth = 1.5
            AthenalColor.text.setStroke()
            ring.stroke()
        }
    }

    private static func name(for accent: AthenalRunnerAccent?) -> String {
        guard let accent else { return L10n.tr("No accent color") }
        switch accent {
        case .red: return L10n.tr("Red")
        case .orange: return L10n.tr("Orange")
        case .amber: return L10n.tr("Amber")
        case .green: return L10n.tr("Green")
        case .teal: return L10n.tr("Teal")
        case .blue: return L10n.tr("Blue")
        case .purple: return L10n.tr("Purple")
        case .pink: return L10n.tr("Pink")
        }
    }
}

@MainActor
final class RunnerAccentPickerView: NSView {
    var onSelect: ((AthenalRunnerAccent?) -> Void)?
    private let buttons: [RunnerAccentSwatchButton]

    override init(frame frameRect: NSRect) {
        let choices: [AthenalRunnerAccent?] = [nil] + AthenalRunnerAccent.allCases.map(Optional.some)
        buttons = choices.map { accent in
            RunnerAccentSwatchButton(accent: accent, target: nil, action: nil)
        }
        super.init(frame: frameRect)
        for button in buttons {
            button.target = self
            button.action = #selector(swatchPressed(_:))
            addSubview(button)
        }
        setAccessibilityRole(.radioGroup)
        setAccessibilityLabel(L10n.tr("Runner color"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setSelected(_ accent: AthenalRunnerAccent?) {
        for button in buttons {
            button.isChosen = button.accent == accent
        }
    }

    @objc private func swatchPressed(_ sender: RunnerAccentSwatchButton) {
        onSelect?(sender.accent)
    }

    override func layout() {
        super.layout()
        let size: CGFloat = 26
        var x: CGFloat = 0
        for button in buttons {
            button.frame = NSRect(x: x, y: 1, width: size, height: size)
            x += size + 6
        }
    }
}

@MainActor
final class RunnersSettingsView: FlippedView, NSTextFieldDelegate {
    var onApply: (([AthenalRunner]) -> [AthenalRunner])?

    private var runners: [AthenalRunner] = [AthenalRunner.local()]
    private var selectedRunnerID: UUID?
    private var isUpdatingUI = false

    private let titleLabel = PassthroughLabel(
        text: L10n.tr("Runners"),
        font: AthenalFont.serif(size: 22, weight: .semibold),
        color: AthenalColor.text,
    )
    private let subtitleLabel = PassthroughLabel(
        text: L10n.tr("Where new sessions run. Remote runners use SSH and tmux."),
        font: AthenalFont.serif(size: 12),
        color: AthenalColor.textSecondary,
    )
    private let runnerLabel = PassthroughLabel(
        text: L10n.tr("Runner"),
        font: AthenalFont.serif(size: 12),
        color: AthenalColor.textSecondary,
    )
    private let runnerPopup = AthenalPopUpButton(frame: .zero, pullsDown: false)
    private let addButton: NSButton
    private let removeButton: NSButton
    private let nameLabel = PassthroughLabel(
        text: L10n.tr("Name"),
        font: AthenalFont.serif(size: 12),
        color: AthenalColor.textSecondary,
    )
    private let targetLabel = PassthroughLabel(
        text: L10n.tr("SSH target"),
        font: AthenalFont.serif(size: 12),
        color: AthenalColor.textSecondary,
    )
    private let colorLabel = PassthroughLabel(
        text: L10n.tr("Color"),
        font: AthenalFont.serif(size: 12),
        color: AthenalColor.textSecondary,
    )
    private let colorPicker = RunnerAccentPickerView(frame: .zero)
    private let noteLabel = PassthroughLabel(
        text: "",
        font: AthenalFont.serif(size: 12),
        color: AthenalColor.textSecondary,
    )
    private let messageLabel = PassthroughLabel(
        text: "",
        font: AthenalFont.serif(size: 12),
        color: AthenalColor.muted,
    )
    private let nameField = AthenalLineTextField(frame: .zero)
    private let targetField = AthenalLineTextField(frame: .zero)

    private let defaultMessage = L10n.tr("Changes save automatically. Existing sessions keep their runner; accent color changes apply immediately.")

    override init(frame frameRect: NSRect) {
        addButton = athenalTextButton(
            title: "+",
            font: AthenalFont.mono(size: 16, weight: .medium),
            color: AthenalColor.textSecondary,
            target: nil,
            action: #selector(RunnersSettingsView.addRunner),
        )
        removeButton = athenalTextButton(
            title: "−",
            font: AthenalFont.mono(size: 16, weight: .medium),
            color: AthenalColor.textSecondary,
            target: nil,
            action: #selector(RunnersSettingsView.removeRunner),
        )
        super.init(frame: frameRect)

        addButton.target = self
        removeButton.target = self
        addButton.toolTip = L10n.tr("Add remote runner")
        removeButton.toolTip = L10n.tr("Remove runner")
        addButton.setAccessibilityLabel(L10n.tr("Add remote runner"))
        removeButton.setAccessibilityLabel(L10n.tr("Remove runner"))

        runnerPopup.target = self
        runnerPopup.action = #selector(runnerSelectionChanged(_:))
        runnerPopup.setAccessibilityLabel(L10n.tr("Runner"))

        nameField.font = AthenalFont.serif(size: 13)
        nameField.placeholderString = L10n.tr("Runner name")
        targetField.font = AthenalFont.mono(size: 12)
        targetField.placeholderString = "user@host"
        nameField.delegate = self
        targetField.delegate = self
        nameField.setAccessibilityLabel(L10n.tr("Runner name"))
        targetField.setAccessibilityLabel(L10n.tr("SSH target"))
        colorPicker.onSelect = { [weak self] accent in
            self?.selectAccent(accent)
        }

        addSubview(titleLabel)
        addSubview(subtitleLabel)
        addSubview(runnerLabel)
        addSubview(runnerPopup)
        addSubview(addButton)
        addSubview(removeButton)
        addSubview(nameLabel)
        addSubview(targetLabel)
        addSubview(colorLabel)
        addSubview(colorPicker)
        addSubview(nameField)
        addSubview(targetField)
        addSubview(noteLabel)
        addSubview(messageLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func reload(runners: [AthenalRunner]) {
        self.runners = AthenalRunner.normalized(runners)
        if selectedRunnerID == nil || !self.runners.contains(where: { $0.id == selectedRunnerID }) {
            selectedRunnerID = self.runners.first?.id
        }
        refreshPopupItems(selecting: selectedRunnerID)
        loadFieldsForSelected()
        setMessage(defaultMessage, isError: false)
        needsLayout = true
    }

    func commitPendingEdits() {
        _ = commitCurrentFields()
    }

    // MARK: - Layout

    override func layout() {
        super.layout()
        let pageInset = SettingsLayout.pageInset
        titleLabel.frame = NSRect(x: pageInset, y: 28, width: bounds.width - 56, height: 30)
        subtitleLabel.frame = NSRect(x: pageInset, y: 64, width: bounds.width - 56, height: 16)

        runnerLabel.frame = SettingsLayout.labelFrame(top: SettingsLayout.selectorRowTop)
        let selectorFrames = SettingsLayout.selectorFrames(pageWidth: bounds.width)
        runnerPopup.frame = selectorFrames.popup
        addButton.frame = selectorFrames.add
        removeButton.frame = selectorFrames.remove

        let fieldWidth = SettingsLayout.fieldWidth(pageWidth: bounds.width)
        nameLabel.frame = SettingsLayout.labelFrame(top: 148)
        nameField.frame = SettingsLayout.fieldFrame(top: 148, width: fieldWidth)
        targetLabel.frame = SettingsLayout.labelFrame(top: 192)
        targetField.frame = SettingsLayout.fieldFrame(top: 192, width: fieldWidth)
        colorLabel.frame = SettingsLayout.labelFrame(top: 236)
        colorPicker.frame = NSRect(x: SettingsLayout.controlX, y: 236, width: 300, height: 28)

        noteLabel.frame = NSRect(x: pageInset, y: 280, width: bounds.width - 56, height: 16)
        messageLabel.frame = NSRect(x: pageInset, y: 316, width: bounds.width - 56, height: 16)
    }

    // MARK: - Selection

    private func refreshPopupItems(selecting id: UUID?) {
        isUpdatingUI = true
        runnerPopup.removeAllItems()
        for runner in runners {
            let title: String
            if runner.isLocal {
                title = L10n.tr("Local")
            } else if let target = runner.resolvedSSHTarget, !target.isEmpty {
                title = "\(runner.name) — \(target)"
            } else {
                title = L10n.fmt("%@ (incomplete)", runner.name)
            }
            runnerPopup.addItem(withTitle: title)
            runnerPopup.lastItem?.representedObject = runner.id.uuidString
        }
        if let id {
            selectPopupItem(id)
        }
        isUpdatingUI = false
    }

    private func selectPopupItem(_ id: UUID) {
        for (index, item) in runnerPopup.itemArray.enumerated()
        where (item.representedObject as? String) == id.uuidString {
            runnerPopup.selectItem(at: index)
            return
        }
    }

    private var selectedRunner: AthenalRunner? {
        guard let id = selectedRunnerID else { return nil }
        return runners.first { $0.id == id }
    }

    private func loadFieldsForSelected() {
        isUpdatingUI = true
        guard let runner = selectedRunner else {
            nameField.stringValue = ""
            targetField.stringValue = ""
            colorPicker.setSelected(nil)
            nameField.isEnabled = false
            targetField.isEnabled = false
            removeButton.isEnabled = false
            isUpdatingUI = false
            return
        }
        let isLocal = runner.isLocal
        nameField.stringValue = isLocal ? L10n.tr("Local") : runner.name
        targetField.stringValue = runner.sshTarget ?? ""
        nameField.isEnabled = !isLocal
        targetField.isEnabled = !isLocal
        colorPicker.setSelected(runner.accent)
        targetField.placeholderString = isLocal ? L10n.tr("Not applicable") : "user@host"
        removeButton.isEnabled = !isLocal
        noteLabel.stringValue = isLocal
            ? L10n.tr("Built-in local shell. It cannot be removed.")
            : L10n.tr("Athenal uses /usr/bin/ssh and one tmux session per pane. Authentication stays in your SSH configuration.")
        isUpdatingUI = false
    }

    private func selectAccent(_ accent: AthenalRunnerAccent?) {
        guard let selectedRunnerID else { return }
        guard commitCurrentFields() else {
            loadFieldsForSelected()
            return
        }
        guard let index = runners.firstIndex(where: { $0.id == selectedRunnerID }) else { return }
        guard runners[index].accent != accent else {
            colorPicker.setSelected(accent)
            return
        }
        runners[index].accent = accent
        let applied = onApply?(runners) ?? runners
        runners = AthenalRunner.normalized(applied)
        refreshPopupItems(selecting: selectedRunnerID)
        loadFieldsForSelected()
        setMessage(defaultMessage, isError: false)
        needsLayout = true
    }

    @objc private func runnerSelectionChanged(_ sender: NSPopUpButton) {
        guard !isUpdatingUI, let raw = sender.selectedItem?.representedObject as? String,
              let id = UUID(uuidString: raw)
        else { return }
        let oldSelection = selectedRunnerID
        guard commitCurrentFields() else {
            isUpdatingUI = true
            if let oldSelection { selectPopupItem(oldSelection) }
            isUpdatingUI = false
            return
        }
        selectedRunnerID = id
        refreshPopupItems(selecting: id)
        loadFieldsForSelected()
        setMessage(defaultMessage, isError: false)
    }

    // MARK: - Editing

    func controlTextDidEndEditing(_ notification: Notification) {
        guard !isUpdatingUI else { return }
        _ = commitCurrentFields()
    }

    private func commitCurrentFields() -> Bool {
        guard let id = selectedRunnerID,
              let index = runners.firstIndex(where: { $0.id == id })
        else { return true }
        let current = runners[index]
        guard !current.isLocal else { return true }

        let name = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            setMessage(L10n.tr("Runner name cannot be empty."), isError: true)
            return false
        }
        let target = targetField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else {
            setMessage(L10n.tr("Enter an SSH target, for example user@host."), isError: true)
            return false
        }
        guard target.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else {
            setMessage(L10n.tr("SSH target cannot contain spaces."), isError: true)
            return false
        }

        var updated = current
        updated.name = name
        updated.sshTarget = target
        guard updated != current else {
            setMessage(defaultMessage, isError: false)
            return true
        }

        runners[index] = updated
        let applied = onApply?(runners) ?? runners
        runners = AthenalRunner.normalized(applied)
        if !runners.contains(where: { $0.id == id }) {
            selectedRunnerID = runners.first?.id
        }
        refreshPopupItems(selecting: selectedRunnerID)
        loadFieldsForSelected()
        setMessage(defaultMessage, isError: false)
        needsLayout = true
        return true
    }

    // MARK: - Add and remove

    @objc private func addRunner() {
        guard commitCurrentFields() else { return }
        var ordinal = runners.count
        var name = L10n.fmt("Remote %d", max(1, ordinal))
        while runners.contains(where: { $0.name == name }) {
            ordinal += 1
            name = L10n.fmt("Remote %d", max(1, ordinal))
        }
        let runner = AthenalRunner(name: name, kind: .remote, sshTarget: "")
        runners.append(runner)
        runners = AthenalRunner.normalized(onApply?(runners) ?? runners)
        selectedRunnerID = runners.first(where: { $0.id == runner.id })?.id ?? runner.id
        refreshPopupItems(selecting: selectedRunnerID)
        loadFieldsForSelected()
        setMessage(L10n.tr("Enter an SSH target for this runner."), isError: false)
        needsLayout = true
        window?.makeFirstResponder(targetField)
    }

    @objc private func removeRunner() {
        guard let id = selectedRunnerID,
              let index = runners.firstIndex(where: { $0.id == id }),
              !runners[index].isLocal
        else {
            setMessage(L10n.tr("The local runner cannot be removed."), isError: true)
            return
        }
        runners.remove(at: index)
        runners = AthenalRunner.normalized(onApply?(runners) ?? runners)
        selectedRunnerID = runners[firstSafe: min(index, max(0, runners.count - 1))]?.id ?? runners.first?.id
        refreshPopupItems(selecting: selectedRunnerID)
        loadFieldsForSelected()
        setMessage(defaultMessage, isError: false)
        needsLayout = true
    }

    private func setMessage(_ message: String, isError: Bool) {
        messageLabel.stringValue = message
        messageLabel.textColor = isError ? AthenalColor.danger : AthenalColor.muted
    }
}

private extension Array {
    subscript(firstSafe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
