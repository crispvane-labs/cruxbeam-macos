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
        }
    }

    @Published var accessibilityTrusted: Bool = AXIsProcessTrusted()
    @Published var screenCaptureTrusted: Bool = CGPreflightScreenCaptureAccess()
    @Published var activeForegroundBundleID: String? = nil
    @Published var isRecordingShortcut: Bool = false
    @Published var rejectedShortcuts: Set<ShortcutAction> = []
    @Published var statusMessage: String = "No shortcut keys assigned by default. Use Settings → Shortcut Mapping to customize."
    @Published var diagnosticLine: String = "Ready — switch to an added spreadsheet app and select a cell."

    var onOpenShortcutMapping: (() -> Void)?

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
           let decoded = try? JSONDecoder().decode(CrosshairSettings.self, from: data) {
            self.settings = decoded
        } else {
            self.settings = .default
        }
        persist()
    }

    func persist() {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
    }

    func refreshAccessibilityStatus() {
        let ax = AXIsProcessTrusted()
        let sc = CGPreflightScreenCaptureAccess()
        if accessibilityTrusted != ax {
            accessibilityTrusted = ax
        }
        if screenCaptureTrusted != sc {
            screenCaptureTrusted = sc
        }
    }

    func setDiagnosticLineIfChanged(_ line: String) {
        if diagnosticLine != line {
            diagnosticLine = line
        }
    }

    func openScreenRecordingSettings() {
        _ = CGRequestScreenCaptureAccess()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
        refreshAccessibilityStatus()
    }

    func openAccessibilitySettings() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        refreshAccessibilityStatus()
    }

    func resetToDefaults() {
        var loginUnregisterWarning = false
        if settings.launchAtLogin {
            do {
                try SMAppService.mainApp.unregister()
            } catch {
                loginUnregisterWarning = true
            }
        }
        settings = .default
        if loginUnregisterWarning {
            statusMessage = "Defaults restored (zero shortcuts). Launch at Login could not be unregistered automatically."
        } else {
            statusMessage = "Defaults restored. Zero shortcuts assigned by default."
        }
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
            statusMessage = "Unable to update Launch at Login (\(error.localizedDescription)). Ensure Cruxbeam.app is in /Applications."
        }
    }

    func isCurrentlyForegroundActive(_ app: TrackedApp) -> Bool {
        guard let fg = activeForegroundBundleID, app.isEnabled, app.isSupportedSpreadsheet else {
            return false
        }
        if app.id.caseInsensitiveCompare(fg) == .orderedSame {
            return true
        }
        return SpreadsheetAppCatalog.isAppleNumbers(bundleIdentifier: app.id)
            && SpreadsheetAppCatalog.isAppleNumbers(bundleIdentifier: fg)
    }

    func presentAppPicker() {
        let panel = NSOpenPanel()
        panel.title = "Select Spreadsheet App(s)"
        panel.message = "Choose one or more macOS spreadsheet apps (such as Microsoft Excel or Apple Numbers). Non-spreadsheet apps remain inactive."
        panel.prompt = "Add App"
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)

        guard panel.runModal() == .OK else { return }
        var addedSpreadsheets = 0
        var ignoredNonSpreadsheets = 0
        for url in panel.urls {
            guard let bundle = Bundle(url: url),
                  let bundleID = bundle.bundleIdentifier,
                  !bundleID.isEmpty else {
                continue
            }
            let displayName = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? url.deletingPathExtension().lastPathComponent

            let isSpreadsheet = SpreadsheetAppCatalog.isSupportedSpreadsheetApp(bundleIdentifier: bundleID)
            settings.addOrUpdateApp(
                TrackedApp(
                    bundleIdentifier: bundleID,
                    displayName: displayName,
                    bundlePath: "",
                    isEnabled: isSpreadsheet
                )
            )
            if isSpreadsheet {
                addedSpreadsheets += 1
            } else {
                ignoredNonSpreadsheets += 1
            }
        }
        if ignoredNonSpreadsheets > 0 {
            statusMessage = "Added \(addedSpreadsheets) spreadsheet app(s); \(ignoredNonSpreadsheets) non-spreadsheet app(s) kept inactive."
        } else if addedSpreadsheets > 0 {
            statusMessage = addedSpreadsheets == 1
                ? "Added 1 spreadsheet app (active only when in foreground)."
                : "Added \(addedSpreadsheets) spreadsheet apps (only 1 foreground app active at a time)."
        }
    }
}
