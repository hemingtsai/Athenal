import AppKit

enum AthenalColor {
    static let background = dynamic(light: "#FFFFFF", dark: "#111111")
    static let surfaceMuted = dynamic(light: "#F5F5F5", dark: "#1A1A1A")
    static let selected = dynamic(light: "#EBEBEB", dark: "#242424")
    static let hairline = dynamic(light: "#D4D4D4", dark: "#2A2A2A")
    static let hairlineStrong = dynamic(light: "#000000", dark: "#333333")
    static let text = dynamic(light: "#000000", dark: "#E0E0E0")
    static let textSecondary = dynamic(light: "#555555", dark: "#888888")
    static let muted = dynamic(light: "#767676", dark: "#8A8A8A")
    static let ok = dynamic(light: "#1F6B3A", dark: "#57B377")
    static let warning = dynamic(light: "#8A5A00", dark: "#D19A3D")
    static let danger = dynamic(light: "#B42318", dark: "#E0655A")

    private static func dynamic(light: String, dark: String) -> NSColor {
        NSColor(name: nil) { appearance in
            let best = appearance.bestMatch(from: [.darkAqua, .aqua])
            return NSColor(hex: best == .darkAqua ? dark : light)
        }
    }
}

extension NSColor {
    convenience init(hex: String) {
        var value = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        if value.count == 3 {
            value = value.map { "\($0)\($0)" }.joined()
        }
        let number = UInt64(value, radix: 16) ?? 0
        let red = CGFloat((number >> 16) & 0xFF) / 255
        let green = CGFloat((number >> 8) & 0xFF) / 255
        let blue = CGFloat(number & 0xFF) / 255
        self.init(srgbRed: red, green: green, blue: blue, alpha: 1)
    }
}

enum AthenalFont {
    static func serif(size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        guard let descriptor = base.fontDescriptor.withDesign(.serif),
              let font = NSFont(descriptor: descriptor, size: size)
        else {
            return base
        }
        return font
    }

    static func mono(size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        NSFont.monospacedSystemFont(ofSize: size, weight: weight)
    }
}

enum AthenalMetrics {
    static let titlebarHeight: CGFloat = 38
    static let sidebarWidth: CGFloat = 200
    static let statusBarHeight: CGFloat = 22
    static let paneHeaderHeight: CGFloat = 24
    static let sidebarHeaderHeight: CGFloat = 34
    static let sidebarFooterHeight: CGFloat = 28
    static let workspaceRowHeight: CGFloat = 30
    static let sessionRowHeight: CGFloat = 26
}
