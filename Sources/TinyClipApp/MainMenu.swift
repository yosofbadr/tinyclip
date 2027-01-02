import AppKit
import TinyClipCore

@MainActor
func makeMainMenu(target: AppDelegate) -> NSMenu {
    func item(_ title: String, _ action: Selector, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        if target.responds(to: action) { item.target = target }
        return item
    }
    func menu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let menu = NSMenu(title: title), holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        items.forEach(menu.addItem)
        holder.submenu = menu
        return holder
    }

    let services = menu("Services", [])
    let convert = menu("Convert", JobModel.choices.enumerated().map { index, choice in
        let title = Destination.presets[choice].map { "For \($0.name)" } ?? "Custom Size"
        let item = item(title, #selector(AppDelegate.convertForChoice(_:)), index < 9 ? "\(index + 1)" : "")
        item.representedObject = choice
        return item
    })
    let window = menu("Window", [
        item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
        item("Zoom", #selector(NSWindow.performZoom(_:))),
        .separator(),
        item("Bring All to Front", #selector(NSApplication.arrangeInFront(_:))),
    ])
    let help = menu("Help", [
        item("Welcome to TinyClip", #selector(AppDelegate.openWelcome)),
        item("TinyClip on GitHub", #selector(AppDelegate.openWebsite)),
        .separator(),
        item("Send Feedback…", #selector(AppDelegate.openFeedback)),
    ])

    let main = NSMenu()
    main.items = [
        menu("TinyClip", [
            item("About TinyClip", #selector(AppDelegate.openAbout)),
            item("Check for Updates…", #selector(AppDelegate.checkForUpdates)),
            .separator(),
            item("Settings…", #selector(AppDelegate.openSettings), ","),
            .separator(),
            services,
            .separator(),
            item("Hide TinyClip", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item("Show All", #selector(NSApplication.unhideAllApplications(_:))),
            .separator(),
            item("Quit TinyClip", #selector(NSApplication.terminate(_:)), "q"),
        ]),
        menu("File", [
            item("New Window", #selector(AppDelegate.newWindow), "n"),
            item("Open…", #selector(AppDelegate.openVideos), "o"),
            .separator(),
            item("Close", #selector(NSWindow.performClose(_:)), "w"),
        ]),
        menu("Edit", [
            item("Undo", Selector(("undo:")), "z"),
            item("Redo", Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"),
            item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Delete", #selector(NSText.delete(_:))),
            item("Select All", #selector(NSText.selectAll(_:)), "a"),
        ]),
        convert,
        window,
        help,
    ]
    NSApp.servicesMenu = services.submenu
    NSApp.windowsMenu = window.submenu
    NSApp.helpMenu = help.submenu
    return main
}
