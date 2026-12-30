import AppKit
import AthenalCore

@MainActor
enum MainMenu {
    static func make(target: AnyObject? = nil, settings: AthenalSettings = AthenalSettings()) -> NSMenu {
        let menu = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appItem.submenu = appMenu
        menu.addItem(appItem)
        appMenu.addItem(
            withTitle: L10n.tr("About Athenal"),
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: "",
        )
        appMenu.addItem(.separator())
        addCommand(
            .showSettings,
            action: #selector(AppDelegate.showSettingsFromMenu(_:)),
            target: target,
            settings: settings,
            to: appMenu,
        )
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: L10n.tr("Hide Athenal"),
            action: #selector(NSApplication.hide(_:)),
            keyEquivalent: "h",
        )
        let hideOthers = appMenu.addItem(
            withTitle: L10n.tr("Hide Others"),
            action: #selector(NSApplication.hideOtherApplications(_:)),
            keyEquivalent: "h",
        )
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(
            withTitle: L10n.tr("Show All"),
            action: #selector(NSApplication.unhideAllApplications(_:)),
            keyEquivalent: "",
        )
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: L10n.tr("Quit Athenal"),
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q",
        )

        let fileItem = NSMenuItem()
        let fileMenu = NSMenu(title: L10n.tr("File"))
        fileItem.submenu = fileMenu
        menu.addItem(fileItem)

        addCommand(
            .newSession,
            action: #selector(AppDelegate.newSessionFromMenu(_:)),
            target: target,
            settings: settings,
            to: fileMenu,
        )
        addCommand(
            .newSessionWithProfile,
            action: #selector(AppDelegate.newSessionWithProfileFromMenu(_:)),
            target: target,
            settings: settings,
            to: fileMenu,
        )
        addCommand(
            .newSessionWithRunner,
            action: #selector(AppDelegate.newSessionWithRunnerFromMenu(_:)),
            target: target,
            settings: settings,
            to: fileMenu,
        )
        addCommand(
            .newWorkspace,
            action: #selector(AppDelegate.newWorkspaceFromMenu(_:)),
            target: target,
            settings: settings,
            to: fileMenu,
        )
        addCommand(
            .deleteWorkspace,
            action: #selector(AppDelegate.deleteWorkspaceFromMenu(_:)),
            target: target,
            settings: settings,
            to: fileMenu,
        )
        addCommand(
            .renameSession,
            action: #selector(AppDelegate.renameSessionFromMenu(_:)),
            target: target,
            settings: settings,
            to: fileMenu,
        )
        addCommand(
            .renameScreen,
            action: #selector(AppDelegate.renameScreenFromMenu(_:)),
            target: target,
            settings: settings,
            to: fileMenu,
        )
        fileMenu.addItem(.separator())
        addCommand(
            .endSession,
            action: #selector(AppDelegate.endSessionFromMenu(_:)),
            target: target,
            settings: settings,
            to: fileMenu,
        )
        addCommand(
            .reconnectSession,
            action: #selector(AppDelegate.reconnectSessionFromMenu(_:)),
            target: target,
            settings: settings,
            to: fileMenu,
        )
        fileMenu.addItem(.separator())
        addCommand(
            .closeView,
            action: #selector(AppDelegate.closeViewFromMenu(_:)),
            target: target,
            settings: settings,
            to: fileMenu,
        )
        addCommand(
            .closeTab,
            action: #selector(AppDelegate.closeTabFromMenu(_:)),
            target: target,
            settings: settings,
            to: fileMenu,
        )
        let closeWindow = fileMenu.addItem(
            withTitle: L10n.tr("Close Window"),
            action: #selector(NSWindow.performClose(_:)),
            keyEquivalent: "w",
        )
        closeWindow.keyEquivalentModifierMask = [.command, .shift]
        closeWindow.target = nil

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: L10n.tr("Edit"))
        editItem.submenu = editMenu
        menu.addItem(editItem)
        editMenu.addItem(withTitle: L10n.tr("Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: L10n.tr("Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: L10n.tr("Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(
            withTitle: L10n.tr("Select All"),
            action: #selector(NSText.selectAll(_:)),
            keyEquivalent: "a",
        )

        let viewItem = NSMenuItem()
        let viewMenu = NSMenu(title: L10n.tr("View"))
        viewItem.submenu = viewMenu
        menu.addItem(viewItem)

        addCommand(
            .commandPalette,
            action: #selector(AppDelegate.commandPaletteFromMenu(_:)),
            target: target,
            settings: settings,
            to: viewMenu,
        )
        addCommand(
            .quickOpen,
            action: #selector(AppDelegate.quickOpenFromMenu(_:)),
            target: target,
            settings: settings,
            to: viewMenu,
        )
        viewMenu.addItem(.separator())
        addCommand(
            .toggleSidebar,
            action: #selector(AppDelegate.toggleSidebarFromMenu(_:)),
            target: target,
            settings: settings,
            to: viewMenu,
        )
        viewMenu.addItem(.separator())
        addCommand(
            .splitLeft,
            action: #selector(AppDelegate.splitLeftFromMenu(_:)),
            target: target,
            settings: settings,
            to: viewMenu,
        )
        addCommand(
            .splitRight,
            action: #selector(AppDelegate.splitRightFromMenu(_:)),
            target: target,
            settings: settings,
            to: viewMenu,
        )
        addCommand(
            .splitUp,
            action: #selector(AppDelegate.splitUpFromMenu(_:)),
            target: target,
            settings: settings,
            to: viewMenu,
        )
        addCommand(
            .splitDown,
            action: #selector(AppDelegate.splitDownFromMenu(_:)),
            target: target,
            settings: settings,
            to: viewMenu,
        )
        addCommand(
            .mirrorRight,
            action: #selector(AppDelegate.mirrorRightFromMenu(_:)),
            target: target,
            settings: settings,
            to: viewMenu,
        )
        addCommand(
            .mirrorDown,
            action: #selector(AppDelegate.mirrorDownFromMenu(_:)),
            target: target,
            settings: settings,
            to: viewMenu,
        )
        viewMenu.addItem(.separator())
        addCommand(
            .focusLeft,
            action: #selector(AppDelegate.focusLeftFromMenu(_:)),
            target: target,
            settings: settings,
            to: viewMenu,
        )
        addCommand(
            .focusRight,
            action: #selector(AppDelegate.focusRightFromMenu(_:)),
            target: target,
            settings: settings,
            to: viewMenu,
        )
        addCommand(
            .focusUp,
            action: #selector(AppDelegate.focusUpFromMenu(_:)),
            target: target,
            settings: settings,
            to: viewMenu,
        )
        addCommand(
            .focusDown,
            action: #selector(AppDelegate.focusDownFromMenu(_:)),
            target: target,
            settings: settings,
            to: viewMenu,
        )

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: L10n.tr("Window"))
        windowItem.submenu = windowMenu
        menu.addItem(windowItem)
        windowMenu.addItem(
            withTitle: L10n.tr("Minimize"),
            action: #selector(NSWindow.performMiniaturize(_:)),
            keyEquivalent: "m",
        )
        windowMenu.addItem(
            withTitle: L10n.tr("Zoom"),
            action: #selector(NSWindow.performZoom(_:)),
            keyEquivalent: "",
        )
        NSApp.windowsMenu = windowMenu

        return menu
    }

    @discardableResult
    private static func addCommand(
        _ command: AthenalCommandID,
        title: String? = nil,
        action: Selector,
        target: AnyObject?,
        settings: AthenalSettings,
        to menu: NSMenu,
    ) -> NSMenuItem {
        let definition = AthenalCommands.definition(for: command)
        let item = menu.addItem(
            withTitle: title ?? definition.title,
            action: action,
            keyEquivalent: "",
        )
        item.target = target
        apply(combo: AthenalCommands.binding(for: command, in: settings), to: item)
        return item
    }

    private static func apply(combo: AthenalKeyCombo, to item: NSMenuItem) {
        item.keyEquivalent = keyEquivalent(for: combo)
        item.keyEquivalentModifierMask = modifierMask(for: combo)
    }

    private static func keyEquivalent(for combo: AthenalKeyCombo) -> String {
        guard !combo.isUnbound else { return "" }
        switch combo.key {
        case "left":
            return String(Character(UnicodeScalar(NSLeftArrowFunctionKey)!))
        case "right":
            return String(Character(UnicodeScalar(NSRightArrowFunctionKey)!))
        case "up":
            return String(Character(UnicodeScalar(NSUpArrowFunctionKey)!))
        case "down":
            return String(Character(UnicodeScalar(NSDownArrowFunctionKey)!))
        case "return":
            return "\r"
        case "tab":
            return "\t"
        case "space":
            return " "
        case "escape":
            return "\u{1b}"
        case "delete":
            return "\u{7f}"
        case "forwardDelete":
            return String(Character(UnicodeScalar(NSDeleteFunctionKey)!))
        case "home":
            return String(Character(UnicodeScalar(NSHomeFunctionKey)!))
        case "end":
            return String(Character(UnicodeScalar(NSEndFunctionKey)!))
        case "pageUp":
            return String(Character(UnicodeScalar(NSPageUpFunctionKey)!))
        case "pageDown":
            return String(Character(UnicodeScalar(NSPageDownFunctionKey)!))
        default:
            return combo.key.lowercased()
        }
    }

    private static func modifierMask(for combo: AthenalKeyCombo) -> NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if combo.modifiers.contains(.control) { flags.insert(.control) }
        if combo.modifiers.contains(.option) { flags.insert(.option) }
        if combo.modifiers.contains(.shift) { flags.insert(.shift) }
        if combo.modifiers.contains(.command) { flags.insert(.command) }
        return flags
    }
}
