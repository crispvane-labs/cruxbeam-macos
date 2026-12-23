import AppKit
import CruxbeamCore
import Foundation
import ServiceManagement
import UniformTypeIdentifiers

@MainActor
final class AppState: ObservableObject {
    private static let defaultsKey = "cruxbeam_macos_settings_v1"

    @Published var settings: CrosshairSettings {
        didSet {
            persist()
            applyWindowAppearance()
        }
    }

    @Published var accessibilityTrusted: Bool = AXIsProcessTrusted()
    @Published var screenCaptureTrusted: Bool = CGPreflightScreenCaptureAccess()
    @Published var statusMessage: String = "Add spreadsheet apps with '+' to configure Cruxbeam."
    @Published var diagnosticLine: String = "Ready — switch to an added spreadsheet app and click a cell."

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
           let decoded = try? JSONDecoder().decode(CrosshairSettings.self, from: data) {
            self.settings = decoded
        } else {
            self.settings = .default
        }
        applyWindowAppearance()
    }

    func persist() {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
    }

    func applyWindowAppearance() {
        switch settings.appearanceMode {
        case .auto:
            NSApp?.appearance = nil
        case .light:
            NSApp?.appearance = NSAppearance(named: .aqua)
        case .dark:
            NSApp?.appearance = NSAppearance(named: .darkAqua)
        }
    }

    func refreshAccessibilityStatus() {
        accessibilityTrusted = AXIsProcessTrusted()
        screenCaptureTrusted = CGPreflightScreenCaptureAccess()
    }

    func openScreenRecordingSettings() {
        _ = CGRequestScreenCaptureAccess()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
        refreshAccessibilityStatus()
    }

    func openAccessibilitySettings() {
        // Trigger native macOS TCC prompt so Cruxbeam.app is registered in Privacy & Security -> Accessibility
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        refreshAccessibilityStatus()
    }

    func resetToDefaults() {
        if settings.launchAtLogin {
            try? SMAppService.mainApp.unregister()
        }
        settings = .default
        statusMessage = "Defaults restored. Shortcut: Option+Shift+C"
    }

    func toggleLaunchAtLogin() {
        let target = !settings.launchAtLogin
        do {
            if target {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            settings.launchAtLogin = target
            statusMessage = target ? "Launch at Login enabled." : "Launch at Login disabled."
        } catch {
            statusMessage = "Move Cruxbeam.app to /Applications to enable Launch at Login."
        }
    }

    func presentAppPicker() {
        let panel = NSOpenPanel()
        panel.title = "Select Spreadsheet App(s)"
        panel.message = "Choose one or more macOS apps (for example, Microsoft Excel or Apple Numbers)."
        panel.prompt = "Add App"
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)

        guard panel.runModal() == .OK else { return }
        var addedCount = 0
        for url in panel.urls {
            guard let bundle = Bundle(url: url),
                  let bundleID = bundle.bundleIdentifier,
                  !bundleID.isEmpty else {
                continue
            }
            let displayName = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? url.deletingPathExtension().lastPathComponent

            settings.addOrUpdateApp(
                TrackedApp(
                    bundleIdentifier: bundleID,
                    displayName: displayName,
                    bundlePath: url.path,
                    isEnabled: true
                )
            )
            addedCount += 1
        }
        if addedCount > 0 {
            statusMessage = addedCount == 1 ? "Added 1 spreadsheet app." : "Added \(addedCount) spreadsheet apps."
        }
    }
}
