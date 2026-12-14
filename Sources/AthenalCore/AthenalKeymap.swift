import Foundation

public enum AthenalModifier: String, Codable, Sendable, Hashable, CaseIterable {
    case control
    case option
    case shift
    case command

    public var symbol: String {
        switch self {
        case .control: "⌃"
        case .option: "⌥"
        case .shift: "⇧"
        case .command: "⌘"
        }
    }
}

public struct AthenalKeyCombo: Codable, Sendable, Hashable {
    public var key: String
    public var modifiers: Set<AthenalModifier>

    public init(key: String, modifiers: Set<AthenalModifier> = []) {
        self.key = key
        self.modifiers = modifiers
    }

    public static let unbound = AthenalKeyCombo(key: "", modifiers: [])

    public var isUnbound: Bool {
        key.isEmpty
    }

    public var display: String {
        guard !isUnbound else { return "Unbound" }
        let ordered = AthenalModifier.allCases.filter { modifiers.contains($0) }
        let keyLabel: String
        switch key {
        case "left": keyLabel = "←"
        case "right": keyLabel = "→"
        case "up": keyLabel = "↑"
        case "down": keyLabel = "↓"
        case "return": keyLabel = "↩"
        case "tab": keyLabel = "⇥"
        case "space": keyLabel = "Space"
        case "escape": keyLabel = "⎋"
        case "delete": keyLabel = "⌫"
        case "forwardDelete": keyLabel = "⌦"
        case "home": keyLabel = "↖"
        case "end": keyLabel = "↘"
        case "pageUp": keyLabel = "⇞"
        case "pageDown": keyLabel = "⇟"
        default: keyLabel = key.uppercased()
        }
        return ordered.map(\.symbol).joined() + keyLabel
    }
}

public enum AthenalCommandID: String, CaseIterable, Codable, Sendable {
    case newSession
    case newSessionWithProfile
    case newSessionWithRunner
    case newWorkspace
    case closeView
    case closeTab
    case endSession
    case reconnectSession
    case toggleSidebar
    case splitRight
    case splitDown
    case mirrorRight
    case mirrorDown
    case focusLeft
    case focusRight
    case focusUp
    case focusDown
    case showSettings
    case commandPalette
    case quickOpen
}

public struct AthenalCommandDefinition: Sendable {
    public let id: AthenalCommandID
    public let title: String
    public let group: String
    public let defaultCombo: AthenalKeyCombo

    public init(
        id: AthenalCommandID,
        title: String,
        group: String,
        defaultCombo: AthenalKeyCombo,
    ) {
        self.id = id
        self.title = title
        self.group = group
        self.defaultCombo = defaultCombo
    }
}

public enum AthenalCommands {
    public static let all: [AthenalCommandDefinition] = [
        .init(id: .newSession, title: "New Session", group: "Session", defaultCombo: .init(key: "t", modifiers: [.command])),
        .init(id: .newSessionWithProfile, title: "New Session with Profile…", group: "Session", defaultCombo: .init(key: "t", modifiers: [.command, .shift])),
        .init(id: .newSessionWithRunner, title: "New Session with Runner…", group: "Session", defaultCombo: .unbound),
        .init(id: .newWorkspace, title: "New Workspace…", group: "Session", defaultCombo: .init(key: "n", modifiers: [.command, .shift])),
        .init(id: .closeView, title: "Close View", group: "Session", defaultCombo: .init(key: "w", modifiers: [.command])),
        .init(id: .closeTab, title: "Close Tab", group: "Session", defaultCombo: .init(key: "w", modifiers: [.command, .option])),
        .init(id: .endSession, title: "End Session…", group: "Session", defaultCombo: .unbound),
        .init(id: .reconnectSession, title: "Reconnect Session", group: "Session", defaultCombo: .unbound),
        .init(id: .toggleSidebar, title: "Toggle Sidebar", group: "Layout", defaultCombo: .init(key: "b", modifiers: [.command])),
        .init(id: .splitRight, title: "Split Right", group: "Layout", defaultCombo: .init(key: "d", modifiers: [.command])),
        .init(id: .splitDown, title: "Split Down", group: "Layout", defaultCombo: .init(key: "d", modifiers: [.command, .shift])),
        .init(id: .mirrorRight, title: "Mirror Pane Right", group: "Layout", defaultCombo: .init(key: "d", modifiers: [.command, .option])),
        .init(id: .mirrorDown, title: "Mirror Pane Down", group: "Layout", defaultCombo: .init(key: "d", modifiers: [.command, .option, .shift])),
        .init(id: .focusLeft, title: "Focus Pane Left", group: "Navigate", defaultCombo: .init(key: "left", modifiers: [.command, .option])),
        .init(id: .focusRight, title: "Focus Pane Right", group: "Navigate", defaultCombo: .init(key: "right", modifiers: [.command, .option])),
        .init(id: .focusUp, title: "Focus Pane Up", group: "Navigate", defaultCombo: .init(key: "up", modifiers: [.command, .option])),
        .init(id: .focusDown, title: "Focus Pane Down", group: "Navigate", defaultCombo: .init(key: "down", modifiers: [.command, .option])),
        .init(id: .commandPalette, title: "Command Palette", group: "Navigate", defaultCombo: .init(key: "p", modifiers: [.command, .shift])),
        .init(id: .quickOpen, title: "Quick Open", group: "Navigate", defaultCombo: .init(key: "p", modifiers: [.command])),
        .init(id: .showSettings, title: "Settings…", group: "Application", defaultCombo: .init(key: ",", modifiers: [.command])),
    ]

    public static func definition(for id: AthenalCommandID) -> AthenalCommandDefinition {
        all.first { $0.id == id } ?? AthenalCommandDefinition(
            id: id,
            title: id.rawValue,
            group: "Application",
            defaultCombo: .unbound,
        )
    }

    public static func binding(for id: AthenalCommandID, in settings: AthenalSettings) -> AthenalKeyCombo {
        settings.keybindings[id.rawValue] ?? definition(for: id).defaultCombo
    }

    public static func command(
        for combo: AthenalKeyCombo,
        in settings: AthenalSettings,
        excluding excluded: AthenalCommandID? = nil,
    ) -> AthenalCommandID? {
        guard !combo.isUnbound else { return nil }
        for definition in all where definition.id != excluded {
            if binding(for: definition.id, in: settings) == combo {
                return definition.id
            }
        }
        return nil
    }
}
