import AppKit

@MainActor
final class GeneralSettingsView: FlippedView {
    private let titleLabel = PassthroughLabel(
        text: "General",
        font: AthenalFont.serif(size: 22, weight: .semibold),
        color: AthenalColor.text,
    )
    private let subtitleLabel = PassthroughLabel(
        text: "Application behavior and the background service.",
        font: AthenalFont.serif(size: 12),
        color: AthenalColor.textSecondary,
    )
    private let launchAtLoginCheckbox = AthenalCheckbox(title: "Launch at Login", isOn: false)
    private let notificationsCheckbox = AthenalCheckbox(title: "Notifications", isOn: false)
    var onNotificationsChange: ((Bool) -> Void)?
    private let launchDescription = PassthroughLabel(
        text: "Start Athenal and its menu-bar Daemon automatically when you log in.",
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
        text: "Notify when a background command finishes or a terminal sends an alert.",
        font: AthenalFont.serif(size: 12),
        color: AthenalColor.textSecondary,
    )
    private let openLoginItemsButton = athenalTextButton(
        title: "Open Login Items…",
        font: AthenalFont.serif(size: 12, weight: .medium),
        color: AthenalColor.text,
        target: nil,
        action: #selector(GeneralSettingsView.openLoginItems),
    )
    private let notificationSettingsButton = athenalTextButton(
        title: "System Notification Settings…",
        font: AthenalFont.serif(size: 12, weight: .medium),
        color: AthenalColor.text,
        target: nil,
        action: #selector(GeneralSettingsView.openNotificationSettings),
    )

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
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setNotificationsEnabled(_ enabled: Bool) {
        notificationsCheckbox.isOn = enabled
    }

    func refresh() {
        let enabled = LoginItemManager.isEnabled
        launchAtLoginCheckbox.isOn = enabled
        if LoginItemManager.requiresApproval {
            statusLabel.stringValue = "Approve the Athenal background item in System Settings before it can start at login."
            statusLabel.textColor = AthenalColor.warning
            openLoginItemsButton.isHidden = false
        } else if enabled {
            statusLabel.stringValue = "Athenal starts automatically at login."
            statusLabel.textColor = AthenalColor.muted
            openLoginItemsButton.isHidden = true
        } else {
            statusLabel.stringValue = "Athenal is not configured to start automatically."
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
            statusLabel.stringValue = "Could not update the login item: \(error.localizedDescription)"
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
        titleLabel.frame = NSRect(x: 28, y: 28, width: bounds.width - 56, height: 30)
        subtitleLabel.frame = NSRect(x: 28, y: 64, width: bounds.width - 56, height: 16)
        launchAtLoginCheckbox.frame = NSRect(x: 28, y: 108, width: 360, height: 22)
        launchDescription.frame = NSRect(x: 52, y: 138, width: bounds.width - 80, height: 16)
        statusLabel.frame = NSRect(x: 28, y: 164, width: bounds.width - 56, height: 16)
        let buttonSize = openLoginItemsButton.intrinsicContentSize
        openLoginItemsButton.frame = NSRect(
            x: 28,
            y: 188,
            width: max(80, buttonSize.width),
            height: max(22, buttonSize.height),
        )
        sectionHairline.frame = NSRect(x: 28, y: 228, width: bounds.width - 56, height: 1)
        notificationsCheckbox.frame = NSRect(x: 28, y: 250, width: 360, height: 22)
        notificationsDescription.frame = NSRect(x: 52, y: 280, width: bounds.width - 80, height: 16)
        let notificationButtonSize = notificationSettingsButton.intrinsicContentSize
        notificationSettingsButton.frame = NSRect(
            x: 28,
            y: 308,
            width: max(120, notificationButtonSize.width),
            height: max(22, notificationButtonSize.height),
        )
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
        needsLayout = true
    }
}
