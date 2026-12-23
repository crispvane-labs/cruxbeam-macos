# Cruxbeam for macOS (`v0.5.0`) — Architecture & Locked Requirements

## 1. Product Purpose & Channel
- **App Name:** Cruxbeam (`com.crispvanelabs.cruxbeam`, Swift 6.4, `arm64`, macOS 14.0+ Direct Notarized distribution channel — non-sandboxed because Apple Guideline 2.4.5 prohibits sandboxed Mac App Store apps from inspecting other applications via Accessibility `AXUIElement`).
- **Core Function:** Draws a non-destructive 4-strip `+` crosshair (leaving the active cell unobstructed) across the active row and column in supported macOS spreadsheet apps (such as Microsoft Excel and Apple Numbers).
- **Zero-PII & Local-First:** Zero accounts, zero telemetry, zero network requests, zero personal names/emails/Team IDs/local home paths anywhere in source code, scripts, docs, or release bundles.

## 2. Locked Behavioral & Exclusivity Requirements
1. **Spreadsheet Apps Only:** Even if a user adds non-spreadsheet apps (e.g., Safari, Word, Finder) via the `+ Add App` picker, Cruxbeam must never activate on them (`SpreadsheetAppCatalog.isSupportedSpreadsheetApp` enforced at both UI and runtime).
2. **Single Foreground App & Single Foreground Spreadsheet Only:**
   - Active in **only one app at a time** — strictly the single active foreground (`NSWorkspace.shared.frontmostApplication`, `isActive == true`) spreadsheet app.
   - Active in **only the single active foreground spreadsheet document window** (frontmost layer-`0` on-screen window matching `kAXFocusedWindowAttribute`), never background workbooks, never Home/Templates galleries, never Template Chooser, never dialogs/floating palettes.
   - Brand-new blank spreadsheets must remain unhighlighted on open until the user clicks a cell or changes cell selection.
3. **Highlight Styles (3 Full-Width Rounded Buttons):**
   - `System Light Blue` (default)
   - `Black Highlight / White Text` (true pure black `#000000` background + white `#FFFFFF` text via single-window `ScreenCaptureKit` `SCContentFilter(desktopIndependentWindow:)` + `CIColorInvert`, with zero translucent grey flash and zero `Cmd+Tab` app-icon leak)
   - `White Highlight / Black Text`
4. **Settings Window Appearance (`Switch Light/Dark modes`):**
   - `Auto mode`, `Light mode`, `Dark mode` — applies **exclusively** to Cruxbeam windows (Settings, Shortcut Mapping, Help), never to the spreadsheet crosshair.
   - Pure monochrome window backgrounds (`#FFFFFF` Light / `#000000` Dark) and pure monochrome text (`#000000` Light / `#FFFFFF` Dark).
   - Buttons: 4 rounded corners; Light Mode unselected `#000000` bg / `#FFFFFF` text, selected `#FFFFFF` bg / `#000000` text / `✓ ` prefix / `2px` `#000000` outline; Dark Mode unselected `#FFFFFF` bg / `#000000` text, selected `#000000` bg / `#FFFFFF` text / `✓ ` prefix / `2px` `#FFFFFF` outline.
5. **Menu Bar & Help Standards:**
   - Top-level menu bar headers sorted alphabetically after OS-mandatory `Cruxbeam`: `Edit`, `File`, `Help`, `Settings`, `View`, `Window`.
   - `About Cruxbeam` under `Cruxbeam` (not `Help`).
   - `Help` has `Search Help` (Boolean `AND`, `OR`, `NOT`, `-exclusion`, `"phrase"`) followed by 5 alphabetized topics; zero `Insert Search Operator` / `Search Operator & Command Reference` items; Help items open only the dedicated Help window without spawning a duplicate main window.
6. **Zero Default Shortcuts & `Settings` → `Shortcut Mapping`:**
   - Zero shortcut keys assigned by default across all global hotkeys and menu bar items.
   - `Settings` → `Shortcut Mapping` opens a dedicated window to assign, reassign (auto-resolving duplicates), cancel (`Esc`), clear (`Delete` / `Clear` / `Clear All`), and filter shortcuts across 22 app functions.
   - Rejects bare single-letter / `Shift`-only keys so spreadsheet typing is never hijacked.

## 3. Build, Test & Installer Pipeline
- Unit tests: `swift test --disable-sandbox` (`15 / 15` `XCTest` cases in `CruxbeamCoreTests`).
- App bundle build: `./scripts/build_app.sh` (compiles `CruxbeamMac`, builds `Assets.car` + `AppIcon.icns` via `xcrun actool`, generates `Info.plist`, codesigns).
- Installer DMG build: `./scripts/create_installer_dmg.sh` (or `--adhoc` for zero-PII audit builds) produces `dist/Cruxbeam-0.5.0-macOS-arm64.dmg` + `.sha256`.
