import AppKit

/// Shared grid for the Settings forms. Keeping labels and controls on the same
/// columns across General, Profiles, and Runners makes switching pages feel
/// consistent and leaves enough room for the English labels.
enum SettingsLayout {
    static let pageInset: CGFloat = 28
    static let labelWidth: CGFloat = 148
    static let controlX: CGFloat = 184
    static let controlHeight: CGFloat = 24
    static let selectorRowTop: CGFloat = 100
    static let selectorButtonWidth: CGFloat = 26
    static let selectorGap: CGFloat = 8

    static func labelFrame(top: CGFloat) -> NSRect {
        NSRect(
            x: pageInset,
            y: top + (controlHeight - 16) / 2,
            width: labelWidth,
            height: 16,
        )
    }

    static func fieldFrame(top: CGFloat, width: CGFloat) -> NSRect {
        NSRect(x: controlX, y: top, width: width, height: controlHeight)
    }

    static func fieldWidth(pageWidth: CGFloat) -> CGFloat {
        max(80, pageWidth - controlX - pageInset)
    }

    static func selectorFrames(
        pageWidth: CGFloat,
    ) -> (popup: NSRect, add: NSRect, remove: NSRect) {
        let controlWidth = fieldWidth(pageWidth: pageWidth)
        let popupWidth = max(120, controlWidth - selectorButtonWidth * 2 - selectorGap * 2)
        let popup = NSRect(
            x: controlX,
            y: selectorRowTop,
            width: popupWidth,
            height: controlHeight,
        )
        let add = NSRect(
            x: popup.maxX + selectorGap,
            y: selectorRowTop,
            width: selectorButtonWidth,
            height: controlHeight,
        )
        let remove = NSRect(
            x: add.maxX + selectorGap,
            y: selectorRowTop,
            width: selectorButtonWidth,
            height: controlHeight,
        )
        return (popup, add, remove)
    }
}
