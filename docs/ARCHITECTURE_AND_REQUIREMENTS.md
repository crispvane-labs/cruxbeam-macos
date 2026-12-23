# Cruxbeam for macOS (`v0.6.0`) — Architecture & Locked Requirements

## 1. Product Purpose & Channel
- **App Name:** Cruxbeam (`com.crispvanelabs.cruxbeam`, Swift 6.4, `arm64`, macOS 14.0+ Direct Notarized distribution channel — non-sandboxed because Apple Guideline 2.4.5 prohibits sandboxed Mac App Store apps from inspecting other applications via Accessibility `AXUIElement`).
- **Core Function:** Draws a non-destructive 4-strip `+` crosshair (leaving the active cell unobstructed) across the active row and column in supported macOS spreadsheet apps (such as Microsoft Excel and Apple Numbers).
- **Zero-PII & Local-First:** Zero accounts, zero telemetry, zero network requests, zero personal names/emails/Team IDs/local home paths anywhere in source code, scripts, docs, UserDefaults, or stripped `--adhoc` release binaries (`strip -S` + `scripts/scan_for_pii.sh`).

## 2. Locked Behavioral & Exclusivity Requirements
1. **Spreadsheet Apps Only:** Non-spreadsheet apps remain permanently inactive even if added via `+ Add App`. Multi-document office suites (LibreOffice, OpenOffice, NeoOffice, Collabora, ONLYOFFICE, WPS) require positive spreadsheet window evidence (`Calc`, `Spreadsheets`, or spreadsheet extension) and block Writer/Impress/Draw/Math/Base/PDF windows.
2. **Single Foreground App & Single Foreground Spreadsheet Only:**
   - Active in **only one app at a time** — strictly the single active foreground (`NSWorkspace.shared.frontmostApplication`, `isActive == true`) spreadsheet app.
   - Active in **only the single active foreground spreadsheet document window** (strictly `AXFocusedWindow` matching frontmost layer-`0` on-screen window; ScreenCaptureKit capture fails closed on exact window ID).
   - Clicks unlock a window only via `GridClickPolicy` (landed on that window's grid with no menu/popover/gallery in front), and moving/scrolling an untouched window uses relative `SelectionSignature` so blank spreadsheets remain unhighlighted until real cell interaction.
   - `ExcelGridDetector` detects the first thin active column/row header green bar (rejecting thick green table headers/cell fills), and `ExcelPlacement` hides the crosshair when the active cell scrolls out of view.
3. **Highlight Styles (3 Full-Width Rounded Buttons):**
   - `System Light Blue` (default, `CrosshairOverlayPanel.appearance = .aqua` so Settings theme never tints it)
   - `Black Highlight / White Text` (true `#000000` bg + `#FFFFFF` text via single-window `ScreenCaptureKit` + `CIColorInvert`)
   - `White Highlight / Black Text` (single-window capture with crisp border on light sheets / inverted on dark sheets)
4. **Settings Window Appearance (`Switch Light/Dark modes`):**
   - `Auto mode`, `Light mode`, `Dark mode` scoped per-window via SwiftUI `.preferredColorScheme` on Settings, Shortcut Mapping, and Help windows.
5. **Menu Bar, Help & Shortcut Mapping (`v0.6.0`):**
   - Alphabetized menu bar (`Cruxbeam`, `Edit`, `File`, `Help`, `Settings`, `View`, `Window`), zero Search Operator Help items, typing in `Search Help` returns directly from open topic to results.
   - Zero default shortcuts across all global hotkeys and menu bar items; `Settings` → `Shortcut Mapping` manages 22 functions with active-layout key support, `Esc` cancel, window-resign auto-cancel, VoiceOver announcements, conflict reassignment, and macOS rejection indicators.
   - 0.5 s global Accessibility messaging timeout and automatic `AXEnhancedUserInterface` restoration on pause/quit.

## 3. Build, Test & Installer Pipeline (4-Way Cross-AI Audited)
- Unit tests: `swift test --disable-sandbox` (`CruxbeamCoreTests`).
- App bundle build: `./scripts/build_app.sh` (explicit `--arch arm64`, `strip -S`, `actool` check, `NSAccessibilityUsageDescription` + `NSScreenCaptureUsageDescription`, Hardened Runtime + `--timestamp` for Developer ID).
- Installer DMG build: `./scripts/create_installer_dmg.sh` (`--adhoc` enforces `scan_for_pii.sh`, uses `diskutil image` with `hdiutil` APFS fallback, read-only mount + codesign verification, and basename-only `.sha256`).
- Apple Notarization & Stapling: `./scripts/notarize_dmg.sh --profile cruxbeam-notary` (`xcrun notarytool submit --wait`, `xcrun stapler staple` + `validate` on both `.app` and `.dmg`, `spctl -a -vvv -t exec`, and refreshed basename-only `.sha256`).
