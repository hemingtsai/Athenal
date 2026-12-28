import AppKit

@MainActor
final class GeneralSettingsView: FlippedView, NSTextFieldDelegate {
    private let titleLabel = PassthroughLabel(
        text: L10n.tr("General"),
        font: AthenalFont.serif(size: 22, weight: .semibold),
        color: AthenalColor.text,
    )
    private let subtitleLabel = PassthroughLabel(
        text: L10n.tr("Application behavior and the background service."),
        font: AthenalFont.serif(size: 12),
        color: AthenalColor.textSecondary,
    )
    private let launchAtLoginCheckbox = AthenalCheckbox(title: L10n.tr("Launch at Login"), isOn: false)
    private let notificationsCheckbox = AthenalCheckbox(title: L10n.tr("Notifications"), isOn: false)
    var onNotificationsChange: ((Bool) -> Void)?
    var onRetentionChange: ((Int, Int) -> Void)?
    private let launchDescription = PassthroughLabel(
        text: L10n.tr("Start Athenal and its menu-bar Daemon automatically when you log in."),
        font: AthenalFont.serif(size: 12),
        color: AthenalColor.textSecondary,
    )
    private let statusLabel = PassthroughLabel(
        text: "",
        font: AthenalFont.serif(size: 12),
        color: AthenalColor.muted,
    )
    private let sectionHairline = HairlineView()
    private let notificationsDescription = PassthroughLabel(
        text: L10n.tr("Notify when a background command finishes or a terminal sends an alert."),
        font: AthenalFont.serif(size: 12),
        color: AthenalColor.textSecondary,
    )
    private let openLoginItemsButton = athenalTextButton(
        title: L10n.tr("Open Login Items…"),
        font: AthenalFont.serif(size: 12, weight: .medium),
        color: AthenalColor.text,
        target: nil,
        action: #selector(GeneralSettingsView.openLoginItems),
    )
    private let notificationSettingsButton = athenalTextButton(
        title: L10n.tr("System Notification Settings…"),
        font: AthenalFont.serif(size: 12, weight: .medium),
        color: AthenalColor.text,
        target: nil,
        action: #selector(GeneralSettingsView.openNotificationSettings),
    )
    private let retentionHairline = HairlineView()
    private let retentionTitle = PassthroughLabel(
        text: L10n.tr("Closed Sessions"),
        font: AthenalFont.serif(size: 13, weight: .medium),
        color: AthenalColor.text,
    )
    private let retentionDescription = PassthroughLabel(
        text: L10n.tr("Ended local sessions keep a final-screen replay."),
        font: AthenalFont.serif(size: 12),
        color: AthenalColor.textSecondary,
    )
    private let retentionDaysLabel = PassthroughLabel(
        text: L10n.tr("Keep closed sessions for"),
        font: AthenalFont.serif(size: 12),
        color: AthenalColor.textSecondary,
    )
    private let retentionDaysField = AthenalLineTextField(frame: .zero)
    private let retentionDaysSuffix = PassthroughLabel(
        text: L10n.tr("days"),
        font: AthenalFont.serif(size: 12),
        color: AthenalColor.textSecondary,
    )
    private let retentionTotalLabel = PassthroughLabel(
        text: L10n.tr("Limit history store to"),
        font: AthenalFont.serif(size: 12),
        color: AthenalColor.textSecondary,
    )
    private let retentionTotalField = AthenalLineTextField(frame: .zero)
    private let retentionTotalSuffix = PassthroughLabel(
        text: L10n.tr("MB"),
        font: AthenalFont.serif(size: 12),
        color: AthenalColor.textSecondary,
    )
    private let retentionNote = PassthroughLabel(
        text: L10n.tr("Up to 4 MB per session. Remote sessions are not affected."),
        font: AthenalFont.serif(size: 12),
        color: AthenalColor.muted,
    )
    private var storedRetentionDays = 7
    private var storedRetentionMegabytes = 256

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        launchAtLoginCheckbox.onChange = { [weak self] enabled in
            self?.setLaunchAtLogin(enabled)
        }
        notificationsCheckbox.onChange = { [weak self] enabled in
            self?.onNotificationsChange?(enabled)
        }
        openLoginItemsButton.target = self
        notificationSettingsButton.target = self
        openLoginItemsButton.alignment = .left
        notificationSettingsButton.alignment = .left
        retentionDaysField.delegate = self
        retentionTotalField.delegate = self
        retentionDaysField.setAccessibilityLabel(L10n.tr("Closed session retention days"))
        retentionTotalField.setAccessibilityLabel(L10n.tr("Closed session history limit in megabytes"))
        addSubview(titleLabel)
        addSubview(subtitleLabel)
        addSubview(launchAtLoginCheckbox)
        addSubview(launchDescription)
        addSubview(statusLabel)
        addSubview(openLoginItemsButton)
        addSubview(sectionHairline)
        addSubview(notificationsCheckbox)
        addSubview(notificationsDescription)
        addSubview(notificationSettingsButton)
        addSubview(retentionHairline)
        addSubview(retentionTitle)
        addSubview(retentionDescription)
        addSubview(retentionDaysLabel)
        addSubview(retentionDaysField)
        addSubview(retentionDaysSuffix)
        addSubview(retentionTotalLabel)
        addSubview(retentionTotalField)
        addSubview(retentionTotalSuffix)
        addSubview(retentionNote)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setNotificationsEnabled(_ enabled: Bool) {
        notificationsCheckbox.isOn = enabled
    }

    func setRetention(days: Int, megabytes: Int) {
        storedRetentionDays = max(1, min(days, 3650))
        storedRetentionMegabytes = max(8, min(megabytes, 1_000_000))
        retentionDaysField.stringValue = "\(storedRetentionDays)"
        retentionTotalField.stringValue = "\(storedRetentionMegabytes)"
    }

    func commitRetentionEdits() {
        let daysText = retentionDaysField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let totalText = retentionTotalField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let days = Int(daysText), let total = Int(totalText) else {
            retentionDaysField.stringValue = "\(storedRetentionDays)"
            retentionTotalField.stringValue = "\(storedRetentionMegabytes)"
            return
        }
        let clampedDays = max(1, min(days, 3650))
        let clampedTotal = max(8, min(total, 1_000_000))
        retentionDaysField.stringValue = "\(clampedDays)"
        retentionTotalField.stringValue = "\(clampedTotal)"
        guard clampedDays != storedRetentionDays || clampedTotal != storedRetentionMegabytes else {
            return
        }
        storedRetentionDays = clampedDays
        storedRetentionMegabytes = clampedTotal
        onRetentionChange?(clampedDays, clampedTotal)
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard let field = notification.object as? NSTextField,
              field === retentionDaysField || field === retentionTotalField
        else { return }
        commitRetentionEdits()
    }

    func refresh() {
        let enabled = LoginItemManager.isEnabled
        launchAtLoginCheckbox.isOn = enabled
        if LoginItemManager.requiresApproval {
            statusLabel.stringValue = L10n.tr("Approve the Athenal background item in System Settings before it can start at login.")
            statusLabel.textColor = AthenalColor.warning
            openLoginItemsButton.isHidden = false
        } else if enabled {
            statusLabel.stringValue = L10n.tr("Athenal starts automatically at login.")
            statusLabel.textColor = AthenalColor.muted
            openLoginItemsButton.isHidden = true
        } else {
            statusLabel.stringValue = L10n.tr("Athenal is not configured to start automatically.")
            statusLabel.textColor = AthenalColor.muted
            openLoginItemsButton.isHidden = true
        }
        needsLayout = true
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LoginItemManager.setEnabled(enabled)
            refresh()
        } catch {
            launchAtLoginCheckbox.isOn = LoginItemManager.isEnabled
            statusLabel.stringValue = L10n.fmt("Could not update the login item: %@", error.localizedDescription)
            statusLabel.textColor = AthenalColor.danger
            openLoginItemsButton.isHidden = true
        }
    }

    @objc private func openLoginItems() {
        LoginItemManager.openLoginItemsSettings()
    }

    @objc private func openNotificationSettings() {
        NotificationCoordinator.shared.openSystemNotificationSettings()
    }

    override func layout() {
        super.layout()
        let pageInset = SettingsLayout.pageInset
        titleLabel.frame = NSRect(x: pageInset, y: 28, width: bounds.width - 56, height: 30)
        subtitleLabel.frame = NSRect(x: pageInset, y: 64, width: bounds.width - 56, height: 16)
        launchAtLoginCheckbox.frame = NSRect(x: pageInset, y: 108, width: 360, height: 22)
        launchDescription.frame = NSRect(x: 52, y: 138, width: bounds.width - 80, height: 16)
        statusLabel.frame = NSRect(x: 52, y: 164, width: bounds.width - 80, height: 16)
        let buttonSize = openLoginItemsButton.intrinsicContentSize
        openLoginItemsButton.frame = NSRect(
            x: 52,
            y: 188,
            width: max(80, buttonSize.width),
            height: max(SettingsLayout.controlHeight, buttonSize.height),
        )
        sectionHairline.frame = NSRect(x: pageInset, y: 228, width: bounds.width - 56, height: 1)
        notificationsCheckbox.frame = NSRect(x: pageInset, y: 250, width: 360, height: 22)
        notificationsDescription.frame = NSRect(x: 52, y: 280, width: bounds.width - 80, height: 16)
        let notificationButtonSize = notificationSettingsButton.intrinsicContentSize
        notificationSettingsButton.frame = NSRect(
            x: 52,
            y: 308,
            width: max(120, notificationButtonSize.width),
            height: max(SettingsLayout.controlHeight, notificationButtonSize.height),
        )
        retentionHairline.frame = NSRect(x: pageInset, y: 350, width: bounds.width - 56, height: 1)
        retentionTitle.frame = NSRect(x: pageInset, y: 370, width: bounds.width - 56, height: 18)
        retentionDescription.frame = NSRect(x: pageInset, y: 394, width: bounds.width - 56, height: 16)
        retentionDaysLabel.frame = SettingsLayout.labelFrame(top: 426)
        retentionDaysField.frame = SettingsLayout.fieldFrame(top: 426, width: 64)
        retentionDaysSuffix.frame = NSRect(
            x: SettingsLayout.controlX + 64 + SettingsLayout.selectorGap,
            y: 430,
            width: 40,
            height: 16,
        )
        retentionTotalLabel.frame = SettingsLayout.labelFrame(top: 462)
        retentionTotalField.frame = SettingsLayout.fieldFrame(top: 462, width: 80)
        retentionTotalSuffix.frame = NSRect(
            x: SettingsLayout.controlX + 80 + SettingsLayout.selectorGap,
            y: 466,
            width: 40,
            height: 16,
        )
        retentionNote.frame = NSRect(x: pageInset, y: 500, width: bounds.width - 56, height: 16)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
        needsLayout = true
    }
}
