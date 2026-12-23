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

public struct TrackedApp: Codable, Identifiable, Equatable, Sendable {
    public let id: String // CFBundleIdentifier
    public var displayName: String
    public var bundlePath: String
    public var isEnabled: Bool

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
        bundleIdentifier: "com.apple.iWork.Numbers",
        displayName: "Numbers",
        bundlePath: "/Applications/Numbers.app",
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
        if let idx = trackedApps.firstIndex(where: { $0.id.caseInsensitiveCompare(trimmedID) == .orderedSame }) {
            trackedApps[idx].displayName = app.displayName
            trackedApps[idx].bundlePath = app.bundlePath
            trackedApps[idx].isEnabled = true
        } else {
            trackedApps.append(
                TrackedApp(
                    bundleIdentifier: trimmedID,
                    displayName: app.displayName,
                    bundlePath: app.bundlePath,
                    isEnabled: app.isEnabled
                )
            )
            trackedApps.sort { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        }
    }

    public mutating func toggleApp(bundleIdentifier: String) {
        guard let idx = trackedApps.firstIndex(where: { $0.id == bundleIdentifier }) else { return }
        trackedApps[idx].isEnabled.toggle()
    }

    public mutating func removeApp(bundleIdentifier: String) {
        trackedApps.removeAll { $0.id == bundleIdentifier }
    }

    public func isTracking(bundleIdentifier: String?) -> Bool {
        guard enabled, let bid = bundleIdentifier, !bid.isEmpty else { return false }
        return trackedApps.contains { $0.isEnabled && $0.id.caseInsensitiveCompare(bid) == .orderedSame }
    }
}

public enum ButtonLabelFormatter {
    public static func format(_ title: String, isSelected: Bool) -> String {
        let clean = title.hasPrefix("✓ ") ? String(title.dropFirst(2)) : title
        return isSelected ? "✓ \(clean)" : clean
    }
}
