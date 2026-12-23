import AppKit
import CruxbeamCore
import SwiftUI

@main
@MainActor
final class CruxbeamAppDelegate: NSObject, NSApplicationDelegate {
    private let appState = AppState()
    private var crosshairController: AccessibilityCrosshairController?
    private var mainWindow: NSWindow?
    private var helpWindow: NSWindow?

    static func main() {
        let app = NSApplication.shared
        let delegate = CruxbeamAppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildAlphabetizedMenuBar()
        crosshairController = AccessibilityCrosshairController(appState: appState)
        showMainWindow()
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        crosshairController?.stop()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            showMainWindow()
        }
        return true
    }

    @objc private func showMainWindow() {
        if let existing = mainWindow {
            existing.makeKeyAndOrderFront(nil)
            return
        }
        let controller = NSHostingController(rootView: SettingsView(appState: appState))
        let window = NSWindow(contentViewController: controller)
        window.title = "Cruxbeam"
        window.setContentSize(NSSize(width: 460, height: 640))
        window.center()
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        self.mainWindow = window
    }

    private func openHelpWindow(topic: HelpTopic?) {
        // Strictly opens only the dedicated Help window; never spawns a duplicate main window.
        let controller = NSHostingController(rootView: HelpWindowView(initialTopic: topic))
        if let existing = helpWindow {
            existing.contentViewController = controller
            existing.title = topic?.title ?? "Cruxbeam Help"
            existing.makeKeyAndOrderFront(nil)
            return
        }
        let window = NSWindow(contentViewController: controller)
        window.title = topic?.title ?? "Cruxbeam Help"
        window.setContentSize(NSSize(width: 460, height: 440))
        window.center()
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        self.helpWindow = window
    }

    @objc private func openSearchHelp() { openHelpWindow(topic: nil) }
    @objc private func openHelpTopicItem(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let topic = HelpCatalog.topics.first(where: { $0.id == id }) else {
            openHelpWindow(topic: nil)
            return
        }
        openHelpWindow(topic: topic)
    }

    @objc private func selectAutoMode() { appState.settings.appearanceMode = .auto }
    @objc private func selectLightMode() { appState.settings.appearanceMode = .light }
    @objc private func selectDarkMode() { appState.settings.appearanceMode = .dark }
    @objc private func triggerAddApp() {
        showMainWindow()
        appState.presentAppPicker()
    }

    @objc private func showAboutPanel() {
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "Cruxbeam",
            .applicationVersion: "0.1.0",
            .credits: NSAttributedString(
                string: "Crosshair Highlighter for macOS Spreadsheet Apps.\nZero-PII local-first utility. Not affiliated with Microsoft Corporation or Apple Inc."
            )
        ])
    }

    /// Builds top-level menu bar: OS-mandatory `Cruxbeam` (with `About Cruxbeam`),
    /// followed strictly alphabetically by `Edit`, `File`, `Help`, `Settings`, `View`, `Window`.
    private func buildAlphabetizedMenuBar() {
        let mainMenu = NSMenu()

        // 1. OS-mandatory App Menu (contains About Cruxbeam)
        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "Cruxbeam")
        appMenu.addItem(NSMenuItem(title: "About Cruxbeam", action: #selector(showAboutPanel), keyEquivalent: ""))
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "Hide Cruxbeam", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"))
        appMenu.addItem(NSMenuItem(title: "Quit Cruxbeam", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        // 2. Edit
        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        // 3. File
        let fileItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(NSMenuItem(title: "Add Spreadsheet App…", action: #selector(triggerAddApp), keyEquivalent: "o"))
        fileMenu.addItem(NSMenuItem(title: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        fileItem.submenu = fileMenu
        mainMenu.addItem(fileItem)

        // 4. Help (Search Help fixed at top, then 5 alphabetized items; no About; no Search Operator items)
        let helpItem = NSMenuItem()
        let helpMenu = NSMenu(title: "Help")
        helpMenu.addItem(NSMenuItem(title: "Search Help", action: #selector(openSearchHelp), keyEquivalent: "?"))
        helpMenu.addItem(.separator())
        for topic in HelpCatalog.topics {
            let item = NSMenuItem(title: topic.title, action: #selector(openHelpTopicItem(_:)), keyEquivalent: "")
            item.representedObject = topic.id
            helpMenu.addItem(item)
        }
        helpItem.submenu = helpMenu
        mainMenu.addItem(helpItem)

        // 5. Settings (single instance on menu bar row, containing Switch Light/Dark modes with Auto mode)
        let settingsItem = NSMenuItem()
        let settingsMenu = NSMenu(title: "Settings")
        settingsMenu.addItem(NSMenuItem(title: "Open Settings Window", action: #selector(showMainWindow), keyEquivalent: ","))
        let themeItem = NSMenuItem(title: "Switch Light/Dark modes", action: nil, keyEquivalent: "")
        let themeSubmenu = NSMenu(title: "Switch Light/Dark modes")
        themeSubmenu.addItem(NSMenuItem(title: "Auto mode", action: #selector(selectAutoMode), keyEquivalent: ""))
        themeSubmenu.addItem(NSMenuItem(title: "Light mode", action: #selector(selectLightMode), keyEquivalent: ""))
        themeSubmenu.addItem(NSMenuItem(title: "Dark mode", action: #selector(selectDarkMode), keyEquivalent: ""))
        themeItem.submenu = themeSubmenu
        settingsMenu.addItem(themeItem)
        settingsItem.submenu = settingsMenu
        mainMenu.addItem(settingsItem)

        // 6. View
        let viewItem = NSMenuItem()
        let viewMenu = NSMenu(title: "View")
        viewMenu.addItem(NSMenuItem(title: "Show Main Window", action: #selector(showMainWindow), keyEquivalent: ""))
        viewItem.submenu = viewMenu
        mainMenu.addItem(viewItem)

        // 7. Window
        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"))
        windowMenu.addItem(NSMenuItem(title: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: ""))
        windowItem.submenu = windowMenu
        mainMenu.addItem(windowItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }
}
