import AppKit

@MainActor
enum MainMenu {
    static func make(target: AppDelegate) -> NSMenu {
        let main = NSMenu()
        func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
            let menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            let item = NSMenuItem()
            item.submenu = menu
            main.addItem(item)
            return menu
        }
        func own(_ title: String, _ action: Selector, _ key: String = "") -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = target
            return item
        }
        /// Sent to whatever is in front.
        func standard(
            _ title: String, _ action: Selector, _ key: String = "",
            _ modifiers: NSEvent.ModifierFlags = .command
        ) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            return item
        }

        _ = submenu("Wieldesk", [
            own("About Wieldesk", #selector(AppDelegate.showAbout)),
            own("Third-Party Licenses", #selector(AppDelegate.showLicenses)),
            .separator(),
            own("Show Configuration File", #selector(AppDelegate.showConfigurationFile)),
            own("Install Command Line Tool…", #selector(AppDelegate.installCommand)),
            .separator(),
            standard("Hide Wieldesk", #selector(NSApplication.hide), "h"),
            standard("Hide Others", #selector(NSApplication.hideOtherApplications), "h", [.command, .option]),
            standard("Show All", #selector(NSApplication.unhideAllApplications)),
            .separator(),
            // Without ⌘Q: see QuitConfirmation.
            standard("Quit Wieldesk", #selector(NSApplication.terminate))
        ])
        _ = submenu("File", [
            own("New Connection…", #selector(AppDelegate.newConnection), "n"),
            .separator(),
            standard("Close", #selector(NSWindow.performClose), "w")
        ])
        _ = submenu("Edit", [
            standard("Undo", Selector(("undo:")), "z"),
            standard("Redo", Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            standard("Cut", #selector(NSText.cut), "x"),
            standard("Copy", #selector(NSText.copy(_:)), "c"),
            standard("Paste", #selector(NSText.paste), "v"),
            standard("Select All", #selector(NSText.selectAll), "a")
        ])
        _ = submenu("Session", [
            standard("Release Keys", #selector(SessionWindowController.toggleCapture)),
            .separator(),
            standard("Connect Again", #selector(SessionWindowController.reconnect)),
            standard("Disconnect", #selector(SessionWindowController.disconnect))
        ])
        _ = submenu("View", [
            standard("Enter Full Screen", #selector(SessionWindowController.toggleRemoteFullScreen), "f", [.command, .control])
        ])
        NSApp.windowsMenu = submenu("Window", [
            own("Connections", #selector(AppDelegate.showConnections), "0"),
            .separator(),
            standard("Minimize", #selector(NSWindow.performMiniaturize), "m"),
            standard("Zoom", #selector(NSWindow.performZoom))
        ])
        return main
    }
}
