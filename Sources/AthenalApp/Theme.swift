import AppKit
import AthenalCore
import CoreText
import GhosttyTerminal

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

    static func dynamic(light: String, dark: String) -> NSColor {
        NSColor(name: nil) { appearance in
            let best = appearance.bestMatch(from: [.darkAqua, .aqua])
            return NSColor(hex: best == .darkAqua ? dark : light)
        }
    }
}

enum AthenalAccentPalette {
    static func color(for accent: AthenalRunnerAccent?) -> NSColor? {
        guard let accent else { return nil }
        switch accent {
        case .red:
            return AthenalColor.dynamic(light: "#B42318", dark: "#FF6B6B")
        case .orange:
            return AthenalColor.dynamic(light: "#A84300", dark: "#FF9F43")
        case .amber:
            return AthenalColor.dynamic(light: "#866000", dark: "#F5C451")
        case .green:
            return AthenalColor.dynamic(light: "#1F6B3A", dark: "#57C785")
        case .teal:
            return AthenalColor.dynamic(light: "#0E6F6F", dark: "#4DD6D1")
        case .blue:
            return AthenalColor.dynamic(light: "#2258B8", dark: "#6AA9FF")
        case .purple:
            return AthenalColor.dynamic(light: "#6F35A8", dark: "#C08BFF")
        case .pink:
            return AthenalColor.dynamic(light: "#A32368", dark: "#FF7AB8")
        }
    }

    static func tint(for accent: AthenalRunnerAccent?, strength: CGFloat = 0.16) -> NSColor? {
        color(for: accent)?.withAlphaComponent(strength)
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

/// Athenal's terminal palette. It follows the system appearance like the rest
/// of the window chrome while keeping ANSI colors muted and readable.
enum AthenalTerminalTheme {
    static let theme = TerminalTheme(light: light, dark: dark)

    private static let light = TerminalConfiguration { builder in
        builder.withBackground("#FFFFFF")
        builder.withForeground("#1A1A1A")
        builder.withCursorColor("#111111")
        builder.withCursorText("#FFFFFF")
        builder.withSelectionBackground("#D6D6D6")
        builder.withSelectionForeground("#000000")
        builder.withBoldColor("#000000")
        let palette = [
            "#1E1E1E", "#A44747", "#4E7A4B", "#8A6A1F",
            "#3F618C", "#7A4F86", "#2E7A78", "#7A7A7A",
            "#8A8A8A", "#C25A5A", "#5E8E59", "#A5822C",
            "#537AA8", "#9562A2", "#479896", "#DEDEDE",
        ]
        for (index, color) in palette.enumerated() {
            builder.withPalette(index, color: color)
        }
    }

    private static let dark = TerminalConfiguration { builder in
        builder.withBackground("#111111")
        builder.withForeground("#E2E2E2")
        builder.withCursorColor("#E2E2E2")
        builder.withCursorText("#111111")
        builder.withSelectionBackground("#3A3A3A")
        builder.withSelectionForeground("#FFFFFF")
        builder.withBoldColor("#FFFFFF")
        let palette = [
            "#2A2A2A", "#B85C5C", "#7E9A6E", "#C2A15A",
            "#6E8CB8", "#9B7BB3", "#5F9C9A", "#C9C9C9",
            "#6A6A6A", "#D67878", "#99B88A", "#D9BC7A",
            "#8FAAD1", "#B896CC", "#7BB8B6", "#F5F5F5",
        ]
        for (index, color) in palette.enumerated() {
            builder.withPalette(index, color: color)
        }
    }
}

enum AthenalFont {
    private static let fontsRegistered: Void = {
        var urls: [URL] = []
        if let ttf = Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: "Fonts") {
            urls.append(contentsOf: ttf)
        }
        if urls.isEmpty, let folder = Bundle.main.resourceURL?.appendingPathComponent("Fonts") {
            urls = (try? FileManager.default.contentsOfDirectory(
                at: folder,
                includingPropertiesForKeys: nil,
            ))?.filter { $0.pathExtension == "ttf" } ?? []
        }
        for url in urls {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }()

    static func registerBundledFonts() {
        _ = fontsRegistered
    }

    static func serif(size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        _ = fontsRegistered
        if let font = NSFont(name: serifFaceName(for: weight), size: size) {
            return font
        }
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        guard let descriptor = base.fontDescriptor.withDesign(.serif),
              let font = NSFont(descriptor: descriptor, size: size)
        else {
            return base
        }
        return font
    }

    static func mono(size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        _ = fontsRegistered
        if let font = NSFont(name: monoFaceName(for: weight), size: size) {
            return font
        }
        return NSFont.monospacedSystemFont(ofSize: size, weight: weight)
    }

    private static func serifFaceName(for weight: NSFont.Weight) -> String {
        switch weight.rawValue {
        case ..<(-0.55): "NotoSerifSC-ExtraLight"
        case ..<(-0.15): "NotoSerifSC-Light"
        case ..<0.15: "NotoSerifSC-Regular"
        case ..<0.28: "NotoSerifSC-Medium"
        case ..<0.38: "NotoSerifSC-SemiBold"
        case ..<0.5: "NotoSerifSC-Bold"
        case ..<0.6: "NotoSerifSC-ExtraBold"
        default: "NotoSerifSC-Black"
        }
    }

    private static func monoFaceName(for weight: NSFont.Weight) -> String {
        switch weight.rawValue {
        case ..<0.15: "IBMPlexMono-Regular"
        case ..<0.28: "IBMPlexMono-Medium"
        case ..<0.38: "IBMPlexMono-SemiBold"
        default: "IBMPlexMono-Bold"
        }
    }
}

enum AthenalMetrics {
    static let titlebarHeight: CGFloat = 32
    static let sidebarWidth: CGFloat = 200
    static let statusBarHeight: CGFloat = 28
    static let paneHeaderHeight: CGFloat = 24
    static let sidebarHeaderHeight: CGFloat = 34
    static let sidebarFooterHeight: CGFloat = 28
    static let workspaceRowHeight: CGFloat = 30
    static let screenRowHeight: CGFloat = 26
    static let sessionRowHeight: CGFloat = 26
}
