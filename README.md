# Cruxbeam for macOS

**Cruxbeam for macOS** (`v0.1.0`) is a native Swift 6.4 Direct Notarized macOS utility that highlights the active row and column in a non-destructive `+` crosshair across user-selected macOS spreadsheet apps (such as **Microsoft Excel** and **Apple Numbers**).

## Key Capabilities
- **`+` App Picker:** Add one or more macOS spreadsheet apps (`.app` bundles) from `/Applications` or any folder, toggle individual apps on/off, or remove them at any time.
- **Highlight Styles:** `System Light Blue` (default), `Black Highlight / White Text`, and `White Highlight / Black Text`.
- **Settings Window Appearance:** Pure monochrome `Switch Light/Dark modes` (`Auto mode`, `Light mode`, `Dark mode`) applying strictly to the Cruxbeam Settings window, with inverted selected button states and `✓ ` active prefixes.
- **Zero-PII Local-First:** Zero accounts, zero telemetry, zero Screen Recording permission required.

## Build & Test

```bash
swift test
./scripts/build_app.sh
```

## Non-Affiliation
Cruxbeam is an independent project and is not affiliated with, sponsored by, or endorsed by Microsoft Corporation or Apple Inc. Microsoft Excel and Apple Numbers remain the property of their respective owners.
