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
        51: ("⌫", "\u{8}"), 117: ("⌦", "\u{7F}"), 76: ("⌤", "\u{3}"),
        115: ("↖", "\u{F729}"), 119: ("↘", "\u{F72B}"), 116: ("⇞", "\u{F72C}"), 121: ("⇟", "\u{F72D}"),
        123: ("←", "\u{F702}"), 124: ("→", "\u{F703}"), 125: ("↓", "\u{F701}"), 126: ("↑", "\u{F700}")
    ]

    private static func asciiLetter(_ characters: String?) -> String? {
        guard let characters, characters.count == 1, let first = characters.first,
              first.isASCII, first.isLetter else {
            return nil
        }
        return characters.lowercased()
    }

    /// Builds a validated `ShortcutBinding` from a hardware `keyCode`, active-layout characters, and modifiers.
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
        } else if let letter = asciiLetter(charactersIgnoringModifiers) {
            // Prefer the active keyboard layout letter (e.g., AZERTY key code 0 is "Q", not "A").
            label = letter.uppercased()
            equiv = letter
        } else if let known = ansiKeyTable[keyCode] {
            label = known.label
            equiv = known.equiv
        } else if let raw = charactersIgnoringModifiers?.trimmingCharacters(in: .whitespacesAndNewlines),
                  let first = raw.first,
                  first.unicodeScalars.allSatisfy({ $0.value > 0x20 && $0.value != 0x7F && !(0xE000...0xF8FF).contains($0.value) }) {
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

    /// Multi-document office suites that share one bundle ID across Writer/Presentation/Calc modules.
    /// These require positive spreadsheet evidence in the active window title to activate.
    private static let multiDocumentSuites: Set<String> = [
        "org.libreoffice.script",
        "org.openoffice.script",
        "org.neooffice.neooffice",
        "com.collabora.libreoffice-free",
        "com.collabora.office",
        "asc.onlyoffice.onlyoffice",
        "com.kingsoft.wpsoffice.mac"
    ]

    public static func isSupportedSpreadsheetApp(bundleIdentifier: String?) -> Bool {
        guard let raw = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !raw.isEmpty else {
            return false
        }
        return supportedBundleIdentifiers.contains(raw)
    }

    public static func isMultiDocumentSuite(bundleIdentifier: String?) -> Bool {
        guard let raw = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
            return false
        }
        return multiDocumentSuites.contains(raw)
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

    public static func canonicalDisplayName(bundleIdentifier: String) -> String? {
        if isMicrosoftExcel(bundleIdentifier: bundleIdentifier) { return "Microsoft Excel" }
        if isAppleNumbers(bundleIdentifier: bundleIdentifier) { return "Numbers" }
        switch bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "org.libreoffice.script": return "LibreOffice"
        case "org.openoffice.script": return "OpenOffice"
        case "org.neooffice.neooffice": return "NeoOffice"
        case "com.collabora.libreoffice-free", "com.collabora.office": return "Collabora Office"
        case "asc.onlyoffice.onlyoffice": return "ONLYOFFICE"
        case "com.kingsoft.wpsoffice.mac": return "WPS Office"
        case "org.gnome.gnumeric": return "Gnumeric"
        case "com.tablecruncher.tablecruncher": return "Tablecruncher"
        case "com.moderncsv.moderncsv": return "Modern CSV"
        case "com.tadviewer.tad": return "Tad"
        default: return nil
        }
    }
}

public struct TrackedApp: Codable, Identifiable, Equatable, Sendable {
    public let id: String // CFBundleIdentifier
    public var displayName: String
    public var bundlePath: String
    public var isEnabled: Bool

    /// Persist only bundle identifier and enabled flag so local filesystem paths are never stored in UserDefaults.
    private enum CodingKeys: String, CodingKey {
        case id
        case isEnabled
    }

    public var isSupportedSpreadsheet: Bool {
        SpreadsheetAppCatalog.isSupportedSpreadsheetApp(bundleIdentifier: id)
    }

    public init(bundleIdentifier: String, displayName: String, bundlePath: String, isEnabled: Bool = true) {
        self.id = bundleIdentifier
        self.displayName = displayName
        self.bundlePath = bundlePath
        self.isEnabled = isEnabled
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let bundleIdentifier = try container.decode(String.self, forKey: .id)
        let eligible = SpreadsheetAppCatalog.isSupportedSpreadsheetApp(bundleIdentifier: bundleIdentifier)
        let decodedEnabled = (try? container.decodeIfPresent(Bool.self, forKey: .isEnabled)) ?? true
        self.init(
            bundleIdentifier: bundleIdentifier,
            displayName: SpreadsheetAppCatalog.canonicalDisplayName(bundleIdentifier: bundleIdentifier) ?? bundleIdentifier,
            bundlePath: "",
            isEnabled: eligible ? decodedEnabled : false
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(isEnabled, forKey: .isEnabled)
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
    /// User-configured shortcut bindings keyed by `ShortcutAction.rawValue`. Empty (`[:]`) by default.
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
        sanitizePersistedState()
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // Resilient per-field decoding: one unreadable value never erases all other user preferences.
        func value<T: Decodable>(_ key: CodingKeys, default fallback: T) -> T {
            ((try? c.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback
        }
        self.enabled = value(.enabled, default: true)
        self.highlightStyle = value(.highlightStyle, default: .systemLightBlue)
        self.appearanceMode = value(.appearanceMode, default: .auto)
        self.trackedApps = value(.trackedApps, default: [])
        self.launchAtLogin = value(.launchAtLogin, default: false)
        self.shortcutMappings = value(.shortcutMappings, default: [String: ShortcutBinding]())
        sanitizePersistedState()
    }

    public static let `default` = CrosshairSettings()

    public func shortcut(for action: ShortcutAction) -> ShortcutBinding? {
        guard let binding = shortcutMappings[action.rawValue], binding.isValidShortcut else {
            return nil
        }
        return binding
    }

    /// Drops tampered or invalid shortcut entries and force-disables non-spreadsheet tracked apps.
    public mutating func sanitizePersistedState() {
        shortcutMappings = shortcutMappings.filter { key, binding in
            ShortcutAction(rawValue: key) != nil && binding.isValidShortcut
        }
        for idx in trackedApps.indices where !trackedApps[idx].isSupportedSpreadsheet {
            trackedApps[idx].isEnabled = false
        }
    }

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
            // Preserve an explicit Paused state when the same spreadsheet is re-added; force non-spreadsheets inactive.
            if !eligible {
                trackedApps[idx].isEnabled = false
            }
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
        // An exact bundle ID entry decides on its own so pausing it is never undone by an enabled alias.
        if let exact = trackedApps.first(where: { $0.id.caseInsensitiveCompare(bid) == .orderedSame }) {
            return exact.isEnabled
        }
        return SpreadsheetAppCatalog.isAppleNumbers(bundleIdentifier: bid) && trackedApps.contains {
            $0.isEnabled && SpreadsheetAppCatalog.isAppleNumbers(bundleIdentifier: $0.id)
        }
    }
}

public enum ButtonLabelFormatter {
    public static func format(_ title: String, isSelected: Bool) -> String {
        let clean = title.hasPrefix("✓ ") ? String(title.dropFirst(2)) : title
        return isSelected ? "✓ \(clean)" : clean
    }
}

/// Governs Cruxbeam's runtime timer and global input monitor footprint so non-spreadsheet
/// macOS usage (Spotlight typing, browser scrolling, coding) incurs zero 5 Hz polling and
/// zero global keyboard or scroll-wheel interception.
public enum TrackingRuntimeMode: String, Equatable, Sendable {
    case disabled
    case awaitingAccessibility
    case dormantNoSpreadsheetRunning
    case standbySpreadsheetRunning
    case activeSpreadsheetFrontmost

    public var heartbeatInterval: TimeInterval? {
        switch self {
        case .disabled, .dormantNoSpreadsheetRunning, .standbySpreadsheetRunning:
            return nil
        case .awaitingAccessibility:
            return 3.0
        case .activeSpreadsheetFrontmost:
            return 0.20
        }
    }

    public var attachesFullSpreadsheetMonitors: Bool {
        self == .activeSpreadsheetFrontmost
    }

    public var attachesStandbyClickMonitor: Bool {
        self == .standbySpreadsheetRunning
    }
}

public enum TrackingRuntimePolicy {
    public static func resolve(
        settings: CrosshairSettings,
        accessibilityTrusted: Bool,
        frontmostBundleID: String?,
        isOwnProcessFrontmost: Bool,
        runningBundleIDs: [String]
    ) -> TrackingRuntimeMode {
        guard settings.enabled else {
            return .disabled
        }
        guard accessibilityTrusted else {
            return .awaitingAccessibility
        }
        if !isOwnProcessFrontmost, settings.isTracking(bundleIdentifier: frontmostBundleID) {
            return .activeSpreadsheetFrontmost
        }
        let anyTrackedRunning = runningBundleIDs.contains { settings.isTracking(bundleIdentifier: $0) }
        return anyTrackedRunning ? .standbySpreadsheetRunning : .dormantNoSpreadsheetRunning
    }
}
