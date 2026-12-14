import AppKit
import AthenalCore

@MainActor
final class RunnersSettingsView: FlippedView, NSTextFieldDelegate {
    var onApply: (([AthenalRunner]) -> [AthenalRunner])?

    private var runners: [AthenalRunner] = [AthenalRunner.local()]
    private var selectedRunnerID: UUID?
    private var isUpdatingUI = false

    private let titleLabel = PassthroughLabel(
        text: "Runners",
        font: AthenalFont.serif(size: 22, weight: .semibold),
        color: AthenalColor.text,
    )
    private let subtitleLabel = PassthroughLabel(
        text: "Where new sessions run. Remote runners use SSH and tmux.",
        font: AthenalFont.serif(size: 12),
        color: AthenalColor.textSecondary,
    )
    private let runnerLabel = PassthroughLabel(
        text: "Runner",
        font: AthenalFont.serif(size: 12),
        color: AthenalColor.textSecondary,
    )
    private let runnerPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let addButton: NSButton
    private let removeButton: NSButton
    private let nameLabel = PassthroughLabel(
        text: "Name",
        font: AthenalFont.serif(size: 12),
        color: AthenalColor.textSecondary,
    )
    private let targetLabel = PassthroughLabel(
        text: "SSH target",
        font: AthenalFont.serif(size: 12),
        color: AthenalColor.textSecondary,
    )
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

    private let defaultMessage = "Changes save automatically. Existing sessions keep the runner they started with."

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
        addButton.toolTip = "Add remote runner"
        removeButton.toolTip = "Remove runner"
        addButton.setAccessibilityLabel("Add remote runner")
        removeButton.setAccessibilityLabel("Remove runner")

        runnerPopup.target = self
        runnerPopup.action = #selector(runnerSelectionChanged(_:))
        runnerPopup.font = AthenalFont.serif(size: 12)
        runnerPopup.setAccessibilityLabel("Runner")

        nameField.font = AthenalFont.serif(size: 13)
        nameField.placeholderString = "Runner name"
        targetField.font = AthenalFont.mono(size: 12)
        targetField.placeholderString = "user@host"
        nameField.delegate = self
        targetField.delegate = self
        nameField.setAccessibilityLabel("Runner name")
        targetField.setAccessibilityLabel("SSH target")

        addSubview(titleLabel)
        addSubview(subtitleLabel)
        addSubview(runnerLabel)
        addSubview(runnerPopup)
        addSubview(addButton)
        addSubview(removeButton)
        addSubview(nameLabel)
        addSubview(targetLabel)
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
        titleLabel.frame = NSRect(x: 28, y: 28, width: bounds.width - 56, height: 30)
        subtitleLabel.frame = NSRect(x: 28, y: 64, width: bounds.width - 56, height: 16)
        runnerLabel.frame = NSRect(x: 28, y: 109, width: 112, height: 16)
        runnerPopup.frame = NSRect(x: 148, y: 100, width: 260, height: 26)
        addButton.frame = NSRect(x: 416, y: 100, width: 26, height: 26)
        removeButton.frame = NSRect(x: 446, y: 100, width: 26, height: 26)

        let fieldX: CGFloat = 148
        let fieldWidth = max(80, bounds.width - fieldX - 28)
        nameLabel.frame = NSRect(x: 28, y: 152, width: 112, height: 16)
        nameField.frame = NSRect(x: fieldX, y: 148, width: fieldWidth, height: 24)
        targetLabel.frame = NSRect(x: 28, y: 196, width: 112, height: 16)
        targetField.frame = NSRect(x: fieldX, y: 192, width: fieldWidth, height: 24)

        noteLabel.frame = NSRect(x: 28, y: 240, width: bounds.width - 56, height: 16)
        messageLabel.frame = NSRect(x: 28, y: 276, width: bounds.width - 56, height: 16)
    }

    // MARK: - Selection

    private func refreshPopupItems(selecting id: UUID?) {
        isUpdatingUI = true
        runnerPopup.removeAllItems()
        for runner in runners {
            let title: String
            if runner.isLocal {
                title = "Local"
            } else if let target = runner.resolvedSSHTarget, !target.isEmpty {
                title = "\(runner.name) — \(target)"
            } else {
                title = "\(runner.name) (incomplete)"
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
            nameField.isEnabled = false
            targetField.isEnabled = false
            removeButton.isEnabled = false
            isUpdatingUI = false
            return
        }
        nameField.stringValue = runner.name
        targetField.stringValue = runner.sshTarget ?? ""
        let isLocal = runner.isLocal
        nameField.isEnabled = !isLocal
        targetField.isEnabled = !isLocal
        targetField.placeholderString = isLocal ? "Not applicable" : "user@host"
        removeButton.isEnabled = !isLocal
        noteLabel.stringValue = isLocal
            ? "Built-in local shell. It cannot be removed."
            : "Athenal uses /usr/bin/ssh and one tmux session per pane. Authentication stays in your SSH configuration."
        isUpdatingUI = false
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
            setMessage("Runner name cannot be empty.", isError: true)
            return false
        }
        let target = targetField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else {
            setMessage("Enter an SSH target, for example user@host.", isError: true)
            return false
        }
        guard target.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else {
            setMessage("SSH target cannot contain spaces.", isError: true)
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
        var name = "Remote \(max(1, ordinal))"
        while runners.contains(where: { $0.name == name }) {
            ordinal += 1
            name = "Remote \(max(1, ordinal))"
        }
        let runner = AthenalRunner(name: name, kind: .remote, sshTarget: "")
        runners.append(runner)
        runners = AthenalRunner.normalized(onApply?(runners) ?? runners)
        selectedRunnerID = runners.first(where: { $0.id == runner.id })?.id ?? runner.id
        refreshPopupItems(selecting: selectedRunnerID)
        loadFieldsForSelected()
        setMessage("Enter an SSH target for this runner.", isError: false)
        needsLayout = true
        window?.makeFirstResponder(targetField)
    }

    @objc private func removeRunner() {
        guard let id = selectedRunnerID,
              let index = runners.firstIndex(where: { $0.id == id }),
              !runners[index].isLocal
        else {
            setMessage("The local runner cannot be removed.", isError: true)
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
