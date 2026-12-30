import AppKit
import AthenalCore

extension NSPasteboard.PasteboardType {
    static let athenalPane = NSPasteboard.PasteboardType("app.athenal.pane")
}

enum PaneDropZone: Equatable {
    case swap
    case above
    case below
    case left
    case right
}

@MainActor
final class PaneHeaderView: NSView, NSDraggingSource {
    let paneID: UUID
    let screenID: UUID
    private let allowsDrag: Bool
    private var title: String
    private var isFocused: Bool
    private var accent: AthenalRunnerAccent?
    var onFocus: (() -> Void)?
    var onClose: (() -> Void)?
    var onRename: (() -> Void)?

    private var hovered = false
    private var trackingArea: NSTrackingArea?
    private var dragStartPoint: NSPoint?
    private var isDragging = false

    override var isFlipped: Bool { true }

    init(
        paneID: UUID,
        screenID: UUID,
        title: String,
        isFocused: Bool,
        allowsDrag: Bool,
        accent: AthenalRunnerAccent? = nil,
    ) {
        self.paneID = paneID
        self.screenID = screenID
        self.title = title
        self.isFocused = isFocused
        self.allowsDrag = allowsDrag
        self.accent = accent
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(L10n.fmt("Pane: %@", title))
        setAccessibilityHelp(L10n.tr("Focus this terminal pane"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(title: String, isFocused: Bool, accent: AthenalRunnerAccent?) {
        self.title = title
        self.isFocused = isFocused
        self.accent = accent
        setAccessibilityLabel(L10n.fmt("Pane: %@", title))
        needsDisplay = true
    }

    private var closeButtonRect: NSRect {
        NSRect(x: bounds.width - 24, y: (bounds.height - 16) / 2, width: 16, height: 16)
    }

    func containsCloseButton(windowPoint: NSPoint) -> Bool {
        guard isFocused || hovered else { return false }
        let point = convert(windowPoint, from: nil)
        return closeButtonRect.insetBy(dx: -4, dy: -4).contains(point)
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
        ((isFocused ? accentColor?.withAlphaComponent(0.18) : nil) ?? (isFocused ? AthenalColor.selected : AthenalColor.surfaceMuted)).setFill()
        bounds.fill()

        if let accentColor {
            (isFocused ? accentColor : accentColor.withAlphaComponent(0.55)).setFill()
            NSRect(x: 0, y: 0, width: bounds.width, height: isFocused ? 2 : 1).fill()
        } else if isFocused {
            AthenalColor.text.setFill()
            NSRect(x: 0, y: 0, width: bounds.width, height: 2).fill()
        }
        AthenalColor.hairline.setFill()
        NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [
            .font: AthenalFont.serif(size: 12, weight: isFocused ? .medium : .regular),
            .foregroundColor: isFocused ? AthenalColor.text : AthenalColor.textSecondary,
            .paragraphStyle: paragraph,
        ]
        let titleRect = NSRect(
            x: 10,
            y: (bounds.height - 16) / 2,
            width: max(0, bounds.width - 36),
            height: 16,
        )
        (title as NSString).draw(in: titleRect, withAttributes: attributes)

        if isFocused || hovered {
            let closeRect = closeButtonRect
            let path = NSBezierPath()
            path.lineWidth = 1.2
            path.lineCapStyle = .round
            let inset: CGFloat = 3.2
            path.move(to: NSPoint(x: closeRect.midX - inset, y: closeRect.midY - inset))
            path.line(to: NSPoint(x: closeRect.midX + inset, y: closeRect.midY + inset))
            path.move(to: NSPoint(x: closeRect.midX + inset, y: closeRect.midY - inset))
            path.line(to: NSPoint(x: closeRect.midX - inset, y: closeRect.midY + inset))
            AthenalColor.textSecondary.setStroke()
            path.stroke()
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if (isFocused || hovered), closeButtonRect.insetBy(dx: -4, dy: -4).contains(point) {
            onClose?()
        } else if event.clickCount == 2 {
            onRename?()
        } else {
            onFocus?()
            if allowsDrag {
                dragStartPoint = point
                isDragging = false
            }
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard allowsDrag, !isDragging, let dragStartPoint else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard hypot(point.x - dragStartPoint.x, point.y - dragStartPoint.y) >= 4 else { return }
        isDragging = true

        let item = NSPasteboardItem()
        item.setString("\(screenID.uuidString)|\(paneID.uuidString)", forType: .athenalPane)
        let draggingItem = NSDraggingItem(pasteboardWriter: item)
        let snapshot = NSImage(size: bounds.size)
        snapshot.lockFocus()
        draw(bounds)
        snapshot.unlockFocus()
        draggingItem.setDraggingFrame(bounds, contents: snapshot)
        beginDraggingSession(with: [draggingItem], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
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

    override func accessibilityPerformPress() -> Bool {
        onFocus?()
        return true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

@MainActor
final class PaneDropOverlayView: NSView {
    var zone: PaneDropZone? {
        didSet { needsDisplay = true }
    }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let zone else { return }
        let targetRect: NSRect
        switch zone {
        case .swap:
            targetRect = bounds
        case .above:
            targetRect = NSRect(x: 0, y: 0, width: bounds.width, height: bounds.height / 2)
        case .below:
            targetRect = NSRect(x: 0, y: bounds.height / 2, width: bounds.width, height: bounds.height / 2)
        case .left:
            targetRect = NSRect(x: 0, y: 0, width: bounds.width / 2, height: bounds.height)
        case .right:
            targetRect = NSRect(x: bounds.width / 2, y: 0, width: bounds.width / 2, height: bounds.height)
        }
        AthenalColor.text.withAlphaComponent(0.12).setFill()
        targetRect.fill()
        AthenalColor.text.setStroke()
        let border = NSBezierPath(rect: targetRect.insetBy(dx: 1, dy: 1))
        border.lineWidth = 2
        border.stroke()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

@MainActor
final class PaneHostView: NSView {
    let paneID: UUID
    let screenID: UUID
    let controller: TerminalPaneController
    private let header: PaneHeaderView?
    var onFocus: (() -> Void)?
    var onClose: (() -> Void)?
    var onRename: (() -> Void)?
    var onDropPane: ((UUID, PaneDropZone) -> Void)?
    private let dropOverlay = PaneDropOverlayView()
    private var activeDropZone: PaneDropZone?

    override var isFlipped: Bool { true }

    init(
        pane: AthenalPane,
        screenID: UUID,
        title: String,
        isFocused: Bool,
        showsHeader: Bool,
        accent: AthenalRunnerAccent? = nil,
        controller: TerminalPaneController,
    ) {
        self.paneID = pane.id
        self.screenID = screenID
        self.controller = controller

        if showsHeader {
            let header = PaneHeaderView(
                paneID: pane.id,
                screenID: screenID,
                title: title,
                isFocused: isFocused,
                allowsDrag: true,
                accent: accent,
            )
            self.header = header
        } else {
            header = nil
        }
        super.init(frame: .zero)

        if let header {
            header.onFocus = { [weak self] in self?.onFocus?() }
            header.onClose = { [weak self] in self?.onClose?() }
            header.onRename = { [weak self] in self?.onRename?() }
            addSubview(header)
        }
        controller.view.translatesAutoresizingMaskIntoConstraints = true
        addSubview(controller.view)
        dropOverlay.isHidden = true
        addSubview(dropOverlay)
        registerForDraggedTypes([.athenalPane])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(title: String, isFocused: Bool, accent: AthenalRunnerAccent?) {
        header?.update(title: title, isFocused: isFocused, accent: accent)
    }

    func containsCloseButton(windowPoint: NSPoint) -> Bool {
        header?.containsCloseButton(windowPoint: windowPoint) ?? false
    }

    private func draggedPaneID(from sender: NSDraggingInfo) -> UUID? {
        guard let payload = sender.draggingPasteboard.string(forType: .athenalPane) else { return nil }
        let parts = payload.split(separator: "|")
        guard parts.count == 2,
              let draggedScreenID = UUID(uuidString: String(parts[0])),
              draggedScreenID == screenID,
              let draggedPaneID = UUID(uuidString: String(parts[1])),
              draggedPaneID != paneID
        else { return nil }
        return draggedPaneID
    }

    private func dropZone(for sender: NSDraggingInfo) -> PaneDropZone {
        let point = convert(sender.draggingLocation, from: nil)
        guard bounds.width > 0, bounds.height > 0 else { return .swap }
        let nx = min(1, max(0, point.x / bounds.width))
        let ny = min(1, max(0, point.y / bounds.height))
        let candidates: [(PaneDropZone, CGFloat)] = [
            (.left, nx),
            (.right, 1 - nx),
            (.above, ny),
            (.below, 1 - ny),
        ]
        guard let nearest = candidates.min(by: { $0.1 < $1.1 }), nearest.1 <= 0.3 else {
            return .swap
        }
        return nearest.0
    }

    private func setDropTarget(_ zone: PaneDropZone?) {
        guard activeDropZone != zone else { return }
        activeDropZone = zone
        dropOverlay.zone = zone
        dropOverlay.isHidden = zone == nil
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard draggedPaneID(from: sender) != nil else {
            setDropTarget(nil)
            return []
        }
        setDropTarget(dropZone(for: sender))
        return .move
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard draggedPaneID(from: sender) != nil else {
            setDropTarget(nil)
            return []
        }
        setDropTarget(dropZone(for: sender))
        return .move
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        setDropTarget(nil)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        draggedPaneID(from: sender) != nil
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let source = draggedPaneID(from: sender) else {
            setDropTarget(nil)
            return false
        }
        let zone = dropZone(for: sender)
        setDropTarget(nil)
        onDropPane?(source, zone)
        return true
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        setDropTarget(nil)
    }

    override func layout() {
        super.layout()
        var top: CGFloat = 0
        if let header {
            header.frame = NSRect(
                x: 0,
                y: 0,
                width: bounds.width,
                height: AthenalMetrics.paneHeaderHeight,
            )
            top = header.frame.height
        }
        controller.view.frame = NSRect(
            x: 0,
            y: top,
            width: bounds.width,
            height: max(0, bounds.height - top),
        )
        dropOverlay.frame = bounds
    }
}

@MainActor
final class SplitDividerView: NSView {
    private let axis: AthenalSplitAxis
    private weak var splitView: SplitNodeView?
    private var dragStartPoint: NSPoint?
    private var dragStartRatio: CGFloat = 0.5

    override var isFlipped: Bool { true }

    init(axis: AthenalSplitAxis, splitView: SplitNodeView?) {
        self.axis = axis
        self.splitView = splitView
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func attach(to splitView: SplitNodeView) {
        self.splitView = splitView
    }

    override func resetCursorRects() {
        addCursorRect(
            bounds,
            cursor: axis == .horizontal ? .resizeLeftRight : .resizeUpDown,
        )
    }

    override func draw(_ dirtyRect: NSRect) {
        AthenalColor.hairline.setFill()
        if axis == .horizontal {
            NSRect(x: bounds.midX.rounded(.down), y: 0, width: 1, height: bounds.height).fill()
        } else {
            NSRect(x: 0, y: bounds.midY.rounded(.down), width: bounds.width, height: 1).fill()
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard let splitView else { return }
        dragStartPoint = splitView.convert(event.locationInWindow, from: nil)
        dragStartRatio = splitView.ratio
    }

    override func mouseDragged(with event: NSEvent) {
        guard let splitView, let dragStartPoint else { return }
        let current = splitView.convert(event.locationInWindow, from: nil)
        let available = splitView.availableLength
        guard available > 0 else { return }
        let delta = axis == .horizontal
            ? current.x - dragStartPoint.x
            : current.y - dragStartPoint.y
        splitView.setRatioFromDrag(dragStartRatio + delta / available)
    }

    override func mouseUp(with event: NSEvent) {
        dragStartPoint = nil
        splitView?.commitRatio()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

@MainActor
final class SplitNodeView: NSView {
    static let dividerThickness: CGFloat = 7

    let splitID: UUID
    let axis: AthenalSplitAxis
    private(set) var ratio: CGFloat
    private let firstView: NSView
    private let secondView: NSView
    private let divider: SplitDividerView
    var onRatioCommitted: ((Double) -> Void)?

    override var isFlipped: Bool { true }

    init(
        splitID: UUID,
        axis: AthenalSplitAxis,
        ratio: Double,
        firstView: NSView,
        secondView: NSView,
    ) {
        self.splitID = splitID
        self.axis = axis
        self.ratio = CGFloat(ratio)
        self.firstView = firstView
        self.secondView = secondView
        self.divider = SplitDividerView(axis: axis, splitView: nil)
        super.init(frame: .zero)
        divider.attach(to: self)
        addSubview(firstView)
        addSubview(divider)
        addSubview(secondView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var availableLength: CGFloat {
        axis == .horizontal
            ? bounds.width - Self.dividerThickness
            : bounds.height - Self.dividerThickness
    }

    func setRatioFromDrag(_ newRatio: CGFloat) {
        ratio = clamped(newRatio)
        needsLayout = true
    }

    func commitRatio() {
        onRatioCommitted?(Double(ratio))
    }

    private func clamped(_ newRatio: CGFloat) -> CGFloat {
        let available = availableLength
        guard available > 1 else { return 0.5 }
        let minimum = min(0.45, max(0.05, 80 / available))
        return min(max(newRatio, minimum), 1 - minimum)
    }

    override func layout() {
        super.layout()
        ratio = clamped(ratio)
        let thickness = Self.dividerThickness
        let available = availableLength

        if axis == .horizontal {
            let firstLength = (available * ratio).rounded()
            firstView.frame = NSRect(x: 0, y: 0, width: firstLength, height: bounds.height)
            divider.frame = NSRect(x: firstLength, y: 0, width: thickness, height: bounds.height)
            secondView.frame = NSRect(
                x: firstLength + thickness,
                y: 0,
                width: max(0, available - firstLength),
                height: bounds.height,
            )
        } else {
            let firstLength = (available * ratio).rounded()
            firstView.frame = NSRect(x: 0, y: 0, width: bounds.width, height: firstLength)
            divider.frame = NSRect(x: 0, y: firstLength, width: bounds.width, height: thickness)
            secondView.frame = NSRect(
                x: 0,
                y: firstLength + thickness,
                width: bounds.width,
                height: max(0, available - firstLength),
            )
        }
        divider.needsDisplay = true
    }
}

@MainActor
enum SplitLayoutBuilder {
    static func build(
        node: AthenalLayoutNode,
        paneViews: [UUID: PaneHostView],
        onRatioCommitted: @escaping (UUID, Double) -> Void,
    ) -> NSView? {
        switch node {
        case let .pane(paneID):
            return paneViews[paneID]
        case let .split(splitID, axis, ratio, firstNode, secondNode):
            guard let first = build(node: firstNode, paneViews: paneViews, onRatioCommitted: onRatioCommitted),
                  let second = build(node: secondNode, paneViews: paneViews, onRatioCommitted: onRatioCommitted)
            else {
                return nil
            }
            let split = SplitNodeView(
                splitID: splitID,
                axis: axis,
                ratio: ratio,
                firstView: first,
                secondView: second,
            )
            split.onRatioCommitted = { newRatio in
                onRatioCommitted(splitID, newRatio)
            }
            return split
        }
    }
}
