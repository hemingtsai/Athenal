import AppKit
import AthenalCore

@MainActor
final class ProfilesSettingsView: FlippedView, NSTextFieldDelegate, NSTextViewDelegate {
    var onApply: (([AthenalProfile]) -> [AthenalProfile])?

    private var profiles: [AthenalProfile] = []
    private var selectedProfileID: UUID?
    private var isUpdatingUI = false

    private let titleLabel = PassthroughLabel(
        text: L10n.tr("Profiles"),
        font: AthenalFont.serif(size: 22, weight: .semibold),
        color: AthenalColor.text,
    )
    private let subtitleLabel = PassthroughLabel(
        text: L10n.tr("Local launch configurations. Splits inherit the focused pane's profile."),
        font: AthenalFont.serif(size: 12),
        color: AthenalColor.textSecondary,
    )
    private let profileLabel = PassthroughLabel(
        text: L10n.tr("Profile"),
        font: AthenalFont.serif(size: 12),
        color: AthenalColor.textSecondary,
    )
    private let profilePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let addButton: NSButton
    private let removeButton: NSButton

    private let nameLabel = PassthroughLabel(
        text: L10n.tr("Name"),
        font: AthenalFont.serif(size: 12),
        color: AthenalColor.textSecondary,
    )
    private let shellLabel = PassthroughLabel(
        text: L10n.tr("Shell"),
        font: AthenalFont.serif(size: 12),
        color: AthenalColor.textSecondary,
    )
    private let argumentsLabel = PassthroughLabel(
        text: L10n.tr("Arguments"),
        font: AthenalFont.serif(size: 12),
        color: AthenalColor.textSecondary,
    )
    private let workingDirectoryLabel = PassthroughLabel(
        text: L10n.tr("Working directory"),
        font: AthenalFont.serif(size: 12),
        color: AthenalColor.textSecondary,
    )
    private let environmentLabel = PassthroughLabel(
        text: L10n.tr("Environment"),
        font: AthenalFont.serif(size: 12),
        color: AthenalColor.textSecondary,
    )
    private let startupLabel = PassthroughLabel(
        text: L10n.tr("Startup command"),
        font: AthenalFont.serif(size: 12),
        color: AthenalColor.textSecondary,
    )
    private let messageLabel = PassthroughLabel(
        text: "",
        font: AthenalFont.serif(size: 12),
        color: AthenalColor.muted,
    )

    private let nameField = AthenalLineTextField(frame: .zero)
    private let shellField = AthenalLineTextField(frame: .zero)
    private let argumentsField = AthenalLineTextField(frame: .zero)
    private let workingDirectoryField = AthenalLineTextField(frame: .zero)
    private let startupField = AthenalLineTextField(frame: .zero)
    private let defaultCheckbox = AthenalCheckbox(title: L10n.tr("Default profile"), isOn: false)
    private let environmentScrollView = NSScrollView()
    private let environmentTextView = NSTextView()

    private let defaultMessage = L10n.tr("Changes save automatically. Only new local sessions use profiles.")

    override init(frame frameRect: NSRect) {
        addButton = athenalTextButton(
            title: "+",
            font: AthenalFont.mono(size: 16, weight: .medium),
            color: AthenalColor.textSecondary,
            target: nil,
            action: #selector(ProfilesSettingsView.addProfile),
        )
        removeButton = athenalTextButton(
            title: "−",
            font: AthenalFont.mono(size: 16, weight: .medium),
            color: AthenalColor.textSecondary,
            target: nil,
            action: #selector(ProfilesSettingsView.removeProfile),
        )
        super.init(frame: frameRect)

        addButton.target = self
        removeButton.target = self
        addButton.toolTip = L10n.tr("Add profile")
        removeButton.toolTip = L10n.tr("Remove profile")
        addButton.setAccessibilityLabel(L10n.tr("Add profile"))
        removeButton.setAccessibilityLabel(L10n.tr("Remove profile"))

        profilePopup.target = self
        profilePopup.action = #selector(profileSelectionChanged(_:))
        profilePopup.font = AthenalFont.serif(size: 12)
        profilePopup.setAccessibilityLabel(L10n.tr("Profile"))

        nameField.font = AthenalFont.serif(size: 13)
        nameField.placeholderString = L10n.tr("Profile name")
        shellField.placeholderString = L10n.tr("Leave empty for the login shell")
        argumentsField.placeholderString = "-l"
        workingDirectoryField.placeholderString = L10n.tr("Leave empty for $HOME")
        startupField.placeholderString = L10n.tr("Optional command to run at start")

        for field in [nameField, shellField, argumentsField, workingDirectoryField, startupField] {
            field.delegate = self
        }
        nameField.setAccessibilityLabel(L10n.tr("Name"))
        shellField.setAccessibilityLabel(L10n.tr("Shell"))
        argumentsField.setAccessibilityLabel(L10n.tr("Arguments"))
        workingDirectoryField.setAccessibilityLabel(L10n.tr("Working directory"))
        startupField.setAccessibilityLabel(L10n.tr("Startup command"))

        environmentTextView.delegate = self
        environmentTextView.setAccessibilityLabel(L10n.tr("Environment"))
        environmentTextView.setAccessibilityHelp(
            L10n.tr("One KEY=VALUE per line. Lines starting with # are ignored."),
        )
        environmentTextView.isRichText = false
        environmentTextView.isEditable = true
        environmentTextView.isSelectable = true
        environmentTextView.allowsUndo = true
        environmentTextView.drawsBackground = true
        environmentTextView.backgroundColor = AthenalColor.surfaceMuted
        environmentTextView.textColor = AthenalColor.text
        environmentTextView.font = AthenalFont.mono(size: 12)
        environmentTextView.textContainerInset = NSSize(width: 6, height: 4)
        environmentTextView.isAutomaticQuoteSubstitutionEnabled = false
        environmentTextView.isAutomaticDashSubstitutionEnabled = false
        environmentTextView.isAutomaticSpellingCorrectionEnabled = false
        environmentTextView.isAutomaticTextReplacementEnabled = false
        environmentTextView.isVerticallyResizable = true
        environmentTextView.isHorizontallyResizable = false
        environmentTextView.autoresizingMask = [.width]
        environmentTextView.minSize = .zero
        environmentTextView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude,
        )
        environmentTextView.textContainer?.widthTracksTextView = true
        environmentTextView.textContainer?.containerSize = NSSize(
            width: 200,
            height: CGFloat.greatestFiniteMagnitude,
        )

        environmentScrollView.borderType = .lineBorder
        environmentScrollView.hasVerticalScroller = true
        environmentScrollView.autohidesScrollers = true
        environmentScrollView.drawsBackground = true
        environmentScrollView.backgroundColor = AthenalColor.surfaceMuted
        environmentScrollView.documentView = environmentTextView
        environmentScrollView.toolTip = L10n.tr("One KEY=VALUE per line. Lines starting with # are ignored.")

        defaultCheckbox.onChange = { [weak self] _ in
            self?.defaultCheckboxChanged()
        }

        for view in [
            titleLabel, subtitleLabel, profileLabel, profilePopup, addButton, removeButton,
            nameLabel, shellLabel, argumentsLabel, workingDirectoryLabel, environmentLabel,
            startupLabel, messageLabel, nameField, defaultCheckbox, shellField,
            argumentsField, workingDirectoryField, environmentScrollView, startupField,
        ] {
            addSubview(view)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func reload(profiles: [AthenalProfile]) {
        self.profiles = profiles.isEmpty ? [AthenalProfile.defaultLocal()] : profiles
        ensureOneDefault()
        if selectedProfileID == nil || !self.profiles.contains(where: { $0.id == selectedProfileID }) {
            selectedProfileID = self.profiles.first(where: \.isDefault)?.id ?? self.profiles.first?.id
        }
        refreshPopupItems(selecting: selectedProfileID)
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

        profileLabel.frame = NSRect(x: 28, y: 105, width: 112, height: 16)
        profilePopup.frame = NSRect(x: 148, y: 100, width: 220, height: 26)
        addButton.frame = NSRect(x: 376, y: 100, width: 26, height: 26)
        removeButton.frame = NSRect(x: 406, y: 100, width: 26, height: 26)

        let fieldX: CGFloat = 148
        let fieldWidth = max(80, bounds.width - fieldX - 28)

        place(label: nameLabel, field: nameField, top: 148, fieldX: fieldX, fieldWidth: fieldWidth)
        defaultCheckbox.frame = NSRect(x: fieldX, y: 184, width: 300, height: 22)
        place(label: shellLabel, field: shellField, top: 220, fieldX: fieldX, fieldWidth: fieldWidth)
        place(label: argumentsLabel, field: argumentsField, top: 256, fieldX: fieldX, fieldWidth: fieldWidth)
        place(
            label: workingDirectoryLabel,
            field: workingDirectoryField,
            top: 292,
            fieldX: fieldX,
            fieldWidth: fieldWidth,
        )

        environmentLabel.frame = NSRect(x: 28, y: 334, width: 112, height: 16)
        environmentScrollView.frame = NSRect(x: fieldX, y: 328, width: fieldWidth, height: 90)
        let contentSize = environmentScrollView.contentSize
        if contentSize.width > 0, contentSize.height > 0 {
            var textFrame = environmentTextView.frame
            textFrame.size.width = contentSize.width
            textFrame.size.height = max(textFrame.height, contentSize.height)
            if textFrame != environmentTextView.frame {
                environmentTextView.frame = textFrame
            }
        }

        place(label: startupLabel, field: startupField, top: 432, fieldX: fieldX, fieldWidth: fieldWidth)
        messageLabel.frame = NSRect(x: 28, y: 474, width: bounds.width - 56, height: 16)
    }

    private func place(
        label: NSTextField,
        field: NSTextField,
        top: CGFloat,
        fieldX: CGFloat,
        fieldWidth: CGFloat,
    ) {
        label.frame = NSRect(x: 28, y: top + 4, width: 112, height: 16)
        field.frame = NSRect(x: fieldX, y: top, width: fieldWidth, height: 24)
    }

    // MARK: - Popup and selection

    private func refreshPopupItems(selecting id: UUID?) {
        isUpdatingUI = true
        profilePopup.removeAllItems()
        for profile in profiles {
            let title = profile.isDefault && profile.name.lowercased() != "default"
                ? L10n.fmt("%@ (Default)", profile.name)
                : profile.name
            profilePopup.addItem(withTitle: title)
            profilePopup.lastItem?.representedObject = profile.id.uuidString
        }
        if let id {
            selectPopupItem(id)
        }
        isUpdatingUI = false
    }

    private func selectPopupItem(_ id: UUID) {
        let raw = id.uuidString
        for (index, item) in profilePopup.itemArray.enumerated() {
            if let represented = item.representedObject as? String, represented == raw {
                profilePopup.selectItem(at: index)
                return
            }
        }
    }

    private func selectedPopupProfileID() -> UUID? {
        guard let raw = profilePopup.selectedItem?.representedObject as? String else { return nil }
        return UUID(uuidString: raw)
    }

    @objc private func profileSelectionChanged(_ sender: NSPopUpButton) {
        guard !isUpdatingUI else { return }
        guard let newID = selectedPopupProfileID(), newID != selectedProfileID else { return }
        guard commitCurrentFields() else {
            isUpdatingUI = true
            if let old = selectedProfileID {
                selectPopupItem(old)
            }
            isUpdatingUI = false
            return
        }
        selectedProfileID = newID
        refreshPopupItems(selecting: newID)
        loadFieldsForSelected()
        setMessage(defaultMessage, isError: false)
    }

    // MARK: - Form state

    private var selectedProfile: AthenalProfile? {
        guard let id = selectedProfileID else { return nil }
        return profiles.first { $0.id == id }
    }

    private func loadFieldsForSelected() {
        isUpdatingUI = true
        guard let profile = selectedProfile else {
            nameField.stringValue = ""
            shellField.stringValue = ""
            argumentsField.stringValue = ""
            workingDirectoryField.stringValue = ""
            startupField.stringValue = ""
            environmentTextView.string = ""
            defaultCheckbox.isOn = false
            isUpdatingUI = false
            return
        }
        nameField.stringValue = profile.name
        shellField.stringValue = profile.shell
        argumentsField.stringValue = Self.formatArguments(profile.arguments)
        workingDirectoryField.stringValue = profile.workingDirectory
        startupField.stringValue = profile.startupCommand
        environmentTextView.string = profile.environment
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: "\n")
        defaultCheckbox.isOn = profile.isDefault
        isUpdatingUI = false
    }

    private func commitCurrentFields() -> Bool {
        guard let id = selectedProfileID,
              let index = profiles.firstIndex(where: { $0.id == id })
        else { return true }
        let oldProfiles = profiles
        var profile: AthenalProfile
        do {
            profile = try readProfileFields(from: profiles[index])
        } catch {
            setMessage(error.localizedDescription, isError: true)
            return false
        }

        if profile.isDefault {
            for otherIndex in profiles.indices where otherIndex != index {
                profiles[otherIndex].isDefault = false
            }
        } else if !profiles.contains(where: { $0.id != profile.id && $0.isDefault }) {
            if profiles.count == 1 {
                defaultCheckbox.isOn = true
                setMessage(L10n.tr("One profile must be the default."), isError: true)
                return false
            }
            if let otherIndex = profiles.indices.first(where: { profiles[$0].id != profile.id }) {
                profiles[otherIndex].isDefault = true
            }
        }
        profiles[index] = profile

        guard profiles != oldProfiles else {
            setMessage(defaultMessage, isError: false)
            return true
        }

        profiles = onApply?(profiles) ?? profiles
        ensureOneDefault()
        if let selectedAgain = profiles.firstIndex(where: { $0.id == selectedProfileID }) {
            setMessage(defaultMessage, isError: false)
            defaultCheckbox.isOn = profiles[selectedAgain].isDefault
        } else {
            selectedProfileID = profiles.first(where: \.isDefault)?.id ?? profiles.first?.id
            loadFieldsForSelected()
        }
        refreshPopupItems(selecting: selectedProfileID)
        return true
    }

    private func readProfileFields(from base: AthenalProfile) throws -> AthenalProfile {
        let name = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            throw ProfileValidationError.message(L10n.tr("Profile name cannot be empty."))
        }
        let shell = shellField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let arguments = try Self.parseArguments(argumentsField.stringValue)
        let environment = try Self.parseEnvironment(environmentTextView.string)
        let workingDirectory = workingDirectoryField.stringValue
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !workingDirectory.isEmpty {
            let expanded = (workingDirectory as NSString).expandingTildeInPath
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: expanded, isDirectory: &isDirectory),
                  isDirectory.boolValue
            else {
                throw ProfileValidationError.message(L10n.tr("Working directory does not exist."))
            }
        }
        let startup = startupField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        var profile = base
        profile.name = name
        profile.shell = shell
        profile.arguments = arguments
        profile.environment = environment
        profile.workingDirectory = workingDirectory
        profile.startupCommand = startup
        profile.isDefault = defaultCheckbox.isOn
        return profile
    }

    @objc private func defaultCheckboxChanged() {
        guard !isUpdatingUI else { return }
        if !commitCurrentFields(), let profile = selectedProfile {
            isUpdatingUI = true
            defaultCheckbox.isOn = profile.isDefault
            isUpdatingUI = false
        }
    }

    // MARK: - Add and remove

    @objc private func addProfile() {
        guard commitCurrentFields() else { return }
        var ordinal = profiles.count + 1
        var name = L10n.fmt("Profile %d", ordinal)
        while profiles.contains(where: { $0.name == name }) {
            ordinal += 1
            name = L10n.fmt("Profile %d", ordinal)
        }
        let profile = AthenalProfile(name: name, arguments: ["-l"])
        profiles.append(profile)
        ensureOneDefault()
        profiles = onApply?(profiles) ?? profiles
        selectedProfileID = profile.id
        refreshPopupItems(selecting: selectedProfileID)
        loadFieldsForSelected()
        setMessage(defaultMessage, isError: false)
        needsLayout = true
    }

    @objc private func removeProfile() {
        guard profiles.count > 1 else {
            setMessage(L10n.tr("At least one profile is required."), isError: true)
            return
        }
        guard let id = selectedProfileID,
              let index = profiles.firstIndex(where: { $0.id == id })
        else { return }
        profiles.remove(at: index)
        ensureOneDefault()
        profiles = onApply?(profiles) ?? profiles
        ensureOneDefault()
        let nextIndex = min(index, max(0, profiles.count - 1))
        selectedProfileID = profiles[nextIndex].id
        refreshPopupItems(selecting: selectedProfileID)
        loadFieldsForSelected()
        setMessage(defaultMessage, isError: false)
    }

    private func ensureOneDefault() {
        guard !profiles.isEmpty else { return }
        if let defaultIndex = profiles.firstIndex(where: \.isDefault) {
            for index in profiles.indices where index != defaultIndex {
                profiles[index].isDefault = false
            }
        } else {
            profiles[0].isDefault = true
        }
    }

    // MARK: - Delegates

    func controlTextDidEndEditing(_ obj: Notification) {
        guard !isUpdatingUI else { return }
        _ = commitCurrentFields()
    }

    func textDidEndEditing(_ notification: Notification) {
        guard !isUpdatingUI else { return }
        _ = commitCurrentFields()
    }

    // MARK: - Parsing and formatting

    private static func formatArguments(_ arguments: [String]) -> String {
        arguments.map { argument in
            if argument.isEmpty || argument.contains(where: { $0.isWhitespace || $0 == "\"" || $0 == "'" || $0 == "\\" }) {
                let escaped = argument
                    .replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "\"", with: "\\\"")
                return "\"\(escaped)\""
            }
            return argument
        }.joined(separator: " ")
    }

    private static func parseArguments(_ source: String) throws -> [String] {
        var result: [String] = []
        var current = ""
        var tokenStarted = false
        var quote: Character?
        var escaping = false

        for character in source {
            if escaping {
                current.append(character)
                escaping = false
                tokenStarted = true
                continue
            }
            if let activeQuote = quote {
                if character == "\\", activeQuote == "\"" {
                    escaping = true
                    continue
                }
                if character == activeQuote {
                    quote = nil
                    continue
                }
                current.append(character)
                tokenStarted = true
                continue
            }
            if character == "\"" || character == "'" {
                quote = character
                tokenStarted = true
            } else if character == "\\" {
                escaping = true
                tokenStarted = true
            } else if character.isWhitespace {
                if tokenStarted {
                    result.append(current)
                    current = ""
                    tokenStarted = false
                }
            } else {
                current.append(character)
                tokenStarted = true
            }
        }

        if escaping {
            throw ProfileValidationError.message(L10n.tr("Arguments end with an incomplete escape."))
        }
        if quote != nil {
            throw ProfileValidationError.message(L10n.tr("Arguments contain an unclosed quote."))
        }
        if tokenStarted {
            result.append(current)
        }
        return result
    }

    private static func parseEnvironment(_ source: String) throws -> [String: String] {
        var result: [String: String] = [:]
        let lines = source.components(separatedBy: .newlines)
        for (index, rawLine) in lines.enumerated() {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            guard let equals = line.firstIndex(of: "=") else {
                throw ProfileValidationError.message(L10n.fmt("Environment line %d must be KEY=VALUE.", index + 1))
            }
            let key = line[..<equals].trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty, !key.contains(where: \.isWhitespace) else {
                throw ProfileValidationError.message(L10n.fmt("Environment line %d has an invalid key.", index + 1))
            }
            let valueStart = line.index(after: equals)
            let value = line[valueStart...].trimmingCharacters(in: .whitespaces)
            result[String(key)] = String(value)
        }
        return result
    }

    private func setMessage(_ text: String, isError: Bool) {
        messageLabel.stringValue = text
        messageLabel.textColor = isError ? AthenalColor.danger : AthenalColor.muted
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
        needsLayout = true
    }
}

private enum ProfileValidationError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case let .message(text): text
        }
    }
}
