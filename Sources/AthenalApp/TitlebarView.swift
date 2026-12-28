import AppKit
import AthenalCore

@MainActor
final class TitlebarTabView: NSView {
    let tabID: UUID
    var title: String {
        didSet {
            setAccessibilityLabel(L10n.fmt("Screen: %@", title))
            needsDisplay = true
        }
    }
    var isActive: Bool {
        didSet { needsDisplay = true }
    }
    var accent: AthenalRunnerAccent? {
        didSet { needsDisplay = true }
    }
    var onSelect: (() -> Void)?
    var onClose: (() -> Void)?
    var onRename: (() -> Void)?

    private var hovered = false
    private var trackingArea: NSTrackingArea?

    override var isFlipped: Bool { true }

    init(tabID: UUID, title: String, isActive: Bool, accent: AthenalRunnerAccent? = nil) {
        self.tabID = tabID
        self.title = title
        self.isActive = isActive
        self.accent = accent
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(L10n.fmt("Screen: %@", title))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    static func preferredWidth(for title: String) -> CGFloat {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: AthenalFont.serif(size: 13, weight: .medium),
        ]
        let measured = (title as NSString).size(withAttributes: attributes).width
        return min(212, max(104, ceil(measured) + 36))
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
        let accentColor = AthenalAccentPalette.color(for: accent)
        if isActive {
            (accentColor?.withAlphaComponent(0.18) ?? AthenalColor.selected).setFill()
            bounds.fill()
            if let accentColor {
                accentColor.setFill()
                NSRect(x: 0, y: 0, width: bounds.width, height: 2).fill()
            }
        } else if hovered {
            AthenalColor.surfaceMuted.setFill()
            bounds.fill()
        }

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        paragraph.alignment = .left
        let textAttributes: [NSAttributedString.Key: Any] = [
            .font: AthenalFont.serif(size: 13, weight: isActive ? .medium : .regular),
            .foregroundColor: isActive ? AthenalColor.text : AthenalColor.textSecondary,
            .paragraphStyle: paragraph,
        ]
        let titleRect = NSRect(
            x: 10,
            y: (bounds.height - 18) / 2,
            width: bounds.width - 34,
            height: 18,
        )
        (title as NSString).draw(in: titleRect, withAttributes: textAttributes)

        if isActive || hovered {
            let closeRect = closeButtonRect
            let path = NSBezierPath()
            path.lineWidth = 1.2
            path.lineCapStyle = .round
            let inset: CGFloat = 3.2
            path.move(to: NSPoint(x: closeRect.midX - inset, y: closeRect.midY - inset))
            path.line(to: NSPoint(x: closeRect.midX + inset, y: closeRect.midY + inset))
            path.move(to: NSPoint(x: closeRect.midX + inset, y: closeRect.midY - inset))
            path.line(to: NSPoint(x: closeRect.midX - inset, y: closeRect.midY + inset))
            AthenalColor.muted.setStroke()
            path.stroke()
        }
    }

    private var closeButtonRect: NSRect {
        NSRect(x: bounds.width - 24, y: (bounds.height - 16) / 2, width: 16, height: 16)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if (isActive || hovered), closeButtonRect.insetBy(dx: -4, dy: -4).contains(point) {
            onClose?()
        } else if event.clickCount == 2 {
            onRename?()
        } else {
            onSelect?()
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        let rename = NSMenuItem(
            title: L10n.tr("Rename Session…"),
            action: #selector(renamePressed),
            keyEquivalent: "",
        )
        rename.target = self
        menu.addItem(rename)
        return menu
    }

    @objc private func renamePressed() {
        onRename?()
    }

    override func accessibilityPerformPress() -> Bool {
        onSelect?()
        return true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

@MainActor
final class TitlebarView: NSView {
    var onToggleSidebar: (() -> Void)?
    var onNewSession: (() -> Void)?
    var onSelectTab: ((UUID) -> Void)?
    var onCloseTab: ((UUID) -> Void)?
    var onRenameTab: ((UUID) -> Void)?
    var onRenameWorkspace: (() -> Void)?

    private let toggleButton = athenalSymbolButton(
        symbol: "sidebar.left",
        accessibilityLabel: L10n.tr("Toggle sidebar"),
        target: nil,
        action: #selector(TitlebarView.toggleSidebarPressed),
    )
    private let newSessionButton = athenalSymbolButton(
        symbol: "plus",
        accessibilityLabel: L10n.tr("New session"),
        target: nil,
        action: #selector(TitlebarView.newSessionPressed),
    )
    private let brandLabel = PassthroughLabel(
        text: "Athenal",
        font: AthenalFont.serif(size: 16, weight: .semibold),
        color: AthenalColor.text,
    )
    private let slashLabel = PassthroughLabel(
        text: "/",
        font: AthenalFont.serif(size: 13),
        color: AthenalColor.muted,
    )
    private let workspaceLabel = PassthroughLabel(
        text: "",
        font: AthenalFont.serif(size: 13),
        color: AthenalColor.textSecondary,
    )
    private var tabViews: [TitlebarTabView] = []
    private var currentTabs: [(id: UUID, title: String, accent: AthenalRunnerAccent?)] = []
    private var activeTabID: UUID?

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        toggleButton.target = self
        newSessionButton.target = self
        addSubview(toggleButton)
        addSubview(newSessionButton)
        addSubview(brandLabel)
        addSubview(slashLabel)
        addSubview(workspaceLabel)
        setAccessibilityRole(.group)
        setAccessibilityLabel(L10n.tr("Athenal window"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func toggleSidebarPressed() {
        onToggleSidebar?()
    }

    @objc private func newSessionPressed() {
        onNewSession?()
    }

    func update(
        workspaceName: String,
        tabs: [(id: UUID, title: String, accent: AthenalRunnerAccent?)],
        activeTabID: UUID?,
    ) {
        if workspaceLabel.stringValue != workspaceName {
            workspaceLabel.stringValue = workspaceName
            needsLayout = true
        }
        let idsChanged = currentTabs.count != tabs.count
            || zip(currentTabs, tabs).contains { current, updated in
                current.id != updated.id
            }
        if idsChanged {
            currentTabs = tabs
            self.activeTabID = activeTabID
            rebuildTabs()
        } else {
            for (view, tab) in zip(tabViews, tabs) {
                view.title = tab.title
                view.accent = tab.accent
                view.isActive = tab.id == activeTabID
            }
            currentTabs = tabs
            self.activeTabID = activeTabID
            needsLayout = true
        }
    }

    private func rebuildTabs() {
        let visibleTabs = currentTabs.count > 1 ? currentTabs : []
        for view in tabViews {
            view.removeFromSuperview()
        }
        tabViews = visibleTabs.map { tab in
            let view = TitlebarTabView(
                tabID: tab.id,
                title: tab.title,
                isActive: tab.id == activeTabID,
                accent: tab.accent,
            )
            view.onSelect = { [weak self] in self?.onSelectTab?(tab.id) }
            view.onClose = { [weak self] in self?.onCloseTab?(tab.id) }
            view.onRename = { [weak self] in self?.onRenameTab?(tab.id) }
            addSubview(view)
            return view
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        let titleCenterY = bounds.height / 2

        brandLabel.sizeToFit()
        slashLabel.sizeToFit()
        workspaceLabel.sizeToFit()

        let controlSize: CGFloat = 26
        let controlY = ((bounds.height - controlSize) / 2).rounded()
        toggleButton.frame = NSRect(x: 78, y: controlY, width: controlSize, height: controlSize)

        let brandX: CGFloat = 112
        let brandSize = brandLabel.frame.size
        // Noto Serif SC has a tall ascender; compensate for the ink sitting
        // above the geometric center of its NSTextField so the title shares
        // the traffic lights' and sidebar button's visual center line.
        let brandOpticalOffset: CGFloat = 4.5
        brandLabel.frame = NSRect(
            x: brandX,
            y: (titleCenterY - brandSize.height / 2).rounded() + brandOpticalOffset,
            width: brandSize.width,
            height: brandSize.height,
        )

        let slashSize = slashLabel.frame.size
        let slashX = brandLabel.frame.maxX + 8
        slashLabel.frame = NSRect(
            x: slashX,
            y: (titleCenterY - slashSize.height / 2).rounded(),
            width: slashSize.width,
            height: slashSize.height,
        )

        let workspaceSize = workspaceLabel.frame.size
        let contentOpticalOffset: CGFloat = 1
        workspaceLabel.frame = NSRect(
            x: slashLabel.frame.maxX + 8,
            y: (titleCenterY - workspaceSize.height / 2).rounded() + contentOpticalOffset,
            width: min(workspaceSize.width, 180),
            height: workspaceSize.height,
        )

        newSessionButton.frame = NSRect(
            x: width - 38,
            y: controlY,
            width: controlSize,
            height: controlSize,
        )

        let tabsStart = workspaceLabel.frame.maxX + 22
        let tabsEnd = newSessionButton.frame.minX - 12
        let available = max(0, tabsEnd - tabsStart)
        let count = tabViews.count
        guard count > 0, available > 80 else {
            for view in tabViews { view.isHidden = true }
            return
        }

        let preferred = tabViews.map { TitlebarTabView.preferredWidth(for: $0.title) }
        let totalPreferred = preferred.reduce(0, +) + CGFloat(max(0, count - 1)) * 2
        let scale: CGFloat = totalPreferred > available ? max(0.62, available / totalPreferred) : 1

        var x = tabsStart
        for (index, view) in tabViews.enumerated() {
            view.isHidden = false
            let proposed = max(76, floor(preferred[index] * scale))
            let remainingCount = count - index - 1
            let width = min(proposed, max(76, tabsEnd - x - CGFloat(remainingCount) * 2))
            view.frame = NSRect(x: x, y: (bounds.height - 28) / 2, width: width, height: 28)
            x += width + 2
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        AthenalColor.background.setFill()
        bounds.fill()
        AthenalColor.hairline.setFill()
        NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            let action = UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") ?? "Maximize"
            switch action {
            case "Minimize":
                window?.miniaturize(nil)
            case "None":
                break
            default:
                window?.performZoom(nil)
            }
        } else {
            window?.performDrag(with: event)
        }
    }
}
