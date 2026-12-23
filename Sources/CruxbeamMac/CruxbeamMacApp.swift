import AppKit
import Combine
import CruxbeamCore
import SwiftUI

@main
@MainActor
final class CruxbeamAppDelegate: NSObject, NSApplicationDelegate {
    private let appState = AppState()
    private var crosshairController: AccessibilityCrosshairController?
    private var hotkeyManager: GlobalHotkeyManager?
    private var statusItem: NSStatusItem?
    private var cancellables: Set<AnyCancellable> = []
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
        setupStatusBarItem()
        crosshairController = AccessibilityCrosshairController(appState: appState)
        hotkeyManager = GlobalHotkeyManager { [weak self] in
            self?.toggleCrosshairPower()
        }
        appState.$settings
            .sink { [weak self] _ in
                self?.refreshStatusBarMenu()
            }
            .store(in: &cancellables)
        showMainWindow()
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotkeyManager?.unregister()
        crosshairController?.stop()
    }

    private func setupStatusBarItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "plus.viewfinder", accessibilityDescription: "Cruxbeam")
                ?? NSImage(systemSymbolName: "plus", accessibilityDescription: "Cruxbeam")
            button.toolTip = "Cruxbeam — Crosshair Highlighter"
        }
        self.statusItem = item
        refreshStatusBarMenu()
    }

    private func refreshStatusBarMenu() {
        guard let statusItem else { return }
        let menu = NSMenu()

        let powerTitle = appState.settings.enabled ? "✓ Crosshair Enabled (⌥⇧C)" : "Crosshair Paused (⌥⇧C)"
        menu.addItem(NSMenuItem(title: powerTitle, action: #selector(toggleCrosshairPower), keyEquivalent: ""))
        menu.addItem(.separator())

        for style in HighlightStyle.allCases {
            let title = ButtonLabelFormatter.format(style.displayTitle, isSelected: appState.settings.highlightStyle == style)
            let styleItem = NSMenuItem(title: title, action: #selector(selectStatusStyle(_:)), keyEquivalent: "")
            styleItem.representedObject = style.rawValue
            menu.addItem(styleItem)
        }

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Open Cruxbeam Settings…", action: #selector(showMainWindow), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Quit Cruxbeam", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))

        statusItem.menu = menu
    }

    @objc private func toggleCrosshairPower() {
        appState.settings.enabled.toggle()
        appState.statusMessage = appState.settings.enabled ? "Crosshair enabled." : "Crosshair paused."
    }

    @objc private func selectStatusStyle(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let style = HighlightStyle(rawValue: raw) else { return }
        appState.settings.highlightStyle = style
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
            .applicationVersion: "0.3.3",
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
