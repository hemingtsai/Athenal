import AppKit
import AthenalCore

extension NSPasteboard.PasteboardType {
    static let athenalSidebarSession = NSPasteboard.PasteboardType("app.athenal.sidebar-session")
}

struct SidebarSessionItem: Equatable {
    let id: String
    let title: String
    let isRunning: Bool
    var runnerName: String = L10n.tr("local")
    var hasUnread: Bool = false
    var accent: AthenalRunnerAccent?
}

struct SidebarScreenItem: Equatable {
    let id: UUID?
    let title: String
    let isExpanded: Bool
    var isBackground: Bool = false
    var accent: AthenalRunnerAccent?
    var sessions: [SidebarSessionItem] = []
}

struct SidebarWorkspaceItem: Equatable {
    let id: UUID
    let name: String
    let isExpanded: Bool
    let screens: [SidebarScreenItem]
}

private enum SidebarRowOptics {
    static let workspaceTitle: CGFloat = 2
    static let screenTitle: CGFloat = 1
    static let sessionTitle: CGFloat = 2
    static let workspaceMonoLabel: CGFloat = -2
    static let screenMonoLabel: CGFloat = -3.5
    static let sessionMonoLabel: CGFloat = -4
}

@MainActor
class SidebarBaseRowView: NSView {
    var onSelect: (() -> Void)?
    var accentColor: NSColor? {
        didSet { needsDisplay = true }
    }
    var isSelected = false {
        didSet { needsDisplay = true }
    }
    private(set) var hovered = false
    private var trackingArea: NSTrackingArea?

    override var isFlipped: Bool { true }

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

    override func mouseDown(with event: NSEvent) {
        onSelect?()
    }

    override func draw(_ dirtyRect: NSRect) {
        if isSelected {
            (accentColor?.withAlphaComponent(0.18) ?? AthenalColor.selected).setFill()
            bounds.fill()
        } else if hovered {
            AthenalColor.surfaceMuted.setFill()
            bounds.fill()
        }
        if let accentColor {
            accentColor.setFill()
            NSRect(x: 0, y: 0, width: 2, height: bounds.height).fill()
        } else if isSelected {
            AthenalColor.text.setFill()
            NSRect(x: 0, y: 0, width: 2, height: bounds.height).fill()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

@MainActor
final class SidebarWorkspaceRowView: SidebarBaseRowView {
    let workspaceID: UUID
    var onToggle: (() -> Void)?
    var onRename: (() -> Void)?
    var onNewSession: (() -> Void)?
    var onDelete: (() -> Void)?

    private let disclosureButton: NSButton
    private let nameLabel: PassthroughLabel
    private let countLabel: PassthroughLabel
    private let count: Int

    init(workspaceID: UUID, name: String, count: Int, isExpanded: Bool, isSelected: Bool) {
        self.workspaceID = workspaceID
        self.count = count
        let symbol = NSImage(
            systemSymbolName: isExpanded ? "chevron.down" : "chevron.right",
            accessibilityDescription: isExpanded ? L10n.tr("Collapse workspace") : L10n.tr("Expand workspace"),
        )
        disclosureButton = NSButton(image: symbol ?? NSImage(), target: nil, action: nil)
        nameLabel = PassthroughLabel(
            text: name,
            font: AthenalFont.serif(size: 14, weight: .medium),
            color: isSelected ? AthenalColor.text : AthenalColor.textSecondary,
        )
        countLabel = PassthroughLabel(
            text: "\(count)",
            font: AthenalFont.mono(size: 10),
            color: AthenalColor.muted,
            alignment: .right,
        )
        super.init(frame: .zero)
        self.isSelected = isSelected
        disclosureButton.isBordered = false
        disclosureButton.focusRingType = .none
        disclosureButton.contentTintColor = AthenalColor.muted
        disclosureButton.imagePosition = .imageOnly
        disclosureButton.target = self
        disclosureButton.action = #selector(togglePressed)
        addSubview(disclosureButton)
        addSubview(nameLabel)
        addSubview(countLabel)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(L10n.fmt("Workspace %@, %d screens", name, count))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func togglePressed() {
        onToggle?()
    }

    override func accessibilityPerformPress() -> Bool {
        onSelect?()
        return true
    }

    override func layout() {
        super.layout()
        let rowHeight = bounds.height
        disclosureButton.frame = NSRect(x: 8, y: (rowHeight - 16) / 2, width: 16, height: 16)
        countLabel.sizeToFit()
        let countWidth = min(countLabel.frame.width, 28)
        countLabel.frame = NSRect(
            x: bounds.width - countWidth - 8,
            y: (rowHeight - countLabel.frame.height) / 2 + SidebarRowOptics.workspaceMonoLabel,
            width: countWidth,
            height: countLabel.frame.height,
        )
        nameLabel.sizeToFit()
        let nameX: CGFloat = 28
        nameLabel.frame = NSRect(
            x: nameX,
            y: (rowHeight - nameLabel.frame.height) / 2 + SidebarRowOptics.workspaceTitle,
            width: max(0, countLabel.frame.minX - nameX - 6),
            height: nameLabel.frame.height,
        )
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        let newSession = NSMenuItem(
            title: L10n.tr("New Session"),
            action: #selector(newSessionPressed),
            keyEquivalent: "",
        )
        newSession.target = self
        menu.addItem(newSession)
        let rename = NSMenuItem(
            title: L10n.tr("Rename Workspace…"),
            action: #selector(renamePressed),
            keyEquivalent: "",
        )
        rename.target = self
        menu.addItem(rename)
        menu.addItem(.separator())
        let delete = NSMenuItem(
            title: L10n.tr("Delete Workspace…"),
            action: #selector(deletePressed),
            keyEquivalent: "",
        )
        delete.target = self
        menu.addItem(delete)
        return menu
    }

    @objc private func renamePressed() {
        onRename?()
    }

    @objc private func newSessionPressed() {
        onNewSession?()
    }

    @objc private func deletePressed() {
        onDelete?()
    }
}

@MainActor
final class SidebarScreenRowView: SidebarBaseRowView {
    let screenID: UUID?
    let workspaceID: UUID
    var onToggle: (() -> Void)?
    var onDropSession: ((String) -> Void)?
    var onRename: (() -> Void)?

    private let isBackground: Bool
    private var isDropTarget = false
    private let disclosureButton: NSButton
    private let titleLabel: PassthroughLabel
    private let countLabel: PassthroughLabel

    init(
        screenID: UUID?,
        workspaceID: UUID,
        title: String,
        sessionCount: Int,
        isExpanded: Bool,
        isSelected: Bool,
        accent: AthenalRunnerAccent?,
        isBackground: Bool = false,
    ) {
        self.screenID = screenID
        self.workspaceID = workspaceID
        self.isBackground = isBackground
        let symbol = NSImage(
            systemSymbolName: isExpanded ? "chevron.down" : "chevron.right",
            accessibilityDescription: isExpanded
                ? L10n.tr("Collapse screen")
                : L10n.tr("Expand screen"),
        )
        disclosureButton = NSButton(image: symbol ?? NSImage(), target: nil, action: nil)
        titleLabel = PassthroughLabel(
            text: title,
            font: AthenalFont.serif(size: 12, weight: .medium),
            color: isSelected ? AthenalColor.text : AthenalColor.textSecondary,
        )
        countLabel = PassthroughLabel(
            text: "\(sessionCount)",
            font: AthenalFont.mono(size: 9),
            color: AthenalColor.muted,
            alignment: .right,
        )
        super.init(frame: .zero)
        self.isSelected = isSelected
        self.accentColor = AthenalAccentPalette.color(for: accent)
        disclosureButton.isBordered = false
        disclosureButton.focusRingType = .none
        disclosureButton.contentTintColor = AthenalColor.muted
        disclosureButton.imagePosition = .imageOnly
        disclosureButton.target = self
        disclosureButton.action = #selector(togglePressed)
        disclosureButton.isHidden = isBackground || screenID == nil
        addSubview(disclosureButton)
        addSubview(titleLabel)
        addSubview(countLabel)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(
            isBackground
                ? L10n.fmt("Background, %d sessions", sessionCount)
                : L10n.fmt("Screen %@, %d sessions", title, sessionCount),
        )
        if screenID != nil {
            registerForDraggedTypes([.athenalSidebarSession])
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func togglePressed() {
        onToggle?()
    }

    override func accessibilityPerformPress() -> Bool {
        guard !isBackground, screenID != nil else { return false }
        onSelect?()
        return true
    }

    private func draggedSessionID(from sender: NSDraggingInfo) -> String? {
        guard screenID != nil,
              let payload = sender.draggingPasteboard.string(forType: .athenalSidebarSession)
        else { return nil }
        let parts = payload.split(separator: "|", maxSplits: 1)
        guard parts.count == 2,
              let draggedWorkspaceID = UUID(uuidString: String(parts[0])),
              draggedWorkspaceID == workspaceID
        else { return nil }
        let sessionID = String(parts[1])
        return sessionID.isEmpty ? nil : sessionID
    }

    private func setDropTarget(_ active: Bool) {
        guard isDropTarget != active else { return }
        isDropTarget = active
        needsDisplay = true
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let valid = draggedSessionID(from: sender) != nil
        setDropTarget(valid)
        return valid ? .move : []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let valid = draggedSessionID(from: sender) != nil
        setDropTarget(valid)
        return valid ? .move : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        setDropTarget(false)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        draggedSessionID(from: sender) != nil
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let sessionID = draggedSessionID(from: sender) else {
            setDropTarget(false)
            return false
        }
        setDropTarget(false)
        onDropSession?(sessionID)
        return true
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        setDropTarget(false)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if isDropTarget {
            AthenalColor.text.setStroke()
            let border = NSBezierPath(rect: bounds.insetBy(dx: 1, dy: 1))
            border.lineWidth = 2
            border.stroke()
        }
    }

    override func mouseDown(with event: NSEvent) {
        if isBackground {
            return
        }
        if event.clickCount == 2 {
            onRename?()
            return
        }
        super.mouseDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard !isBackground, screenID != nil else { return nil }
        let menu = NSMenu()
        let rename = NSMenuItem(
            title: L10n.tr("Rename Screen…"),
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

    override func layout() {
        super.layout()
        let rowHeight = bounds.height
        disclosureButton.frame = NSRect(x: 20, y: (rowHeight - 16) / 2, width: 16, height: 16)
        countLabel.sizeToFit()
        let countWidth = min(countLabel.frame.width, 24)
        countLabel.frame = NSRect(
            x: bounds.width - countWidth - 8,
            y: (rowHeight - countLabel.frame.height) / 2 + SidebarRowOptics.screenMonoLabel,
            width: countWidth,
            height: countLabel.frame.height,
        )
        titleLabel.sizeToFit()
        let titleX: CGFloat = isBackground ? 20 : 40
        titleLabel.frame = NSRect(
            x: titleX,
            y: (rowHeight - titleLabel.frame.height) / 2 + SidebarRowOptics.screenTitle,
            width: max(0, countLabel.frame.minX - titleX - 6),
            height: titleLabel.frame.height,
        )
    }
}

@MainActor
final class SidebarSessionRowView: SidebarBaseRowView, NSDraggingSource {
    let workspaceID: UUID
    let sessionID: String
    private let isRunning: Bool
    private let hasUnread: Bool
    private let titleLabel: PassthroughLabel
    private let runnerLabel: PassthroughLabel
    var onRename: (() -> Void)?
    var onMoveToCurrentScreen: (() -> Void)?
    var canMoveToCurrentScreen = false
    private var dragStartPoint: NSPoint?
    private var isDragging = false
    private var didDrag = false

    init(
        workspaceID: UUID,
        sessionID: String,
        title: String,
        isRunning: Bool,
        runnerName: String = L10n.tr("local"),
        hasUnread: Bool = false,
        accent: AthenalRunnerAccent? = nil,
        isSelected: Bool,
    ) {
        self.workspaceID = workspaceID
        self.sessionID = sessionID
        self.isRunning = isRunning
        self.hasUnread = hasUnread
        titleLabel = PassthroughLabel(
            text: title,
            font: AthenalFont.serif(size: 13),
            color: isSelected ? AthenalColor.text : AthenalColor.textSecondary,
        )
        runnerLabel = PassthroughLabel(
            text: runnerName,
            font: AthenalFont.mono(size: 9),
            color: AthenalColor.muted,
            alignment: .right,
        )
        super.init(frame: .zero)
        self.isSelected = isSelected
        accentColor = AthenalAccentPalette.color(for: accent)
        runnerLabel.textColor = accentColor ?? AthenalColor.muted
        addSubview(titleLabel)
        addSubview(runnerLabel)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        let statusText = isRunning ? L10n.tr("running") : L10n.tr("exited")
        let baseLabel = L10n.fmt("Session %@, %@, %@", title, statusText, runnerName)
        setAccessibilityLabel(hasUnread ? L10n.fmt("%@, unread", baseLabel) : baseLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func accessibilityPerformPress() -> Bool {
        onSelect?()
        return true
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        let move = NSMenuItem(
            title: L10n.tr("Move to Current Screen"),
            action: #selector(moveToCurrentScreenPressed),
            keyEquivalent: "",
        )
        move.target = self
        move.isEnabled = canMoveToCurrentScreen
        menu.addItem(move)
        menu.addItem(.separator())
        let rename = NSMenuItem(
            title: L10n.tr("Rename Session…"),
            action: #selector(renamePressed),
            keyEquivalent: "",
        )
        rename.target = self
        menu.addItem(rename)
        return menu
    }

    @objc private func moveToCurrentScreenPressed() {
        onMoveToCurrentScreen?()
    }

    @objc private func renamePressed() {
        onRename?()
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            dragStartPoint = nil
            isDragging = false
            didDrag = true
            onRename?()
            return
        }
        dragStartPoint = convert(event.locationInWindow, from: nil)
        isDragging = false
        didDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard !isDragging, let dragStartPoint else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard hypot(point.x - dragStartPoint.x, point.y - dragStartPoint.y) >= 4 else { return }
        isDragging = true
        didDrag = true

        let item = NSPasteboardItem()
        item.setString(
            "\(workspaceID.uuidString)|\(sessionID)",
            forType: .athenalSidebarSession,
        )
        let draggingItem = NSDraggingItem(pasteboardWriter: item)
        let snapshot = NSImage(size: bounds.size)
        snapshot.lockFocus()
        draw(bounds)
        snapshot.unlockFocus()
        draggingItem.setDraggingFrame(bounds, contents: snapshot)
        beginDraggingSession(with: [draggingItem], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        if !didDrag {
            onSelect?()
        }
        dragStartPoint = nil
        isDragging = false
    }

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext,
    ) -> NSDragOperation {
        context == .withinApplication ? .move : []
    }

    func draggingSession(
        _ session: NSDraggingSession,
        endedAt screenPoint: NSPoint,
        operation: NSDragOperation,
    ) {
        dragStartPoint = nil
        isDragging = false
    }

    override func layout() {
        super.layout()
        let rowHeight = bounds.height
        runnerLabel.sizeToFit()
        let runnerWidth = min(runnerLabel.frame.width, 46)
        runnerLabel.frame = NSRect(
            x: bounds.width - runnerWidth - 8,
            y: (rowHeight - runnerLabel.frame.height) / 2 + SidebarRowOptics.sessionMonoLabel,
            width: runnerWidth,
            height: runnerLabel.frame.height,
        )
        titleLabel.sizeToFit()
        let titleX: CGFloat = 56
        titleLabel.frame = NSRect(
            x: titleX,
            y: (rowHeight - titleLabel.frame.height) / 2 + SidebarRowOptics.sessionTitle,
            width: max(0, runnerLabel.frame.minX - titleX - 6),
            height: titleLabel.frame.height,
        )
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if hasUnread {
            let unreadDot = NSRect(x: 33, y: (bounds.height - 5) / 2, width: 5, height: 5)
            AthenalColor.text.setFill()
            NSBezierPath(ovalIn: unreadDot).fill()
        }
        let dot = NSRect(x: 44, y: (bounds.height - 6) / 2, width: 6, height: 6)
        (isRunning ? AthenalColor.ok : AthenalColor.muted).setFill()
        NSBezierPath(ovalIn: dot).fill()
    }
}

@MainActor
final class SidebarView: NSView {
    var onSelectWorkspace: ((UUID) -> Void)?
    var onToggleWorkspace: ((UUID) -> Void)?
    var onSelectScreen: ((UUID) -> Void)?
    var onToggleScreen: ((UUID) -> Void)?
    var onSelectSession: ((String, UUID?) -> Void)?
    var onNewWorkspace: (() -> Void)?
    var onRenameWorkspace: ((UUID) -> Void)?
    var onDeleteWorkspace: ((UUID) -> Void)?
    var onNewSession: ((UUID) -> Void)?
    var onRenameSession: ((String) -> Void)?
    var onRenameScreen: ((UUID) -> Void)?
    var onMoveSession: ((String, UUID, UUID) -> Void)?
    var onMoveSessionToCurrentScreen: ((String, UUID) -> Void)?

    private let headerLabel = PassthroughLabel(
        text: L10n.tr("WORKSPACES"),
        font: AthenalFont.mono(size: 10, weight: .medium),
        color: AthenalColor.muted,
    )
    private let addButton = athenalSymbolButton(
        symbol: "plus",
        accessibilityLabel: L10n.tr("New workspace"),
        target: nil,
        action: #selector(SidebarView.addWorkspacePressed),
    )
    private let scrollView = NSScrollView()
    private let documentView = FlippedView()
    private let footerDot = SidebarDotView()
    private let footerLabel = PassthroughLabel(
        text: L10n.tr("Session Host online"),
        font: AthenalFont.mono(size: 10),
        color: AthenalColor.muted,
    )
    private var rows: [NSView] = []
    private var items: [SidebarWorkspaceItem] = []
    private var selectedWorkspaceID: UUID?
    private var selectedScreenID: UUID?
    private var activeSessionID: String?
    private var hostConnected = true

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addButton.target = self
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.documentView = documentView
        addSubview(headerLabel)
        addSubview(addButton)
        addSubview(scrollView)
        addSubview(footerDot)
        addSubview(footerLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func addWorkspacePressed() {
        onNewWorkspace?()
    }

    func configure(
        workspaces: [SidebarWorkspaceItem],
        selectedWorkspaceID: UUID?,
        selectedScreenID: UUID?,
        activeSessionID: String?,
        hostConnected: Bool,
    ) {
        guard
            workspaces != items
                || selectedWorkspaceID != self.selectedWorkspaceID
                || selectedScreenID != self.selectedScreenID
                || activeSessionID != self.activeSessionID
                || hostConnected != self.hostConnected
        else { return }
        items = workspaces
        self.selectedWorkspaceID = selectedWorkspaceID
        self.selectedScreenID = selectedScreenID
        self.activeSessionID = activeSessionID
        self.hostConnected = hostConnected
        footerLabel.stringValue = hostConnected
            ? L10n.tr("Session Host online")
            : L10n.tr("Session Host offline")
        footerDot.isOnline = hostConnected
        rebuildRows()
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    private func rebuildRows() {
        for row in rows {
            row.removeFromSuperview()
        }
        rows.removeAll()

        for workspace in items {
            let workspaceSelected = workspace.id == selectedWorkspaceID
            let currentTargetScreen = workspaceSelected
                ? workspace.screens.first(where: { !$0.isBackground && $0.id == selectedScreenID })
                : nil
            let workspaceRow = SidebarWorkspaceRowView(
                workspaceID: workspace.id,
                name: workspace.name,
                count: workspace.screens.filter { !$0.isBackground }.count,
                isExpanded: workspace.isExpanded,
                isSelected: workspaceSelected,
            )
            workspaceRow.onSelect = { [weak self] in self?.onSelectWorkspace?(workspace.id) }
            workspaceRow.onToggle = { [weak self] in self?.onToggleWorkspace?(workspace.id) }
            workspaceRow.onRename = { [weak self] in self?.onRenameWorkspace?(workspace.id) }
            workspaceRow.onNewSession = { [weak self] in self?.onNewSession?(workspace.id) }
            workspaceRow.onDelete = { [weak self] in self?.onDeleteWorkspace?(workspace.id) }
            documentView.addSubview(workspaceRow)
            rows.append(workspaceRow)

            guard workspace.isExpanded else { continue }
            for screen in workspace.screens {
                let screenSelected = workspaceSelected
                    && screen.id != nil
                    && screen.id == selectedScreenID
                let screenRow = SidebarScreenRowView(
                    screenID: screen.id,
                    workspaceID: workspace.id,
                    title: screen.title,
                    sessionCount: screen.sessions.count,
                    isExpanded: screen.isExpanded,
                    isSelected: screenSelected,
                    accent: screen.accent,
                    isBackground: screen.isBackground,
                )
                if let screenID = screen.id {
                    screenRow.onSelect = { [weak self] in self?.onSelectScreen?(screenID) }
                    screenRow.onToggle = { [weak self] in self?.onToggleScreen?(screenID) }
                    screenRow.onRename = { [weak self] in self?.onRenameScreen?(screenID) }
                    screenRow.onDropSession = { [weak self] sessionID in
                        self?.onMoveSession?(sessionID, screenID, workspace.id)
                    }
                }
                documentView.addSubview(screenRow)
                rows.append(screenRow)

                guard screen.isExpanded else { continue }
                for session in screen.sessions {
                    let sessionRow = SidebarSessionRowView(
                        workspaceID: workspace.id,
                        sessionID: session.id,
                        title: session.title,
                        isRunning: session.isRunning,
                        runnerName: session.runnerName,
                        hasUnread: session.hasUnread,
                        accent: session.accent,
                        isSelected: screenSelected && activeSessionID == session.id,
                    )
                    sessionRow.onSelect = { [weak self] in
                        self?.onSelectSession?(session.id, screen.id)
                    }
                    sessionRow.onRename = { [weak self] in self?.onRenameSession?(session.id) }
                    sessionRow.canMoveToCurrentScreen = currentTargetScreen != nil
                        && !(currentTargetScreen?.sessions.contains(where: { $0.id == session.id }) ?? true)
                    sessionRow.onMoveToCurrentScreen = { [weak self] in
                        self?.onMoveSessionToCurrentScreen?(session.id, workspace.id)
                    }
                    documentView.addSubview(sessionRow)
                    rows.append(sessionRow)
                }
            }
        }

        var y: CGFloat = 0
        let width = max(1, bounds.width)
        for row in rows {
            let height: CGFloat
            if row is SidebarWorkspaceRowView {
                height = AthenalMetrics.workspaceRowHeight
            } else if row is SidebarScreenRowView {
                height = AthenalMetrics.screenRowHeight
            } else {
                height = AthenalMetrics.sessionRowHeight
            }
            row.frame = NSRect(x: 0, y: y, width: width, height: height)
            y += height
        }
        documentView.frame = NSRect(x: 0, y: 0, width: width, height: max(y, 1))
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        let height = bounds.height
        headerLabel.sizeToFit()
        headerLabel.frame = NSRect(
            x: 12,
            y: (AthenalMetrics.sidebarHeaderHeight - headerLabel.frame.height) / 2,
            width: headerLabel.frame.width,
            height: headerLabel.frame.height,
        )
        addButton.frame = NSRect(
            x: width - 30,
            y: (AthenalMetrics.sidebarHeaderHeight - 24) / 2,
            width: 24,
            height: 24,
        )
        let footerY = height - AthenalMetrics.sidebarFooterHeight
        scrollView.frame = NSRect(
            x: 0,
            y: AthenalMetrics.sidebarHeaderHeight,
            width: width,
            height: max(0, footerY - AthenalMetrics.sidebarHeaderHeight),
        )
        footerDot.frame = NSRect(x: 13, y: footerY + (AthenalMetrics.sidebarFooterHeight - 6) / 2, width: 6, height: 6)
        footerLabel.sizeToFit()
        // Match the status bar's optical centering for its mono labels.
        let footerTextOffset: CGFloat = -2.5
        footerLabel.frame = NSRect(
            x: 25,
            y: footerY + (AthenalMetrics.sidebarFooterHeight - footerLabel.frame.height) / 2 + footerTextOffset,
            width: max(0, width - 34),
            height: footerLabel.frame.height,
        )
        let documentWidth = max(1, scrollView.contentView.bounds.width)
        var y: CGFloat = 0
        for row in rows {
            let rowHeight = row.frame.height
            row.frame = NSRect(x: 0, y: y, width: documentWidth, height: rowHeight)
            y += rowHeight
        }
        documentView.frame = NSRect(x: 0, y: 0, width: documentWidth, height: max(y, 1))
    }

    override func draw(_ dirtyRect: NSRect) {
        AthenalColor.background.setFill()
        bounds.fill()
        AthenalColor.hairline.setFill()
        NSRect(x: bounds.width - 1, y: 0, width: 1, height: bounds.height).fill()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

@MainActor
final class SidebarDotView: NSView {
    override var isFlipped: Bool { true }

    var isOnline = true {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        (isOnline ? AthenalColor.ok : AthenalColor.warning).setFill()
        NSBezierPath(ovalIn: bounds.insetBy(dx: 2, dy: 2)).fill()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}
