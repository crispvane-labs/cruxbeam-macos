# Cruxbeam for macOS

**Cruxbeam for macOS** (`v0.5.0`) is a native Swift 6.4 Direct Notarized macOS utility that highlights the active row and column in a non-destructive `+` crosshair across user-selected macOS spreadsheet apps (such as **Microsoft Excel** and **Apple Numbers**).

## Key Capabilities
- **Single Foreground Spreadsheet Exclusivity:** Active strictly in **spreadsheet apps only** (non-spreadsheet apps remain inactive even if added in the `+` app picker), active in **only one app at a time** (the single active foreground spreadsheet app), and active in **only the single active foreground spreadsheet document window** (excluding template choosers, home galleries, background windows, and blank unclicked spreadsheets).
- **Zero Default Shortcuts & Custom Shortcut Mapping:** No keyboard shortcuts are assigned by default. Open **`Settings` → `Shortcut Mapping`** in the menu bar to assign, reassign, or clear custom shortcuts across 22 app functions (crosshair toggle/enable/pause, highlight styles, appearance modes, app picker, windows, and help).
- **`+` App Picker:** Add one or more macOS spreadsheet apps (`.app` bundles) from `/Applications` or any folder, toggle individual spreadsheet apps Enabled/Paused, or remove them at any time.
- **Highlight Styles:** `System Light Blue` (default), `Black Highlight / White Text` (true single-window `ScreenCaptureKit` + `CIColorInvert`), and `White Highlight / Black Text`.
- **Settings Window Appearance:** Pure monochrome `Switch Light/Dark modes` (`Auto mode`, `Light mode`, `Dark mode`) applying strictly to Cruxbeam windows, with inverted selected button states and `✓ ` active prefixes.
- **Zero-PII Local-First:** Zero accounts, zero telemetry, zero network requests.

## Build & Test

```bash
swift test --disable-sandbox
./scripts/build_app.sh
```

## Non-Affiliation
Cruxbeam is an independent project and is not affiliated with, sponsored by, or endorsed by Microsoft Corporation or Apple Inc. Microsoft Excel and Apple Numbers remain the property of their respective owners.
