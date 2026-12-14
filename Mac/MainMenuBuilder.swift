import AppKit

enum MainMenuBuilder {
    static func build() -> NSMenu {
        let main = NSMenu()
        let name = "Blackberry Pie"

        let app = NSMenu()
        app.addItem(withTitle: "About \(name)", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Hide \(name)", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let others = app.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        others.keyEquivalentModifierMask = [.command, .option]
        app.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Quit \(name)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        add(app, titled: name, to: main)

        let file = NSMenu(title: "File")
        file.addItem(withTitle: "Quick Look Model", action: #selector(PieViewController.quickLookModel(_:)), keyEquivalent: "y")
        file.addItem(withTitle: "Show Model in Finder", action: #selector(PieViewController.revealModel(_:)), keyEquivalent: "r")
        file.addItem(withTitle: "Export Model…", action: #selector(PieViewController.exportModel(_:)), keyEquivalent: "e")
        file.addItem(.separator())
        file.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        add(file, titled: "File", to: main)

        let view = NSMenu(title: "View")
        view.addItem(withTitle: "Whole Pie", action: #selector(PieViewController.showWholePie(_:)), keyEquivalent: "1")
        view.addItem(withTitle: "Slice", action: #selector(PieViewController.showSlice(_:)), keyEquivalent: "2")
        let replay = view.addItem(withTitle: "Cut a Slice", action: #selector(PieViewController.replayCut(_:)), keyEquivalent: "\r")
        replay.keyEquivalentModifierMask = [.command]
        view.addItem(.separator())
        view.addItem(withTitle: "Reset View", action: #selector(PieViewController.resetView(_:)), keyEquivalent: "0")
        view.addItem(withTitle: "Turntable", action: #selector(PieViewController.toggleTurntable(_:)), keyEquivalent: "t")
        view.addItem(.separator())
        view.addItem(withTitle: "More Steam", action: #selector(PieViewController.moreSteam(_:)), keyEquivalent: "+")
        view.addItem(withTitle: "Less Steam", action: #selector(PieViewController.lessSteam(_:)), keyEquivalent: "-")
        view.addItem(.separator())
        let full = view.addItem(withTitle: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        full.keyEquivalentModifierMask = [.command, .control]
        add(view, titled: "View", to: main)

        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        add(window, titled: "Window", to: main)
        NSApp.windowsMenu = window

        return main
    }

    private static func add(_ menu: NSMenu, titled title: String, to main: NSMenu) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = menu
        main.addItem(item)
    }
}
