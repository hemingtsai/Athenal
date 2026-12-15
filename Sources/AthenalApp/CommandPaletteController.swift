import AppKit

@MainActor
struct PaletteItem {
    let title: String
    let detail: String
    let searchText: String
    let perform: () -> Void

    init(title: String, detail: String = "", keywords: String = "", perform: @escaping () -> Void) {
        self.title = title
        self.detail = detail
        searchText = "\(title) \(detail) \(keywords)".lowercased()
        self.perform = perform
    }
}

@MainActor
private final class PalettePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
private final class PaletteTableView: NSTableView {
    override var acceptsFirstResponder: Bool { false }
}

@MainActor
private final class PaletteContentView: FlippedView {
    override func draw(_ dirtyRect: NSRect) {
        AthenalColor.background.setFill()
        bounds.fill()
        AthenalColor.hairline.setStroke()
        let border = NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5))
        border.lineWidth = 1
        border.stroke()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

@MainActor
private final class PaletteItemCell: NSTableCellView {
    private var titleText = ""
    private var detailText = ""
    private var isSelectedRow = false

    override var isFlipped: Bool { true }

    func configure(title: String, detail: String, isSelected: Bool) {
        if titleText != title || detailText != detail {
            titleText = title
            detailText = detail
            setAccessibilityLabel(detail.isEmpty ? title : L10n.fmt("%@, %@", title, detail))
        }
        if isSelectedRow != isSelected {
            isSelectedRow = isSelected
            needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        if isSelectedRow {
            AthenalColor.selected.setFill()
            bounds.fill()
        }

        let titleFont = AthenalFont.serif(size: 13, weight: isSelectedRow ? .medium : .regular)
        let detailFont = AthenalFont.mono(size: 11)
        let detailAttributes: [NSAttributedString.Key: Any] = [
            .font: detailFont,
            .foregroundColor: AthenalColor.textSecondary,
        ]
        let detailWidth = detailText.isEmpty
            ? 0
            : min(
                ceil((detailText as NSString).size(withAttributes: detailAttributes).width),
                bounds.width * 0.5,
            )
        let detailRect = NSRect(
            x: bounds.width - 14 - detailWidth,
            y: (bounds.height - 16) / 2,
            width: detailWidth,
            height: 16,
        )
        if !detailText.isEmpty {
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .right
            paragraph.lineBreakMode = .byTruncatingTail
            let attributes: [NSAttributedString.Key: Any] = [
                .font: detailFont,
                .foregroundColor: AthenalColor.textSecondary,
                .paragraphStyle: paragraph,
            ]
            (detailText as NSString).draw(in: detailRect, withAttributes: attributes)
        }

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let titleAttributes: [NSAttributedString.Key: Any] = [
            .font: titleFont,
            .foregroundColor: AthenalColor.text,
            .paragraphStyle: paragraph,
        ]
        let titleRect = NSRect(
            x: 14,
            y: (bounds.height - 18) / 2,
            width: max(0, detailRect.minX - 14 - 12),
            height: 18,
        )
        (titleText as NSString).draw(in: titleRect, withAttributes: titleAttributes)
    }
}

@MainActor
final class CommandPaletteController: NSWindowController, NSWindowDelegate,
    NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate
{
    private let contentView = PaletteContentView(frame: NSRect(x: 0, y: 0, width: 560, height: 380))
    private let searchField = NSTextField()
    private let searchHairline = HairlineView()
    private let tableView = PaletteTableView()
    private let scrollView = NSScrollView()
    private let emptyLabel = PassthroughLabel(
        text: L10n.tr("No matches"),
        font: AthenalFont.serif(size: 13),
        color: AthenalColor.textSecondary,
        alignment: .center,
    )
    private let footerHairline = HairlineView()
    private let footerLabel = PassthroughLabel(
        text: L10n.tr("↑↓ Navigate    ↩ Open    ⎋ Close"),
        font: AthenalFont.mono(size: 10),
        color: AthenalColor.muted,
        alignment: .right,
    )
    private var allItems: [PaletteItem] = []
    private var filteredItems: [PaletteItem] = []
    private var keyMonitor: Any?
    private weak var parentWindow: NSWindow?
    private var isClosing = false
    private var isPresenting = false

    init() {
        let panel = PalettePanel(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 380),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false,
        )
        super.init(window: panel)

        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.isMovableByWindowBackground = false
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = true
        panel.collectionBehavior = [.transient, .ignoresCycle]
        panel.isExcludedFromWindowsMenu = true
        panel.contentView = contentView
        panel.delegate = self

        searchField.isBordered = false
        searchField.isBezeled = false
        searchField.drawsBackground = false
        searchField.focusRingType = .none
        searchField.font = AthenalFont.serif(size: 15)
        searchField.textColor = AthenalColor.text
        searchField.delegate = self
        searchField.usesSingleLineMode = true
        searchField.cell?.truncatesLastVisibleLine = true
        searchField.setAccessibilityLabel(L10n.tr("Search"))
        searchField.frame = NSRect(x: 16, y: 10, width: 528, height: 28)

        searchHairline.frame = NSRect(x: 0, y: 46, width: 560, height: 1)

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("palette"))
        column.resizingMask = .autoresizingMask
        column.width = 552
        tableView.addTableColumn(column)
        tableView.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        tableView.headerView = nil
        tableView.rowHeight = 32
        tableView.intercellSpacing = .zero
        tableView.backgroundColor = .clear
        tableView.focusRingType = .none
        tableView.selectionHighlightStyle = .none
        tableView.allowsMultipleSelection = false
        tableView.allowsEmptySelection = true
        tableView.usesAlternatingRowBackgroundColors = false
        tableView.gridStyleMask = []
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.doubleAction = #selector(executeSelected)
        if #available(macOS 11.0, *) {
            tableView.style = .plain
        }
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.frame = NSRect(x: 0, y: 47, width: 560, height: 305)

        emptyLabel.frame = NSRect(x: 16, y: 180, width: 528, height: 18)
        emptyLabel.isHidden = true

        footerHairline.frame = NSRect(x: 0, y: 352, width: 560, height: 1)
        footerLabel.frame = NSRect(x: 16, y: 359, width: 528, height: 14)

        contentView.addSubview(searchField)
        contentView.addSubview(searchHairline)
        contentView.addSubview(scrollView)
        contentView.addSubview(emptyLabel)
        contentView.addSubview(footerHairline)
        contentView.addSubview(footerLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func present(items: [PaletteItem], placeholder: String, parent: NSWindow) {
        if parentWindow != nil {
            closePalette()
        }
        allItems = items
        filteredItems = items
        searchField.placeholderString = placeholder
        searchField.stringValue = ""
        emptyLabel.isHidden = true
        isPresenting = true
        parentWindow = parent

        applyFilter()
        positionPanel(relativeTo: parent)
        window?.delegate = self
        parent.addChildWindow(window!, ordered: .above)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeFirstResponder(searchField)
        searchField.currentEditor()?.selectAll(nil)
        installKeyMonitor()
        isPresenting = false
    }

    func closePalette() {
        guard !isClosing else { return }
        isClosing = true
        removeKeyMonitor()
        window?.delegate = nil
        if let parentWindow {
            parentWindow.removeChildWindow(window!)
        }
        window?.orderOut(nil)
        parentWindow?.makeKey()
        parentWindow = nil
        isClosing = false
    }

    private func positionPanel(relativeTo parent: NSWindow) {
        guard let panel = window else { return }
        let parentFrame = parent.frame
        var origin = NSPoint(
            x: parentFrame.midX - panel.frame.width / 2,
            y: parentFrame.maxY - panel.frame.height - 150,
        )
        if let screen = NSScreen.screens.first(where: { $0.frame.intersects(parentFrame) })
            ?? NSScreen.main
        {
            let visible = screen.visibleFrame
            origin.x = max(visible.minX + 12, min(origin.x, visible.maxX - panel.frame.width - 12))
            origin.y = max(visible.minY + 12, min(origin.y, visible.maxY - panel.frame.height - 12))
        }
        panel.setFrameOrigin(origin)
    }

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            let consumed = MainActor.assumeIsolated {
                self?.handleKeyDown(event) ?? false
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

    private func handleKeyDown(_ event: NSEvent) -> Bool {
        guard let panel = window, event.window === panel else { return false }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        switch event.keyCode {
        case 53:
            guard flags.isEmpty else { return false }
            closePalette()
            return true
        case 36, 76:
            executeSelected()
            return true
        case 125:
            moveSelection(by: 1)
            return true
        case 126:
            moveSelection(by: -1)
            return true
        case 115:
            selectRow(0)
            return true
        case 119:
            guard !filteredItems.isEmpty else { return true }
            selectRow(filteredItems.count - 1)
            return true
        default:
            return false
        }
    }

    @objc private func executeSelected() {
        let row = tableView.selectedRow
        guard row >= 0, row < filteredItems.count else { return }
        let item = filteredItems[row]
        closePalette()
        item.perform()
    }

    private func selectRow(_ row: Int) {
        guard !filteredItems.isEmpty else { return }
        let clamped = min(max(row, 0), filteredItems.count - 1)
        tableView.selectRowIndexes(IndexSet(integer: clamped), byExtendingSelection: false)
        tableView.scrollRowToVisible(clamped)
        refreshVisibleSelection()
    }

    private func moveSelection(by delta: Int) {
        guard !filteredItems.isEmpty else { return }
        let current = tableView.selectedRow >= 0 ? tableView.selectedRow : (delta > 0 ? -1 : 0)
        selectRow(current + delta)
    }

    private func applyFilter() {
        let tokens = searchField.stringValue
            .lowercased()
            .split(whereSeparator: { $0.isWhitespace })
        if tokens.isEmpty {
            filteredItems = allItems
        } else {
            filteredItems = allItems.filter { item in
                tokens.allSatisfy { item.searchText.contains($0) }
            }
        }
        tableView.reloadData()
        emptyLabel.isHidden = !filteredItems.isEmpty
        if filteredItems.isEmpty {
            tableView.deselectAll(nil)
        } else {
            tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            tableView.scrollRowToVisible(0)
            refreshVisibleSelection()
        }
    }

    private func refreshVisibleSelection() {
        guard let table = scrollView.documentView as? NSTableView else { return }
        let selected = table.selectedRow
        for row in 0 ..< filteredItems.count {
            guard let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? PaletteItemCell else {
                continue
            }
            cell.configure(
                title: filteredItems[row].title,
                detail: filteredItems[row].detail,
                isSelected: row == selected,
            )
        }
    }

    // MARK: - Table

    func numberOfRows(in tableView: NSTableView) -> Int {
        filteredItems.count
    }

    func tableView(_ tableView: NSTableView, viewFor _: NSTableColumn?, row: Int) -> NSView? {
        let identifier = NSUserInterfaceItemIdentifier("PaletteItemCell")
        let cell: PaletteItemCell
        if let reusable = tableView.makeView(withIdentifier: identifier, owner: self) as? PaletteItemCell {
            cell = reusable
        } else {
            cell = PaletteItemCell()
            cell.identifier = identifier
        }
        let item = filteredItems[row]
        cell.configure(
            title: item.title,
            detail: item.detail,
            isSelected: row == tableView.selectedRow,
        )
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        refreshVisibleSelection()
    }

    // MARK: - Search field

    func controlTextDidChange(_ obj: Notification) {
        applyFilter()
    }

    // MARK: - Window delegate

    func windowDidResignKey(_ notification: Notification) {
        guard !isPresenting, !isClosing else { return }
        closePalette()
    }

    func windowWillClose(_ notification: Notification) {
        removeKeyMonitor()
    }
}
