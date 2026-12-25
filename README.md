# Cruxbeam for macOS

**Cruxbeam for macOS** (`v0.6.1`) is a native Swift 6.4 Direct Notarized macOS utility that highlights the active row and column in a non-destructive `+` crosshair across user-selected macOS spreadsheet apps (such as **Microsoft Excel** and **Apple Numbers**).

## Key Capabilities
- **Single Foreground Spreadsheet Exclusivity:** Active strictly in **spreadsheet apps only** (non-spreadsheet apps remain inactive even if added in the `+` app picker; multi-document office suites require positive spreadsheet window evidence), active in **only one app at a time** (the single active foreground spreadsheet app), and active in **only the single active foreground spreadsheet document window** (excluding template choosers, home galleries, dialogs, background windows, and blank unclicked spreadsheets).
- **Zero Default Shortcuts & Custom Shortcut Mapping:** No keyboard shortcuts are assigned by default. Open **`Settings` → `Shortcut Mapping`** in the menu bar to assign, reassign, or clear custom shortcuts across 22 app functions (with AZERTY/international layout support, VoiceOver announcements, automatic conflict reassignment, and macOS rejection indicators).
- **`+` App Picker (Zero Local Path Persistence):** Add one or more macOS spreadsheet apps (`.app` bundles) from `/Applications`, toggle individual spreadsheet apps Enabled/Paused (preserving Paused state on re-add), or remove them at any time. Only bundle identifiers and enabled flags are stored locally in `UserDefaults`.
- **Highlight Styles:** `System Light Blue` (default, appearance-isolated), `Black Highlight / White Text` (true single-window `ScreenCaptureKit` + `CIColorInvert`), and `White Highlight / Black Text` (single-window capture with crisp border on light sheets).
- **Settings Window Appearance:** Pure monochrome `Switch Light/Dark modes` (`Auto mode`, `Light mode`, `Dark mode`) scoped strictly per-window to Cruxbeam windows (Settings, Shortcut Mapping, Help).
- **Zero-PII Local-First:** Zero accounts, zero telemetry, zero network requests, and stripped Mach-O debug-map paths (`strip -S`) verified by `scripts/scan_for_pii.sh`.

## Build, Test & Package

```bash
swift test --disable-sandbox
./scripts/build_app.sh
./scripts/create_installer_dmg.sh --adhoc
./scripts/notarize_dmg.sh --profile cruxbeam-notary
```

## Non-Affiliation
Cruxbeam is an independent project and is not affiliated with, sponsored by, or endorsed by Microsoft Corporation or Apple Inc. Microsoft Excel and Apple Numbers remain the property of their respective owners.
