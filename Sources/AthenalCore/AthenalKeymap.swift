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
        guard !isUnbound else { return AthenalL10n.tr("Unbound") }
        let ordered = AthenalModifier.allCases.filter { modifiers.contains($0) }
        let keyLabel: String
        switch key {
        case "left": keyLabel = "←"
        case "right": keyLabel = "→"
        case "up": keyLabel = "↑"
        case "down": keyLabel = "↓"
        case "return": keyLabel = "↩"
        case "tab": keyLabel = "⇥"
        case "space": keyLabel = AthenalL10n.tr("Space")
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
    case deleteWorkspace
    case renameSession
    case renameScreen
    case closeView
    case closeTab
    case endSession
    case reconnectSession
    case toggleSidebar
    case splitRight
    case splitDown
    case splitLeft
    case splitUp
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
        .init(id: .newSession, title: AthenalL10n.tr("New Session"), group: AthenalL10n.tr("Session"), defaultCombo: .init(key: "t", modifiers: [.command])),
        .init(id: .newSessionWithProfile, title: AthenalL10n.tr("New Session with Profile…"), group: AthenalL10n.tr("Session"), defaultCombo: .init(key: "t", modifiers: [.command, .shift])),
        .init(id: .newSessionWithRunner, title: AthenalL10n.tr("New Session with Runner…"), group: AthenalL10n.tr("Session"), defaultCombo: .unbound),
        .init(id: .newWorkspace, title: AthenalL10n.tr("New Workspace…"), group: AthenalL10n.tr("Session"), defaultCombo: .init(key: "n", modifiers: [.command, .shift])),
        .init(id: .deleteWorkspace, title: AthenalL10n.tr("Delete Workspace…"), group: AthenalL10n.tr("Session"), defaultCombo: .unbound),
        .init(id: .renameSession, title: AthenalL10n.tr("Rename Session…"), group: AthenalL10n.tr("Session"), defaultCombo: .unbound),
        .init(id: .renameScreen, title: AthenalL10n.tr("Rename Screen…"), group: AthenalL10n.tr("Screen"), defaultCombo: .unbound),
        .init(id: .closeView, title: AthenalL10n.tr("Close View"), group: AthenalL10n.tr("Session"), defaultCombo: .init(key: "w", modifiers: [.command])),
        .init(id: .closeTab, title: AthenalL10n.tr("Close Screen"), group: AthenalL10n.tr("Session"), defaultCombo: .init(key: "w", modifiers: [.command, .option])),
        .init(id: .endSession, title: AthenalL10n.tr("End Session…"), group: AthenalL10n.tr("Session"), defaultCombo: .unbound),
        .init(id: .reconnectSession, title: AthenalL10n.tr("Reconnect Session"), group: AthenalL10n.tr("Session"), defaultCombo: .unbound),
        .init(id: .toggleSidebar, title: AthenalL10n.tr("Toggle Sidebar"), group: AthenalL10n.tr("Layout"), defaultCombo: .init(key: "b", modifiers: [.command])),
        .init(id: .splitRight, title: AthenalL10n.tr("Split Right"), group: AthenalL10n.tr("Layout"), defaultCombo: .init(key: "d", modifiers: [.command])),
        .init(id: .splitDown, title: AthenalL10n.tr("Split Down"), group: AthenalL10n.tr("Layout"), defaultCombo: .init(key: "d", modifiers: [.command, .shift])),
        .init(id: .splitLeft, title: AthenalL10n.tr("Split Left"), group: AthenalL10n.tr("Layout"), defaultCombo: .init(key: "d", modifiers: [.control, .option, .command])),
        .init(id: .splitUp, title: AthenalL10n.tr("Split Up"), group: AthenalL10n.tr("Layout"), defaultCombo: .init(key: "d", modifiers: [.control, .shift, .command])),
        .init(id: .mirrorRight, title: AthenalL10n.tr("Mirror Pane Right"), group: AthenalL10n.tr("Layout"), defaultCombo: .init(key: "d", modifiers: [.command, .option])),
        .init(id: .mirrorDown, title: AthenalL10n.tr("Mirror Pane Down"), group: AthenalL10n.tr("Layout"), defaultCombo: .init(key: "d", modifiers: [.command, .option, .shift])),
        .init(id: .focusLeft, title: AthenalL10n.tr("Focus Pane Left"), group: AthenalL10n.tr("Navigate"), defaultCombo: .init(key: "left", modifiers: [.command, .option])),
        .init(id: .focusRight, title: AthenalL10n.tr("Focus Pane Right"), group: AthenalL10n.tr("Navigate"), defaultCombo: .init(key: "right", modifiers: [.command, .option])),
        .init(id: .focusUp, title: AthenalL10n.tr("Focus Pane Up"), group: AthenalL10n.tr("Navigate"), defaultCombo: .init(key: "up", modifiers: [.command, .option])),
        .init(id: .focusDown, title: AthenalL10n.tr("Focus Pane Down"), group: AthenalL10n.tr("Navigate"), defaultCombo: .init(key: "down", modifiers: [.command, .option])),
        .init(id: .commandPalette, title: AthenalL10n.tr("Command Palette"), group: AthenalL10n.tr("Navigate"), defaultCombo: .init(key: "p", modifiers: [.command, .shift])),
        .init(id: .quickOpen, title: AthenalL10n.tr("Quick Open"), group: AthenalL10n.tr("Navigate"), defaultCombo: .init(key: "p", modifiers: [.command])),
        .init(id: .showSettings, title: AthenalL10n.tr("Settings…"), group: AthenalL10n.tr("Application"), defaultCombo: .init(key: ",", modifiers: [.command])),
    ]

    public static func definition(for id: AthenalCommandID) -> AthenalCommandDefinition {
        all.first { $0.id == id } ?? AthenalCommandDefinition(
            id: id,
            title: id.rawValue,
            group: AthenalL10n.tr("Application"),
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
