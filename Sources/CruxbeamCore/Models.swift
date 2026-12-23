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
    public var appearanceMode: AppearanceMode // Applies strictly to Cruxbeam settings window
    public var trackedApps: [TrackedApp]
    public var launchAtLogin: Bool

    public init(
        enabled: Bool = true,
        highlightStyle: HighlightStyle = .systemLightBlue,
        appearanceMode: AppearanceMode = .auto,
        trackedApps: [TrackedApp] = [],
        launchAtLogin: Bool = false
    ) {
        self.enabled = enabled
        self.highlightStyle = highlightStyle
        self.appearanceMode = appearanceMode
        self.trackedApps = trackedApps
        self.launchAtLogin = launchAtLogin
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        self.highlightStyle = try c.decodeIfPresent(HighlightStyle.self, forKey: .highlightStyle) ?? .systemLightBlue
        self.appearanceMode = try c.decodeIfPresent(AppearanceMode.self, forKey: .appearanceMode) ?? .auto
        self.trackedApps = try c.decodeIfPresent([TrackedApp].self, forKey: .trackedApps) ?? []
        self.launchAtLogin = try c.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? false
    }

    public static let `default` = CrosshairSettings()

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

    /// Returns true ONLY when global power is enabled, `bundleIdentifier` is a supported spreadsheet app,
    /// and that spreadsheet app is enabled in `trackedApps` (handling Apple Numbers' bundle ID alias).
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
