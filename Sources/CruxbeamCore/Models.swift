import Foundation

public enum HighlightStyle: String, Codable, CaseIterable, Sendable {
    case systemLightBlue = "light-blue"
    case blackHighlightWhiteText = "black-bg-white-text"
    case whiteHighlightBlackText = "white-bg-black-text"

    public var displayTitle: String {
        switch self {
        case .systemLightBlue:
            return "System Light Blue"
        case .blackHighlightWhiteText:
            return "Black Highlight / White Text"
        case .whiteHighlightBlackText:
            return "White Highlight / Black Text"
        }
    }
}

public enum AppearanceMode: String, Codable, CaseIterable, Sendable {
    case auto = "auto"
    case light = "light"
    case dark = "dark"

    public var displayTitle: String {
        switch self {
        case .auto:
            return "Auto mode"
        case .light:
            return "Light mode"
        case .dark:
            return "Dark mode"
        }
    }
}

public enum ShortcutScope: String, Codable, Sendable {
    case globalAndMenu = "global"
    case appMenuOnly = "app-menu"

    public var scopeDescription: String {
        switch self {
        case .globalAndMenu:
            return "Global & Menu (works inside active spreadsheet)"
        case .appMenuOnly:
            return "App Menu (active when Cruxbeam is focused)"
        }
    }
}

public enum ShortcutCategory: String, CaseIterable, Sendable {
    case crosshairControl = "Crosshair Control"
    case highlightStyle = "Highlight Styles"
    case settingsAndApps = "Spreadsheet Apps & Settings"
    case appearance = "Settings Window Appearance"
    case helpAndWindows = "Help & Window Actions"
}

/// Complete catalog of mappable functions in Cruxbeam. Zero shortcuts are assigned by default.
public enum ShortcutAction: String, Codable, CaseIterable, Identifiable, Sendable {
    // 1. Crosshair Control
    case toggleCrosshair = "toggle_crosshair"
    case enableCrosshair = "enable_crosshair"
    case pauseCrosshair = "pause_crosshair"

    // 2. Highlight Styles
    case styleSystemLightBlue = "style_system_light_blue"
    case styleBlackWhite = "style_black_white"
    case styleWhiteBlack = "style_white_black"
    case cycleHighlightStyle = "cycle_highlight_style"

    // 3. Spreadsheet Apps & Settings
    case openSettingsWindow = "open_settings_window"
    case openShortcutMapping = "open_shortcut_mapping"
    case addSpreadsheetApp = "add_spreadsheet_app"
    case toggleLaunchAtLogin = "toggle_launch_at_login"
    case resetToDefaults = "reset_to_defaults"

    // 4. Settings Window Appearance
    case appearanceAuto = "appearance_auto"
    case appearanceLight = "appearance_light"
    case appearanceDark = "appearance_dark"
    case cycleAppearanceMode = "cycle_appearance_mode"

    // 5. Help & Window Actions
    case openSearchHelp = "open_search_help"
    case showAboutCruxbeam = "show_about_cruxbeam"
    case minimizeWindow = "minimize_window"
    case closeWindow = "close_window"
    case hideCruxbeam = "hide_cruxbeam"
    case quitCruxbeam = "quit_cruxbeam"

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .toggleCrosshair:
            return "Toggle Crosshair Enabled / Paused"
        case .enableCrosshair:
            return "Enable Crosshair"
        case .pauseCrosshair:
            return "Pause Crosshair"
        case .styleSystemLightBlue:
            return "Highlight Style: System Light Blue"
        case .styleBlackWhite:
            return "Highlight Style: Black Highlight / White Text"
        case .styleWhiteBlack:
            return "Highlight Style: White Highlight / Black Text"
        case .cycleHighlightStyle:
            return "Cycle Next Highlight Style"
        case .openSettingsWindow:
            return "Open Settings Window"
        case .openShortcutMapping:
            return "Open Shortcut Mapping"
        case .addSpreadsheetApp:
            return "Add Spreadsheet App (+)"
        case .toggleLaunchAtLogin:
            return "Toggle Launch at Login"
        case .resetToDefaults:
            return "Reset Settings to Defaults"
        case .appearanceAuto:
            return "Appearance: Auto mode"
        case .appearanceLight:
            return "Appearance: Light mode"
        case .appearanceDark:
            return "Appearance: Dark mode"
        case .cycleAppearanceMode:
            return "Cycle Appearance (Auto / Light / Dark)"
        case .openSearchHelp:
            return "Open Search Help"
        case .showAboutCruxbeam:
            return "About Cruxbeam"
        case .minimizeWindow:
            return "Minimize Cruxbeam Window"
        case .closeWindow:
            return "Close Cruxbeam Window"
        case .hideCruxbeam:
            return "Hide Cruxbeam"
        case .quitCruxbeam:
            return "Quit Cruxbeam"
        }
    }

    public var category: ShortcutCategory {
        switch self {
        case .toggleCrosshair, .enableCrosshair, .pauseCrosshair:
            return .crosshairControl
        case .styleSystemLightBlue, .styleBlackWhite, .styleWhiteBlack, .cycleHighlightStyle:
            return .highlightStyle
        case .openSettingsWindow, .openShortcutMapping, .addSpreadsheetApp, .toggleLaunchAtLogin, .resetToDefaults:
            return .settingsAndApps
        case .appearanceAuto, .appearanceLight, .appearanceDark, .cycleAppearanceMode:
            return .appearance
        case .openSearchHelp, .showAboutCruxbeam, .minimizeWindow, .closeWindow, .hideCruxbeam, .quitCruxbeam:
            return .helpAndWindows
        }
    }

    public var scope: ShortcutScope {
        switch self {
        case .toggleCrosshair, .enableCrosshair, .pauseCrosshair,
             .styleSystemLightBlue, .styleBlackWhite, .styleWhiteBlack, .cycleHighlightStyle,
             .openSettingsWindow, .openShortcutMapping:
            return .globalAndMenu
        case .addSpreadsheetApp, .toggleLaunchAtLogin, .resetToDefaults,
             .appearanceAuto, .appearanceLight, .appearanceDark, .cycleAppearanceMode,
             .openSearchHelp, .showAboutCruxbeam, .minimizeWindow, .closeWindow, .hideCruxbeam, .quitCruxbeam:
            return .appMenuOnly
        }
    }

    public var hotKeyNumericID: UInt32 {
        UInt32((Self.allCases.firstIndex(of: self) ?? 0) + 1)
    }

    public static func actions(in category: ShortcutCategory) -> [ShortcutAction] {
        allCases.filter { $0.category == category }
    }
}

/// Represents a user-assigned keyboard shortcut combination.
public struct ShortcutBinding: Codable, Equatable, Hashable, Sendable {
    public let keyCode: UInt16
    public let keyDisplay: String
    public let menuKeyEquivalent: String
    public let control: Bool
    public let option: Bool
    public let shift: Bool
    public let command: Bool

    public init(
        keyCode: UInt16,
        keyDisplay: String,
        menuKeyEquivalent: String,
        control: Bool = false,
        option: Bool = false,
        shift: Bool = false,
        command: Bool = false
    ) {
        self.keyCode = keyCode
        self.keyDisplay = keyDisplay
        self.menuKeyEquivalent = menuKeyEquivalent
        self.control = control
        self.option = option
        self.shift = shift
        self.command = command
    }

    public var displayString: String {
        var parts = ""
        if control { parts += "⌃" }
        if option { parts += "⌥" }
        if shift { parts += "⇧" }
        if command { parts += "⌘" }
        parts += keyDisplay
        return parts
    }

    public var isFunctionKey: Bool {
        Self.functionKeyLabels[keyCode] != nil
    }

    /// Requires Command (⌘), Option (⌥), or Control (⌃), OR a dedicated Function key (F1–F19),
    /// preventing accidental plain single-letter bindings that would interfere with spreadsheet typing.
    public var isValidShortcut: Bool {
        guard !keyDisplay.isEmpty, !Self.modifierOnlyKeyCodes.contains(keyCode) else {
            return false
        }
        return command || option || control || isFunctionKey
    }

    ///Compares key + modifiers so duplicate bindings can be detected reliably.
    public func matchesKeyCombo(_ other: ShortcutBinding) -> Bool {
        keyCode == other.keyCode
            && control == other.control
            && option == other.option
            && shift == other.shift
            && command == other.command
    }

    public static let modifierOnlyKeyCodes: Set<UInt16> = [
        54, 55, // Right/Left Command
        56, 60, // Left/Right Shift
        57,     // Caps Lock
        58, 61, // Left/Right Option
        59, 62, // Left/Right Control
        63      // Fn
    ]

    public static let functionKeyLabels: [UInt16: (label: String, scalar: UInt32)] = [
        122: ("F1", 0xF704),
        120: ("F2", 0xF705),
        99:  ("F3", 0xF706),
        118: ("F4", 0xF707),
        96:  ("F5", 0xF708),
        97:  ("F6", 0xF709),
        98:  ("F7", 0xF70A),
        100: ("F8", 0xF70B),
        101: ("F9", 0xF70C),
        109: ("F10", 0xF70D),
        103: ("F11", 0xF70E),
        111: ("F12", 0xF70F),
        105: ("F13", 0xF710),
        107: ("F14", 0xF711),
        113: ("F15", 0xF712),
        106: ("F16", 0xF713),
        64:  ("F17", 0xF714),
        79:  ("F18", 0xF715),
        80:  ("F19", 0xF716)
    ]

    private static let ansiKeyTable: [UInt16: (label: String, equiv: String)] = [
        0: ("A", "a"), 1: ("S", "s"), 2: ("D", "d"), 3: ("F", "f"), 4: ("H", "h"),
        5: ("G", "g"), 6: ("Z", "z"), 7: ("X", "x"), 8: ("C", "c"), 9: ("V", "v"),
        11: ("B", "b"), 12: ("Q", "q"), 13: ("W", "w"), 14: ("E", "e"), 15: ("R", "r"),
        16: ("Y", "y"), 17: ("T", "t"), 18: ("1", "1"), 19: ("2", "2"), 20: ("3", "3"),
        21: ("4", "4"), 22: ("6", "6"), 23: ("5", "5"), 24: ("=", "="), 25: ("9", "9"),
        26: ("7", "7"), 27: ("-", "-"), 28: ("8", "8"), 29: ("0", "0"), 30: ("]", "]"),
        31: ("O", "o"), 32: ("U", "u"), 33: ("[", "["), 34: ("I", "i"), 35: ("P", "p"),
        36: ("↩", "\r"), 37: ("L", "l"), 38: ("J", "j"), 39: ("'", "'"), 40: ("K", "k"),
        41: (";", ";"), 42: ("\\", "\\"), 43: (",", ","), 44: ("/", "/"), 45: ("N", "n"),
        46: ("M", "m"), 47: (".", "."), 48: ("⇥", "\t"), 49: ("Space", " "), 50: ("`", "`"),
        123: ("←", "\u{F702}"), 124: ("→", "\u{F703}"), 125: ("↓", "\u{F701}"), 126: ("↑", "\u{F700}")
    ]

    /// Builds a validated `ShortcutBinding` from a hardware `keyCode`, optional fallback character, and modifiers.
    public static func fromKeyEvent(
        keyCode: UInt16,
        charactersIgnoringModifiers: String?,
        control: Bool,
        option: Bool,
        shift: Bool,
        command: Bool
    ) -> ShortcutBinding? {
        guard !modifierOnlyKeyCodes.contains(keyCode) else { return nil }

        let label: String
        let equiv: String
        if let fn = functionKeyLabels[keyCode], let scalar = UnicodeScalar(fn.scalar) {
            label = fn.label
            equiv = String(Character(scalar))
        } else if let known = ansiKeyTable[keyCode] {
            label = known.label
            equiv = known.equiv
        } else if let raw = charactersIgnoringModifiers?.trimmingCharacters(in: .whitespacesAndNewlines),
                  let first = raw.first {
            label = String(first).uppercased()
            equiv = String(first).lowercased()
        } else {
            return nil
        }

        let candidate = ShortcutBinding(
            keyCode: keyCode,
            keyDisplay: label,
            menuKeyEquivalent: equiv,
            control: control,
            option: option,
            shift: shift,
            command: command
        )
        return candidate.isValidShortcut ? candidate : nil
    }
}

/// Canonical registry of macOS spreadsheet applications eligible for Cruxbeam highlighting.
/// Non-spreadsheet apps are never activated even if added in the '+' app picker.
public enum SpreadsheetAppCatalog {
    public static let supportedBundleIdentifiers: Set<String> = [
        "com.microsoft.excel",
        "com.apple.numbers",
        "com.apple.iwork.numbers",
        "org.libreoffice.script",
        "org.openoffice.script",
        "org.neooffice.neooffice",
        "com.collabora.libreoffice-free",
        "com.collabora.office",
        "asc.onlyoffice.onlyoffice",
        "com.kingsoft.wpsoffice.mac",
        "org.gnome.gnumeric",
        "com.tablecruncher.tablecruncher",
        "com.moderncsv.moderncsv",
        "com.tadviewer.tad"
    ]

    public static func isSupportedSpreadsheetApp(bundleIdentifier: String?) -> Bool {
        guard let raw = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !raw.isEmpty else {
            return false
        }
        return supportedBundleIdentifiers.contains(raw)
    }

    public static func isMicrosoftExcel(bundleIdentifier: String?) -> Bool {
        guard let raw = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return false
        }
        return raw.caseInsensitiveCompare("com.microsoft.Excel") == .orderedSame
    }

    public static func isAppleNumbers(bundleIdentifier: String?) -> Bool {
        guard let raw = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
            return false
        }
        return raw == "com.apple.numbers" || raw == "com.apple.iwork.numbers"
    }
}

public struct TrackedApp: Codable, Identifiable, Equatable, Sendable {
    public let id: String // CFBundleIdentifier
    public var displayName: String
    public var bundlePath: String
    public var isEnabled: Bool

    public var isSupportedSpreadsheet: Bool {
        SpreadsheetAppCatalog.isSupportedSpreadsheetApp(bundleIdentifier: id)
    }

    public init(bundleIdentifier: String, displayName: String, bundlePath: String, isEnabled: Bool = true) {
        self.id = bundleIdentifier
        self.displayName = displayName
        self.bundlePath = bundlePath
        self.isEnabled = isEnabled
    }

    public static let microsoftExcelPreset = TrackedApp(
        bundleIdentifier: "com.microsoft.Excel",
        displayName: "Microsoft Excel",
        bundlePath: "/Applications/Microsoft Excel.app",
        isEnabled: true
    )

    public static let appleNumbersPreset = TrackedApp(
        bundleIdentifier: "com.apple.Numbers",
        displayName: "Numbers",
        bundlePath: "/Applications/Numbers Creator Studio.app",
        isEnabled: true
    )
}

public struct CrosshairSettings: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var highlightStyle: HighlightStyle
    public var appearanceMode: AppearanceMode // Applies strictly to Cruxbeam windows
    public var trackedApps: [TrackedApp]
    public var launchAtLogin: Bool
    /// User-configured shortcut bindings keyed by `ShortcutAction.rawValue`. Empty (`[:]`) by default!
    public var shortcutMappings: [String: ShortcutBinding]

    public init(
        enabled: Bool = true,
        highlightStyle: HighlightStyle = .systemLightBlue,
        appearanceMode: AppearanceMode = .auto,
        trackedApps: [TrackedApp] = [],
        launchAtLogin: Bool = false,
        shortcutMappings: [String: ShortcutBinding] = [:]
    ) {
        self.enabled = enabled
        self.highlightStyle = highlightStyle
        self.appearanceMode = appearanceMode
        self.trackedApps = trackedApps
        self.launchAtLogin = launchAtLogin
        self.shortcutMappings = shortcutMappings
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        self.highlightStyle = try c.decodeIfPresent(HighlightStyle.self, forKey: .highlightStyle) ?? .systemLightBlue
        self.appearanceMode = try c.decodeIfPresent(AppearanceMode.self, forKey: .appearanceMode) ?? .auto
        self.trackedApps = try c.decodeIfPresent([TrackedApp].self, forKey: .trackedApps) ?? []
        self.launchAtLogin = try c.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? false
        self.shortcutMappings = try c.decodeIfPresent([String: ShortcutBinding].self, forKey: .shortcutMappings) ?? [:]
    }

    public static let `default` = CrosshairSettings()

    public func shortcut(for action: ShortcutAction) -> ShortcutBinding? {
        shortcutMappings[action.rawValue]
    }

    /// Assigns `binding` to `action` (or clears when `binding == nil`), automatically unbinding any
    /// conflicting action that previously held the exact same key combination and returning that displaced action.
    @discardableResult
    public mutating func setShortcut(_ binding: ShortcutBinding?, for action: ShortcutAction) -> ShortcutAction? {
        guard let binding else {
            shortcutMappings.removeValue(forKey: action.rawValue)
            return nil
        }
        guard binding.isValidShortcut else { return nil }

        var displaced: ShortcutAction?
        for existingKey in Array(shortcutMappings.keys) where existingKey != action.rawValue {
            if let existing = shortcutMappings[existingKey], existing.matchesKeyCombo(binding) {
                shortcutMappings.removeValue(forKey: existingKey)
                displaced = ShortcutAction(rawValue: existingKey)
            }
        }
        shortcutMappings[action.rawValue] = binding
        return displaced
    }

    public mutating func clearAllShortcuts() {
        shortcutMappings.removeAll()
    }

    public mutating func addOrUpdateApp(_ app: TrackedApp) {
        let trimmedID = app.id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty else { return }
        let eligible = SpreadsheetAppCatalog.isSupportedSpreadsheetApp(bundleIdentifier: trimmedID)
        if let idx = trackedApps.firstIndex(where: { $0.id.caseInsensitiveCompare(trimmedID) == .orderedSame }) {
            trackedApps[idx].displayName = app.displayName
            trackedApps[idx].bundlePath = app.bundlePath
            trackedApps[idx].isEnabled = eligible ? true : false
        } else {
            trackedApps.append(
                TrackedApp(
                    bundleIdentifier: trimmedID,
                    displayName: app.displayName,
                    bundlePath: app.bundlePath,
                    isEnabled: eligible ? app.isEnabled : false
                )
            )
            trackedApps.sort { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        }
    }

    public mutating func toggleApp(bundleIdentifier: String) {
        guard let idx = trackedApps.firstIndex(where: { $0.id.caseInsensitiveCompare(bundleIdentifier) == .orderedSame }) else {
            return
        }
        guard SpreadsheetAppCatalog.isSupportedSpreadsheetApp(bundleIdentifier: trackedApps[idx].id) else {
            trackedApps[idx].isEnabled = false
            return
        }
        trackedApps[idx].isEnabled.toggle()
    }

    public mutating func removeApp(bundleIdentifier: String) {
        trackedApps.removeAll { $0.id.caseInsensitiveCompare(bundleIdentifier) == .orderedSame }
    }

    public func isTracking(bundleIdentifier: String?) -> Bool {
        guard enabled,
              let bid = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
              !bid.isEmpty,
              SpreadsheetAppCatalog.isSupportedSpreadsheetApp(bundleIdentifier: bid) else {
            return false
        }
        let targetIsNumbers = SpreadsheetAppCatalog.isAppleNumbers(bundleIdentifier: bid)
        return trackedApps.contains { item in
            guard item.isEnabled else { return false }
            if item.id.caseInsensitiveCompare(bid) == .orderedSame {
                return true
            }
            return targetIsNumbers && SpreadsheetAppCatalog.isAppleNumbers(bundleIdentifier: item.id)
        }
    }
}

public enum ButtonLabelFormatter {
    public static func format(_ title: String, isSelected: Bool) -> String {
        let clean = title.hasPrefix("✓ ") ? String(title.dropFirst(2)) : title
        return isSelected ? "✓ \(clean)" : clean
    }
}
