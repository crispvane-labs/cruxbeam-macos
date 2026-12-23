import AppKit
import CruxbeamCore
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var appState: AppState

    private var windowBackground: Color {
        colorScheme == .dark ? .black : .white
    }

    private var textColor: Color {
        colorScheme == .dark ? .white : .black
    }

    private var preferredColorScheme: ColorScheme? {
        switch appState.settings.appearanceMode {
        case .auto: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    private var shortcutSummaryText: String {
        let count = appState.settings.shortcutMappings.count
        if count == 0 {
            return "Shortcuts: None assigned by default (Settings → Shortcut Mapping)"
        }
        if let toggle = appState.settings.shortcut(for: .toggleCrosshair) {
            return "Shortcuts: \(count) assigned • Toggle Crosshair: \(toggle.displayString)"
        }
        return "Shortcuts: \(count) custom shortcut(s) assigned"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerSection
                powerSection
                trackedAppsSection
                highlightStyleSection
                appearanceSection
                footerSection
            }
            .padding(20)
        }
        .frame(minWidth: 420, idealWidth: 460, minHeight: 620)
        .background(windowBackground.ignoresSafeArea())
        .foregroundStyle(textColor)
        .preferredColorScheme(preferredColorScheme)
        .onAppear {
            appState.refreshAccessibilityStatus()
        }
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Cruxbeam")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(textColor)
            Text("Active in One Foreground Spreadsheet App & Single Active Spreadsheet Only")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(textColor)
        }
    }

    private var powerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            MonochromeButton(
                title: appState.settings.enabled ? "Crosshair Enabled" : "Crosshair Paused",
                isSelected: appState.settings.enabled
            ) {
                appState.settings.enabled.toggle()
            }
        }
    }

    private var trackedAppsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Spreadsheet Apps")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(textColor)
                Spacer()
                MonochromeButton(title: "+ Add App", isSelected: false, fullWidth: false) {
                    appState.presentAppPicker()
                }
                .accessibilityLabel("Add spreadsheet app")
            }

            if appState.settings.trackedApps.isEmpty {
                Text("No apps added yet. Click '+ Add App' to choose Microsoft Excel or Apple Numbers. Cruxbeam activates strictly in one foreground spreadsheet app and one active spreadsheet at a time.")
                    .font(.system(size: 12))
                    .foregroundStyle(textColor)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(textColor, lineWidth: 1)
                    )
            } else {
                VStack(spacing: 8) {
                    ForEach(appState.settings.trackedApps) { app in
                        HStack(spacing: 10) {
                            Image(nsImage: icon(for: app))
                                .resizable()
                                .frame(width: 24, height: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(app.displayName)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(textColor)
                                Text(roleSubtitle(for: app))
                                    .font(.system(size: 11))
                                    .foregroundStyle(textColor)
                            }
                            Spacer()
                            if app.isSupportedSpreadsheet {
                                MonochromeButton(
                                    title: app.isEnabled ? "Enabled" : "Paused",
                                    isSelected: app.isEnabled,
                                    fullWidth: false
                                ) {
                                    appState.settings.toggleApp(bundleIdentifier: app.id)
                                }
                                .accessibilityLabel("\(app.displayName): \(app.isEnabled ? "Enabled" : "Paused")")
                            } else {
                                MonochromeButton(
                                    title: "Inactive",
                                    isSelected: false,
                                    fullWidth: false
                                ) {
                                    appState.statusMessage = "\(app.displayName) is not a spreadsheet app and cannot be activated."
                                }
                                .accessibilityLabel("\(app.displayName): Non-spreadsheet inactive")
                            }
                            MonochromeButton(
                                title: "Remove",
                                isSelected: false,
                                fullWidth: false
                            ) {
                                appState.settings.removeApp(bundleIdentifier: app.id)
                            }
                            .accessibilityLabel("Remove \(app.displayName)")
                        }
                        .padding(10)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(textColor, lineWidth: 1)
                        )
                    }
                }
            }
        }
    }

    private func icon(for app: TrackedApp) -> NSImage {
        if !app.bundlePath.isEmpty {
            return NSWorkspace.shared.icon(forFile: app.bundlePath)
        }
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.id) {
            return NSWorkspace.shared.icon(forFile: appURL.path)
        }
        return NSWorkspace.shared.icon(for: .application)
    }

    private func roleSubtitle(for app: TrackedApp) -> String {
        guard app.isSupportedSpreadsheet else {
            return "\(app.id) • Non-spreadsheet (never active)"
        }
        guard app.isEnabled else {
            return "\(app.id) • Paused"
        }
        if appState.isCurrentlyForegroundActive(app) {
            return "\(app.id) • Active in Foreground"
        }
        return "\(app.id) • Standby (activates in foreground)"
    }

    private var highlightStyleSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Highlight Style")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(textColor)
            ForEach(HighlightStyle.allCases, id: \.self) { style in
                MonochromeButton(
                    title: style.displayTitle,
                    isSelected: appState.settings.highlightStyle == style
                ) {
                    appState.settings.highlightStyle = style
                }
            }
        }
    }

    private var appearanceSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Switch Light/Dark modes (Settings window)")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(textColor)
            ForEach(AppearanceMode.allCases, id: \.self) { mode in
                MonochromeButton(
                    title: mode.displayTitle,
                    isSelected: appState.settings.appearanceMode == mode
                ) {
                    appState.settings.appearanceMode = mode
                }
            }
        }
    }

    private var footerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            MonochromeButton(
                title: "Shortcut Mapping…",
                isSelected: !appState.settings.shortcutMappings.isEmpty
            ) {
                appState.onOpenShortcutMapping?()
            }
            MonochromeButton(
                title: "Launch at Login",
                isSelected: appState.settings.launchAtLogin
            ) {
                appState.toggleLaunchAtLogin()
            }
            if !appState.accessibilityTrusted {
                MonochromeButton(
                    title: "Grant macOS Accessibility Permission",
                    isSelected: false
                ) {
                    appState.openAccessibilitySettings()
                }
            }
            if !appState.screenCaptureTrusted {
                MonochromeButton(
                    title: "Grant Screen Recording",
                    isSelected: false
                ) {
                    appState.openScreenRecordingSettings()
                }
            }
            MonochromeButton(title: "Reset to Defaults", isSelected: false) {
                appState.resetToDefaults()
            }
            Text("Accessibility: \(appState.accessibilityTrusted ? "Granted ✓" : "Required") | Screen Recording: \(appState.screenCaptureTrusted ? "Granted ✓" : "Required")")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(textColor)
            Text("Diagnostics: \(appState.diagnosticLine)")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(textColor)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(textColor, lineWidth: 1)
                )
            Text(shortcutSummaryText)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(textColor)
            Text(appState.statusMessage)
                .font(.system(size: 12))
                .foregroundStyle(textColor)
        }
    }
}
