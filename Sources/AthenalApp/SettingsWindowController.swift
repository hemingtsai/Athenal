import AppKit

@MainActor
final class SettingsNavRowView: NSView {
    let title: String
    var isSelected: Bool {
        didSet { needsDisplay = true }
    }
    var onSelect: (() -> Void)?
    private var hovered = false
    private var trackingArea: NSTrackingArea?
    private let label: PassthroughLabel

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var canBecomeKeyView: Bool { true }

    init(title: String, isSelected: Bool) {
        self.title = title
        self.isSelected = isSelected
        label = PassthroughLabel(
            text: title,
            font: AthenalFont.serif(size: 13, weight: isSelected ? .medium : .regular),
            color: isSelected ? AthenalColor.text : AthenalColor.textSecondary,
        )
        super.init(frame: .zero)
        addSubview(label)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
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
        if isSelected {
            AthenalColor.selected.setFill()
            bounds.fill()
            AthenalColor.text.setFill()
            NSRect(x: 0, y: 0, width: 2, height: bounds.height).fill()
        } else if hovered {
            AthenalColor.selected.withAlphaComponent(0.5).setFill()
            bounds.fill()
        }
        if window?.firstResponder === self {
            AthenalColor.text.setStroke()
            let focus = NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5))
            focus.lineWidth = 1
            focus.stroke()
        }
    }

    override func layout() {
        super.layout()
        label.sizeToFit()
        label.frame = NSRect(
            x: 20,
            y: (bounds.height - label.frame.height) / 2,
            width: max(0, bounds.width - 30),
            height: label.frame.height,
        )
        label.font = AthenalFont.serif(size: 13, weight: isSelected ? .medium : .regular)
        label.textColor = isSelected ? AthenalColor.text : AthenalColor.textSecondary
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        onSelect?()
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 49, 76:
            onSelect?()
        default:
            super.keyDown(with: event)
        }
    }

    override func accessibilityPerformPress() -> Bool {
        onSelect?()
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
        needsLayout = true
    }
}

@MainActor
final class SettingsRootView: FlippedView {
    let headerBackground = AthenalBackgroundView()
    let headerLabel = PassthroughLabel(
        text: L10n.tr("Settings"),
        font: AthenalFont.serif(size: 16, weight: .semibold),
        color: AthenalColor.text,
    )
    let headerHairline = HairlineView()
    let sidebarBackground = AthenalBackgroundView()
    let sidebarHairline = HairlineView()
    let pageContainer = FlippedView()
    var navRows: [SettingsNavRowView] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        sidebarBackground.color = AthenalColor.surfaceMuted
        addSubview(headerBackground)
        addSubview(headerLabel)
        addSubview(headerHairline)
        addSubview(sidebarBackground)
        addSubview(sidebarHairline)
        addSubview(pageContainer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        let headerHeight: CGFloat = 38
        let sidebarWidth: CGFloat = 170
        headerBackground.frame = NSRect(x: 0, y: 0, width: bounds.width, height: headerHeight)
        headerLabel.frame = NSRect(x: 92, y: 9, width: bounds.width - 120, height: 20)
        headerHairline.frame = NSRect(x: 0, y: headerHeight - 1, width: bounds.width, height: 1)
        sidebarBackground.frame = NSRect(
            x: 0,
            y: headerHeight,
            width: sidebarWidth,
            height: max(0, bounds.height - headerHeight),
        )
        sidebarHairline.frame = NSRect(
            x: sidebarWidth,
            y: headerHeight,
            width: 1,
            height: max(0, bounds.height - headerHeight),
        )
        pageContainer.frame = NSRect(
            x: sidebarWidth + 1,
            y: headerHeight,
            width: max(0, bounds.width - sidebarWidth - 1),
            height: max(0, bounds.height - headerHeight),
        )
        for (index, row) in navRows.enumerated() {
            row.frame = NSRect(
                x: 0,
                y: headerHeight + 12 + CGFloat(index) * 33,
                width: sidebarWidth,
                height: 32,
            )
        }
    }
}

@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private enum Section: Int, CaseIterable {
        case general
        case profiles
        case runners
        case keybindings

        var title: String {
            switch self {
            case .general: L10n.tr("General")
            case .profiles: L10n.tr("Profiles")
            case .runners: L10n.tr("Runners")
            case .keybindings: L10n.tr("Keybindings")
            }
        }
    }

    private let model: AppModel
    private let rootView = SettingsRootView(frame: NSRect(x: 0, y: 0, width: 820, height: 620))
    private let generalPage = GeneralSettingsView(frame: .zero)
    private let profilesPage = ProfilesSettingsView(frame: .zero)
    private let runnersPage = RunnersSettingsView(frame: .zero)
    private let keybindingsPage = KeybindingsSettingsView(frame: .zero)
    private var navRows: [SettingsNavRowView] = []
    private var selectedSection: Section = .general

    init(model: AppModel) {
        self.model = model

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 820, height: 620),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false,
        )
        super.init(window: window)

        window.title = L10n.tr("Settings")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.backgroundColor = AthenalColor.background
        window.tabbingMode = .disallowed
        window.delegate = self
        window.contentView = rootView
        window.center()

        generalPage.translatesAutoresizingMaskIntoConstraints = false
        profilesPage.translatesAutoresizingMaskIntoConstraints = false
        runnersPage.translatesAutoresizingMaskIntoConstraints = false
        keybindingsPage.translatesAutoresizingMaskIntoConstraints = false
        rootView.pageContainer.addSubview(generalPage)
        rootView.pageContainer.addSubview(profilesPage)
        rootView.pageContainer.addSubview(runnersPage)
        rootView.pageContainer.addSubview(keybindingsPage)
        NSLayoutConstraint.activate([
            generalPage.leadingAnchor.constraint(equalTo: rootView.pageContainer.leadingAnchor),
            generalPage.trailingAnchor.constraint(equalTo: rootView.pageContainer.trailingAnchor),
            generalPage.topAnchor.constraint(equalTo: rootView.pageContainer.topAnchor),
            generalPage.bottomAnchor.constraint(equalTo: rootView.pageContainer.bottomAnchor),
            profilesPage.leadingAnchor.constraint(equalTo: rootView.pageContainer.leadingAnchor),
            profilesPage.trailingAnchor.constraint(equalTo: rootView.pageContainer.trailingAnchor),
            profilesPage.topAnchor.constraint(equalTo: rootView.pageContainer.topAnchor),
            profilesPage.bottomAnchor.constraint(equalTo: rootView.pageContainer.bottomAnchor),
            runnersPage.leadingAnchor.constraint(equalTo: rootView.pageContainer.leadingAnchor),
            runnersPage.trailingAnchor.constraint(equalTo: rootView.pageContainer.trailingAnchor),
            runnersPage.topAnchor.constraint(equalTo: rootView.pageContainer.topAnchor),
            runnersPage.bottomAnchor.constraint(equalTo: rootView.pageContainer.bottomAnchor),
            keybindingsPage.leadingAnchor.constraint(equalTo: rootView.pageContainer.leadingAnchor),
            keybindingsPage.trailingAnchor.constraint(equalTo: rootView.pageContainer.trailingAnchor),
            keybindingsPage.topAnchor.constraint(equalTo: rootView.pageContainer.topAnchor),
            keybindingsPage.bottomAnchor.constraint(equalTo: rootView.pageContainer.bottomAnchor),
        ])

        profilesPage.onApply = { [weak model] profiles in
            guard let model else { return profiles }
            model.replaceProfiles(profiles)
            return model.profiles
        }
        runnersPage.onApply = { [weak model] runners in
            guard let model else { return runners }
            model.replaceRunners(runners)
            return model.runners
        }
        keybindingsPage.onApply = { [weak model] bindings in
            guard let model else { return bindings }
            var settings = model.settings
            settings.keybindings = bindings
            model.replaceSettings(settings)
            return model.settings.keybindings
        }
        generalPage.onNotificationsChange = { [weak model] enabled in
            guard let model else { return }
            var settings = model.settings
            settings.notificationsEnabled = enabled
            model.replaceSettings(settings)
        }
        generalPage.onRetentionChange = { [weak model] days, megabytes in
            guard let model else { return }
            var settings = model.settings
            settings.sessionSnapshotRetentionDays = days
            settings.sessionSnapshotTotalMegabytes = megabytes
            model.replaceSettings(settings)
        }

        navRows = Section.allCases.map { section in
            let row = SettingsNavRowView(title: section.title, isSelected: section == selectedSection)
            row.onSelect = { [weak self] in
                self?.selectSection(section)
            }
            rootView.navRows.append(row)
            rootView.addSubview(row)
            return row
        }

        selectSection(.general)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func showWindow(_ sender: Any?) {
        if window?.isVisible != true {
            refreshPages()
        }
        super.showWindow(sender)
        window?.makeKeyAndOrderFront(sender)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func selectSection(_ section: Section) {
        keybindingsPage.cancelRecording()
        if section != selectedSection {
            generalPage.commitRetentionEdits()
        }
        selectedSection = section
        generalPage.isHidden = section != .general
        profilesPage.isHidden = section != .profiles
        runnersPage.isHidden = section != .runners
        keybindingsPage.isHidden = section != .keybindings
        for (index, row) in navRows.enumerated() {
            row.isSelected = index == section.rawValue
        }
    }

    private func refreshPages() {
        generalPage.setNotificationsEnabled(model.settings.notificationsEnabled)
        generalPage.setRetention(
            days: model.settings.sessionSnapshotRetentionDays,
            megabytes: model.settings.sessionSnapshotTotalMegabytes,
        )
        generalPage.refresh()
        profilesPage.reload(profiles: model.profiles)
        runnersPage.reload(runners: model.runners)
        keybindingsPage.reload(settings: model.settings)
    }

    func windowWillClose(_ notification: Notification) {
        keybindingsPage.cancelRecording()
        generalPage.commitRetentionEdits()
        profilesPage.commitPendingEdits()
        runnersPage.commitPendingEdits()
    }

    func windowDidResignKey(_ notification: Notification) {
        keybindingsPage.cancelRecording()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        generalPage.refresh()
    }
}
