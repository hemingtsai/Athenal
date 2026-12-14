import AppKit

@MainActor
enum MainMenu {
    static func make(target: AnyObject? = nil) -> NSMenu {
        let menu = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appItem.submenu = appMenu
        menu.addItem(appItem)
        appMenu.addItem(
            withTitle: "About Athenal",
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: "",
        )
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "Hide Athenal",
            action: #selector(NSApplication.hide(_:)),
            keyEquivalent: "h",
        )
        let hideOthers = appMenu.addItem(
            withTitle: "Hide Others",
            action: #selector(NSApplication.hideOtherApplications(_:)),
            keyEquivalent: "h",
        )
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(
            withTitle: "Show All",
            action: #selector(NSApplication.unhideAllApplications(_:)),
            keyEquivalent: "",
        )
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: "Quit Athenal",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q",
        )

        let fileItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        fileItem.submenu = fileMenu
        menu.addItem(fileItem)

        let newSession = fileMenu.addItem(
            withTitle: "New Session",
            action: #selector(AppDelegate.newSessionFromMenu(_:)),
            keyEquivalent: "t",
        )
        newSession.target = target

        let newWorkspace = fileMenu.addItem(
            withTitle: "New Workspace…",
            action: #selector(AppDelegate.newWorkspaceFromMenu(_:)),
            keyEquivalent: "n",
        )
        newWorkspace.keyEquivalentModifierMask = [.command, .shift]
        newWorkspace.target = target

        fileMenu.addItem(.separator())

        let closeView = fileMenu.addItem(
            withTitle: "Close View",
            action: #selector(AppDelegate.closeViewFromMenu(_:)),
            keyEquivalent: "w",
        )
        closeView.target = target

        let closeTab = fileMenu.addItem(
            withTitle: "Close Tab",
            action: #selector(AppDelegate.closeTabFromMenu(_:)),
            keyEquivalent: "w",
        )
        closeTab.keyEquivalentModifierMask = [.command, .option]
        closeTab.target = target

        let closeWindow = fileMenu.addItem(
            withTitle: "Close Window",
            action: #selector(NSWindow.performClose(_:)),
            keyEquivalent: "w",
        )
        closeWindow.keyEquivalentModifierMask = [.command, .shift]
        closeWindow.target = nil

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editItem.submenu = editMenu
        menu.addItem(editItem)
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(
            withTitle: "Select All",
            action: #selector(NSText.selectAll(_:)),
            keyEquivalent: "a",
        )

        let viewItem = NSMenuItem()
        let viewMenu = NSMenu(title: "View")
        viewItem.submenu = viewMenu
        menu.addItem(viewItem)

        let toggleSidebar = viewMenu.addItem(
            withTitle: "Toggle Sidebar",
            action: #selector(AppDelegate.toggleSidebarFromMenu(_:)),
            keyEquivalent: "b",
        )
        toggleSidebar.target = target

        viewMenu.addItem(.separator())

        let splitRight = viewMenu.addItem(
            withTitle: "Split Right",
            action: #selector(AppDelegate.splitRightFromMenu(_:)),
            keyEquivalent: "d",
        )
        splitRight.target = target

        let splitDown = viewMenu.addItem(
            withTitle: "Split Down",
            action: #selector(AppDelegate.splitDownFromMenu(_:)),
            keyEquivalent: "d",
        )
        splitDown.keyEquivalentModifierMask = [.command, .shift]
        splitDown.target = target

        let mirrorRight = viewMenu.addItem(
            withTitle: "Mirror Pane Right",
            action: #selector(AppDelegate.mirrorRightFromMenu(_:)),
            keyEquivalent: "d",
        )
        mirrorRight.keyEquivalentModifierMask = [.command, .option]
        mirrorRight.target = target

        let mirrorDown = viewMenu.addItem(
            withTitle: "Mirror Pane Down",
            action: #selector(AppDelegate.mirrorDownFromMenu(_:)),
            keyEquivalent: "d",
        )
        mirrorDown.keyEquivalentModifierMask = [.command, .option, .shift]
        mirrorDown.target = target

        viewMenu.addItem(.separator())

        let leftArrow = String(Character(UnicodeScalar(NSLeftArrowFunctionKey)!))
        let rightArrow = String(Character(UnicodeScalar(NSRightArrowFunctionKey)!))
        let upArrow = String(Character(UnicodeScalar(NSUpArrowFunctionKey)!))
        let downArrow = String(Character(UnicodeScalar(NSDownArrowFunctionKey)!))

        for (title, action, key) in [
            ("Focus Pane Left", #selector(AppDelegate.focusLeftFromMenu(_:)), leftArrow),
            ("Focus Pane Right", #selector(AppDelegate.focusRightFromMenu(_:)), rightArrow),
            ("Focus Pane Up", #selector(AppDelegate.focusUpFromMenu(_:)), upArrow),
            ("Focus Pane Down", #selector(AppDelegate.focusDownFromMenu(_:)), downArrow),
        ] {
            let item = viewMenu.addItem(withTitle: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = [.command, .option]
            item.target = target
        }

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowItem.submenu = windowMenu
        menu.addItem(windowItem)
        windowMenu.addItem(
            withTitle: "Minimize",
            action: #selector(NSWindow.performMiniaturize(_:)),
            keyEquivalent: "m",
        )
        windowMenu.addItem(
            withTitle: "Zoom",
            action: #selector(NSWindow.performZoom(_:)),
            keyEquivalent: "",
        )
        NSApp.windowsMenu = windowMenu

        return menu
    }
}
