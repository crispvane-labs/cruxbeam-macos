import AppKit
import CruxbeamCore
import SwiftUI

struct SettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var appState: AppState

    private var windowBackground: Color {
        colorScheme == .dark ? .black : .white
    }

    private var textColor: Color {
        colorScheme == .dark ? .white : .black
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
        .onAppear {
            appState.refreshAccessibilityStatus()
        }
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Cruxbeam")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(textColor)
            Text("Crosshair Highlighter for macOS Spreadsheet Apps")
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
                Text("No apps added yet. Click '+ Add App' to choose Microsoft Excel, Apple Numbers, or any other spreadsheet app.")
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
                            Image(nsImage: NSWorkspace.shared.icon(forFile: app.bundlePath))
                                .resizable()
                                .frame(width: 24, height: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(app.displayName)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(textColor)
                                Text(app.id)
                                    .font(.system(size: 11))
                                    .foregroundStyle(textColor)
                            }
                            Spacer()
                            MonochromeButton(
                                title: app.isEnabled ? "Active" : "Paused",
                                isSelected: app.isEnabled,
                                fullWidth: false
                            ) {
                                appState.settings.toggleApp(bundleIdentifier: app.id)
                            }
                            MonochromeButton(
                                title: "Remove",
                                isSelected: false,
                                fullWidth: false
                            ) {
                                appState.settings.removeApp(bundleIdentifier: app.id)
                            }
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
            Text("Global Shortcut: Option+Shift+C")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(textColor)
            Text(appState.statusMessage)
                .font(.system(size: 12))
                .foregroundStyle(textColor)
        }
    }
}
