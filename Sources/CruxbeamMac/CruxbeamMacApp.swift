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
    private var shortcutMappingWindow: NSWindow?
    private var lastActionTimes: [ShortcutAction: CFAbsoluteTime] = [:]

    static func main() {
        let app = NSApplication.shared
        let delegate = CruxbeamAppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        appState.onOpenShortcutMapping = { [weak self] in
            self?.openShortcutMappingWindow()
        }

        crosshairController = AccessibilityCrosshairController(appState: appState)
        hotkeyManager = GlobalHotkeyManager { [weak self] action in
            guard let self, !self.appState.isRecordingShortcut else { return }
            self.executeShortcutAction(action)
        }

        buildAlphabetizedMenuBar()
        setupStatusBarItem()
        hotkeyManager?.sync(with: appState.settings)

        appState.$settings
            .sink { [weak self] updatedSettings in
                guard let self else { return }
                self.hotkeyManager?.sync(with: updatedSettings)
                self.buildAlphabetizedMenuBar()
                self.refreshStatusBarMenu()
            }
            .store(in: &cancellables)

        appState.$isRecordingShortcut
            .sink { [weak self] isRecording in
                guard let self else { return }
                if isRecording {
                    // Temporarily suspend global Carbon hotkeys while recording a new shortcut
                    // so an existing global binding can be cleanly reassigned without firing!
                    self.hotkeyManager?.sync(with: .default)
                } else {
                    self.hotkeyManager?.sync(with: self.appState.settings)
                }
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

    private func applyShortcut(to item: NSMenuItem, for action: ShortcutAction) {
        guard let binding = appState.settings.shortcut(for: action), binding.isValidShortcut else {
            item.keyEquivalent = ""
            item.keyEquivalentModifierMask = []
            return
        }
        item.keyEquivalent = binding.menuKeyEquivalent
        var mask: NSEvent.ModifierFlags = []
        if binding.command { mask.insert(.command) }
        if binding.option { mask.insert(.option) }
        if binding.control { mask.insert(.control) }
        if binding.shift { mask.insert(.shift) }
        item.keyEquivalentModifierMask = mask
    }

    private func refreshStatusBarMenu() {
        guard let statusItem else { return }
        let menu = NSMenu()

        let powerTitle = ButtonLabelFormatter.format(
            appState.settings.enabled ? "Crosshair Enabled" : "Crosshair Paused",
            isSelected: appState.settings.enabled
        )
        let powerItem = NSMenuItem(title: powerTitle, action: #selector(toggleCrosshairPower), keyEquivalent: "")
        applyShortcut(to: powerItem, for: .toggleCrosshair)
        menu.addItem(powerItem)
        menu.addItem(.separator())

        for style in HighlightStyle.allCases {
            let title = ButtonLabelFormatter.format(style.displayTitle, isSelected: appState.settings.highlightStyle == style)
            let styleItem = NSMenuItem(title: title, action: #selector(selectStatusStyle(_:)), keyEquivalent: "")
            styleItem.representedObject = style.rawValue
            switch style {
            case .systemLightBlue:
                applyShortcut(to: styleItem, for: .styleSystemLightBlue)
            case .blackHighlightWhiteText:
                applyShortcut(to: styleItem, for: .styleBlackWhite)
            case .whiteHighlightBlackText:
                applyShortcut(to: styleItem, for: .styleWhiteBlack)
            }
            menu.addItem(styleItem)
        }

        menu.addItem(.separator())
        let settingsItem = NSMenuItem(title: "Open Cruxbeam Settings…", action: #selector(showMainWindow), keyEquivalent: "")
        applyShortcut(to: settingsItem, for: .openSettingsWindow)
        menu.addItem(settingsItem)

        let shortcutItem = NSMenuItem(title: "Shortcut Mapping…", action: #selector(openShortcutMappingWindow), keyEquivalent: "")
        applyShortcut(to: shortcutItem, for: .openShortcutMapping)
        menu.addItem(shortcutItem)

        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "Quit Cruxbeam", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        applyShortcut(to: quitItem, for: .quitCruxbeam)
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    private func executeShortcutAction(_ action: ShortcutAction) {
        let now = CFAbsoluteTimeGetCurrent()
        if let last = lastActionTimes[action], (now - last) < 0.15 {
            return
        }
        lastActionTimes[action] = now

        switch action {
        case .toggleCrosshair:
            toggleCrosshairPower()
        case .enableCrosshair:
            appState.settings.enabled = true
            appState.statusMessage = "Crosshair enabled."
        case .pauseCrosshair:
            appState.settings.enabled = false
            appState.statusMessage = "Crosshair paused."
        case .styleSystemLightBlue:
            appState.settings.highlightStyle = .systemLightBlue
        case .styleBlackWhite:
            appState.settings.highlightStyle = .blackHighlightWhiteText
        case .styleWhiteBlack:
            appState.settings.highlightStyle = .whiteHighlightBlackText
        case .cycleHighlightStyle:
            let all = HighlightStyle.allCases
            if let idx = all.firstIndex(of: appState.settings.highlightStyle) {
                appState.settings.highlightStyle = all[(idx + 1) % all.count]
            }
        case .openSettingsWindow:
            showMainWindow()
            NSApp.activate(ignoringOtherApps: true)
        case .openShortcutMapping:
            openShortcutMappingWindow()
            NSApp.activate(ignoringOtherApps: true)
        case .addSpreadsheetApp:
            triggerAddApp()
        case .toggleLaunchAtLogin:
            appState.toggleLaunchAtLogin()
        case .resetToDefaults:
            appState.resetToDefaults()
        case .appearanceAuto:
            selectAutoMode()
        case .appearanceLight:
            selectLightMode()
        case .appearanceDark:
            selectDarkMode()
        case .cycleAppearanceMode:
            let all = AppearanceMode.allCases
            if let idx = all.firstIndex(of: appState.settings.appearanceMode) {
                appState.settings.appearanceMode = all[(idx + 1) % all.count]
            }
        case .openSearchHelp:
            openSearchHelp()
            NSApp.activate(ignoringOtherApps: true)
        case .showAboutCruxbeam:
            showAboutPanel()
            NSApp.activate(ignoringOtherApps: true)
        case .minimizeWindow:
            NSApp.keyWindow?.performMiniaturize(nil)
        case .closeWindow:
            NSApp.keyWindow?.performClose(nil)
        case .hideCruxbeam:
            NSApp.hide(nil)
        case .quitCruxbeam:
            NSApp.terminate(nil)
        }
    }

    @objc private func toggleCrosshairPower() {
        appState.settings.enabled.toggle()
        appState.statusMessage = appState.settings.enabled ? "Crosshair enabled." : "Crosshair paused."
    }

    @objc private func enableCrosshairAction() { executeShortcutAction(.enableCrosshair) }
    @objc private func pauseCrosshairAction() { executeShortcutAction(.pauseCrosshair) }
    @objc private func cycleHighlightStyleAction() { executeShortcutAction(.cycleHighlightStyle) }
    @objc private func cycleAppearanceModeAction() { executeShortcutAction(.cycleAppearanceMode) }
    @objc private func toggleLaunchAtLoginAction() { executeShortcutAction(.toggleLaunchAtLogin) }
    @objc private func resetToDefaultsAction() { executeShortcutAction(.resetToDefaults) }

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

    @objc private func openShortcutMappingWindow() {
        if let existing = shortcutMappingWindow {
            existing.makeKeyAndOrderFront(nil)
            return
        }
        let controller = NSHostingController(rootView: ShortcutMappingView(appState: appState))
        let window = NSWindow(contentViewController: controller)
        window.title = "Cruxbeam — Shortcut Mapping"
        window.setContentSize(NSSize(width: 600, height: 600))
        window.center()
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        self.shortcutMappingWindow = window
    }

    private func openHelpWindow(topic: HelpTopic?) {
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
        NSApp.activate(ignoringOtherApps: true)
        appState.presentAppPicker()
    }

    @objc private func showAboutPanel() {
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "Cruxbeam",
            .applicationVersion: "0.5.0",
            .credits: NSAttributedString(
                string: "Crosshair Highlighter for macOS Spreadsheet Apps.\nZero-PII local-first utility. Not affiliated with Microsoft Corporation or Apple Inc."
            )
        ])
    }

    /// Builds top-level menu bar: OS-mandatory `Cruxbeam` (with `About Cruxbeam`),
    /// followed strictly alphabetically by `Edit`, `File`, `Help`, `Settings`, `View`, `Window`.
    /// ZERO shortcut keys are assigned to any menu item by default; only user mappings from Shortcut Mapping apply.
    private func buildAlphabetizedMenuBar() {
        let mainMenu = NSMenu()

        // 1. OS-mandatory App Menu (contains About Cruxbeam)
        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "Cruxbeam")
        let aboutItem = NSMenuItem(title: "About Cruxbeam", action: #selector(showAboutPanel), keyEquivalent: "")
        applyShortcut(to: aboutItem, for: .showAboutCruxbeam)
        appMenu.addItem(aboutItem)
        appMenu.addItem(.separator())

        let hideItem = NSMenuItem(title: "Hide Cruxbeam", action: #selector(NSApplication.hide(_:)), keyEquivalent: "")
        applyShortcut(to: hideItem, for: .hideCruxbeam)
        appMenu.addItem(hideItem)

        let quitItem = NSMenuItem(title: "Quit Cruxbeam", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        applyShortcut(to: quitItem, for: .quitCruxbeam)
        appMenu.addItem(quitItem)
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        // 2. Edit (zero default keyEquivalents)
        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: ""))
        editMenu.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: ""))
        editMenu.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: ""))
        editMenu.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: ""))
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        // 3. File
        let fileItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        let addAppItem = NSMenuItem(title: "Add Spreadsheet App…", action: #selector(triggerAddApp), keyEquivalent: "")
        applyShortcut(to: addAppItem, for: .addSpreadsheetApp)
        fileMenu.addItem(addAppItem)

        let closeItem = NSMenuItem(title: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "")
        applyShortcut(to: closeItem, for: .closeWindow)
        fileMenu.addItem(closeItem)
        fileItem.submenu = fileMenu
        mainMenu.addItem(fileItem)

        // 4. Help (Search Help fixed at top, then 5 alphabetized items; no About; no Search Operator items)
        let helpItem = NSMenuItem()
        let helpMenu = NSMenu(title: "Help")
        let searchHelpItem = NSMenuItem(title: "Search Help", action: #selector(openSearchHelp), keyEquivalent: "")
        applyShortcut(to: searchHelpItem, for: .openSearchHelp)
        helpMenu.addItem(searchHelpItem)
        helpMenu.addItem(.separator())
        for topic in HelpCatalog.topics {
            let item = NSMenuItem(title: topic.title, action: #selector(openHelpTopicItem(_:)), keyEquivalent: "")
            item.representedObject = topic.id
            helpMenu.addItem(item)
        }
        helpItem.submenu = helpMenu
        mainMenu.addItem(helpItem)

        // 5. Settings (contains Open Settings Window, Shortcut Mapping, Switch Light/Dark modes, and mappable actions)
        let settingsItem = NSMenuItem()
        let settingsMenu = NSMenu(title: "Settings")

        let openSettingsItem = NSMenuItem(title: "Open Settings Window", action: #selector(showMainWindow), keyEquivalent: "")
        applyShortcut(to: openSettingsItem, for: .openSettingsWindow)
        settingsMenu.addItem(openSettingsItem)

        let shortcutMappingItem = NSMenuItem(title: "Shortcut Mapping", action: #selector(openShortcutMappingWindow), keyEquivalent: "")
        applyShortcut(to: shortcutMappingItem, for: .openShortcutMapping)
        settingsMenu.addItem(shortcutMappingItem)

        let themeItem = NSMenuItem(title: "Switch Light/Dark modes", action: nil, keyEquivalent: "")
        let themeSubmenu = NSMenu(title: "Switch Light/Dark modes")

        let autoItem = NSMenuItem(
            title: ButtonLabelFormatter.format("Auto mode", isSelected: appState.settings.appearanceMode == .auto),
            action: #selector(selectAutoMode),
            keyEquivalent: ""
        )
        applyShortcut(to: autoItem, for: .appearanceAuto)
        themeSubmenu.addItem(autoItem)

        let lightItem = NSMenuItem(
            title: ButtonLabelFormatter.format("Light mode", isSelected: appState.settings.appearanceMode == .light),
            action: #selector(selectLightMode),
            keyEquivalent: ""
        )
        applyShortcut(to: lightItem, for: .appearanceLight)
        themeSubmenu.addItem(lightItem)

        let darkItem = NSMenuItem(
            title: ButtonLabelFormatter.format("Dark mode", isSelected: appState.settings.appearanceMode == .dark),
            action: #selector(selectDarkMode),
            keyEquivalent: ""
        )
        applyShortcut(to: darkItem, for: .appearanceDark)
        themeSubmenu.addItem(darkItem)

        let cycleThemeItem = NSMenuItem(title: "Cycle Appearance Mode", action: #selector(cycleAppearanceModeAction), keyEquivalent: "")
        applyShortcut(to: cycleThemeItem, for: .cycleAppearanceMode)
        themeSubmenu.addItem(.separator())
        themeSubmenu.addItem(cycleThemeItem)

        themeItem.submenu = themeSubmenu
        settingsMenu.addItem(themeItem)

        settingsMenu.addItem(.separator())

        let toggleItem = NSMenuItem(
            title: ButtonLabelFormatter.format(
                appState.settings.enabled ? "Crosshair Enabled" : "Crosshair Paused",
                isSelected: appState.settings.enabled
            ),
            action: #selector(toggleCrosshairPower),
            keyEquivalent: ""
        )
        applyShortcut(to: toggleItem, for: .toggleCrosshair)
        settingsMenu.addItem(toggleItem)

        let enableItem = NSMenuItem(title: "Enable Crosshair", action: #selector(enableCrosshairAction), keyEquivalent: "")
        applyShortcut(to: enableItem, for: .enableCrosshair)
        settingsMenu.addItem(enableItem)

        let pauseItem = NSMenuItem(title: "Pause Crosshair", action: #selector(pauseCrosshairAction), keyEquivalent: "")
        applyShortcut(to: pauseItem, for: .pauseCrosshair)
        settingsMenu.addItem(pauseItem)

        let cycleStyleItem = NSMenuItem(title: "Cycle Next Highlight Style", action: #selector(cycleHighlightStyleAction), keyEquivalent: "")
        applyShortcut(to: cycleStyleItem, for: .cycleHighlightStyle)
        settingsMenu.addItem(cycleStyleItem)

        let loginItem = NSMenuItem(
            title: ButtonLabelFormatter.format("Launch at Login", isSelected: appState.settings.launchAtLogin),
            action: #selector(toggleLaunchAtLoginAction),
            keyEquivalent: ""
        )
        applyShortcut(to: loginItem, for: .toggleLaunchAtLogin)
        settingsMenu.addItem(loginItem)

        let resetItem = NSMenuItem(title: "Reset Settings to Defaults", action: #selector(resetToDefaultsAction), keyEquivalent: "")
        applyShortcut(to: resetItem, for: .resetToDefaults)
        settingsMenu.addItem(resetItem)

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
        let minimizeItem = NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "")
        applyShortcut(to: minimizeItem, for: .minimizeWindow)
        windowMenu.addItem(minimizeItem)
        windowMenu.addItem(NSMenuItem(title: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: ""))
        windowItem.submenu = windowMenu
        mainMenu.addItem(windowItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }
}
