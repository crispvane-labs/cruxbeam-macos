import CoreGraphics
import CruxbeamCore
import XCTest

final class CruxbeamCoreTests: XCTestCase {
    func testTrackedAppAddDeduplicateToggleAndRemove() {
        var settings = CrosshairSettings.default
        XCTAssertTrue(settings.trackedApps.isEmpty)

        settings.addOrUpdateApp(.microsoftExcelPreset)
        settings.addOrUpdateApp(.appleNumbersPreset)
        XCTAssertEqual(settings.trackedApps.count, 2)
        XCTAssertEqual(settings.trackedApps.map(\.displayName), ["Microsoft Excel", "Numbers"])
        XCTAssertTrue(settings.isTracking(bundleIdentifier: "com.microsoft.Excel"))
        XCTAssertTrue(settings.isTracking(bundleIdentifier: "com.apple.Numbers"))
        // Alias compatibility for older macOS Numbers bundle ID
        XCTAssertTrue(settings.isTracking(bundleIdentifier: "com.apple.iWork.Numbers"))

        // Deduplicates case-insensitively by bundle ID
        settings.addOrUpdateApp(
            TrackedApp(
                bundleIdentifier: "COM.MICROSOFT.EXCEL",
                displayName: "Microsoft Excel",
                bundlePath: "/Applications/Microsoft Excel.app"
            )
        )
        XCTAssertEqual(settings.trackedApps.count, 2)

        // Toggle off pauses tracking without removing
        settings.toggleApp(bundleIdentifier: "com.microsoft.Excel")
        XCTAssertFalse(settings.isTracking(bundleIdentifier: "com.microsoft.Excel"))
        XCTAssertTrue(settings.isTracking(bundleIdentifier: "com.apple.Numbers"))

        // Remove deletes app
        settings.removeApp(bundleIdentifier: "com.microsoft.Excel")
        XCTAssertEqual(settings.trackedApps.count, 1)
        XCTAssertEqual(settings.trackedApps.first?.id, "com.apple.Numbers")
    }

    func testNonSpreadsheetAppsNeverActivateEvenWhenAddedInAppPicker() {
        var settings = CrosshairSettings.default
        let safari = TrackedApp(
            bundleIdentifier: "com.apple.Safari",
            displayName: "Safari",
            bundlePath: "/Applications/Safari.app",
            isEnabled: true
        )
        let word = TrackedApp(
            bundleIdentifier: "com.microsoft.Word",
            displayName: "Microsoft Word",
            bundlePath: "/Applications/Microsoft Word.app",
            isEnabled: true
        )
        settings.addOrUpdateApp(safari)
        settings.addOrUpdateApp(word)
        settings.addOrUpdateApp(.microsoftExcelPreset)

        // Non-spreadsheet apps are forced inactive and can never be toggled active
        XCTAssertFalse(settings.isTracking(bundleIdentifier: "com.apple.Safari"))
        XCTAssertFalse(settings.isTracking(bundleIdentifier: "com.microsoft.Word"))
        settings.toggleApp(bundleIdentifier: "com.apple.Safari")
        XCTAssertFalse(settings.isTracking(bundleIdentifier: "com.apple.Safari"))

        // Even if decoded from tampered JSON with isEnabled: true, runtime tracking rejects non-spreadsheets
        let tampered = CrosshairSettings(
            enabled: true,
            highlightStyle: .blackHighlightWhiteText,
            appearanceMode: .auto,
            trackedApps: [safari, .microsoftExcelPreset]
        )
        XCTAssertFalse(tampered.isTracking(bundleIdentifier: "com.apple.Safari"))
        XCTAssertTrue(tampered.isTracking(bundleIdentifier: "com.microsoft.Excel"))
    }

    func testButtonLabelFormatterAddsSingleActiveTick() {
        XCTAssertEqual(ButtonLabelFormatter.format("Auto mode", isSelected: true), "✓ Auto mode")
        XCTAssertEqual(ButtonLabelFormatter.format("✓ Auto mode", isSelected: true), "✓ Auto mode")
        XCTAssertEqual(ButtonLabelFormatter.format("✓ Auto mode", isSelected: false), "Auto mode")
    }

    func testHelpCatalogAlphabeticalAndExcludesAboutAndSearchOperators() {
        let titles = HelpCatalog.topics.map(\.title)
        let sorted = titles.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        XCTAssertEqual(titles, sorted)
        XCTAssertFalse(titles.contains("About"))
        XCTAssertFalse(titles.contains("Insert Search Operator"))
        XCTAssertFalse(titles.contains("Search Operator & Command Reference"))
        XCTAssertEqual(titles, [
            "Features and Usage guide",
            "Legal & Licenses",
            "Privacy & Security",
            "Report a Concern",
            "Third Party Notices & Consent"
        ])
    }

    func testHelpCatalogBooleanSearchIsCaseInsensitive() {
        XCTAssertEqual(HelpCatalog.search("").count, HelpCatalog.topics.count)
        let andHit = HelpCatalog.search("excel and numbers")
        XCTAssertTrue(andHit.contains { $0.id == "features-and-usage" })

        let orHit = HelpCatalog.search("vulnerability or trademark")
        XCTAssertTrue(orHit.contains { $0.id == "report-a-concern" })
        XCTAssertTrue(orHit.contains { $0.id == "legal-and-licenses" })

        let notHit = HelpCatalog.search("cruxbeam not privacy")
        XCTAssertFalse(notHit.contains { $0.id == "privacy-and-security" })
    }

    func testCrosshairGeometryLeavesActiveCellUnobstructed() {
        let viewport = CGRect(x: 100, y: 100, width: 800, height: 600)
        let cell = CGRect(x: 300, y: 250, width: 100, height: 24)
        let strips = CrosshairGeometry.computeStrips(viewport: viewport, selection: cell)
        XCTAssertNotNil(strips)
        XCTAssertEqual(strips?.top, CGRect(x: 300, y: 100, width: 100, height: 150))
        XCTAssertEqual(strips?.bottom, CGRect(x: 300, y: 274, width: 100, height: 426))
        XCTAssertEqual(strips?.left, CGRect(x: 100, y: 250, width: 200, height: 24))
        XCTAssertEqual(strips?.right, CGRect(x: 400, y: 250, width: 500, height: 24))
    }

    func testCrosshairGeometryReturnsNilOutsideViewport() {
        let viewport = CGRect(x: 100, y: 100, width: 400, height: 300)
        let offscreen = CGRect(x: 600, y: 200, width: 80, height: 20)
        XCTAssertNil(CrosshairGeometry.computeStrips(viewport: viewport, selection: offscreen))
    }

    func testCoordinateConverterQuartzToCocoa() {
        let primaryHeight: CGFloat = 1080
        let quartzCell = CGRect(x: 200, y: 150, width: 100, height: 24)
        let cocoaCell = CoordinateConverter.quartzToCocoa(rect: quartzCell, primaryScreenHeight: primaryHeight)
        XCTAssertEqual(cocoaCell, CGRect(x: 200, y: 906, width: 100, height: 24))
    }

    func testIsCellLikeSelectionFiltersOutWholeWindowAndTinyArtifacts() {
        let viewport = CGRect(x: 0, y: 0, width: 1000, height: 700)
        XCTAssertTrue(CrosshairGeometry.isCellLikeSelection(CGRect(x: 100, y: 100, width: 100, height: 22), within: viewport))
        XCTAssertFalse(CrosshairGeometry.isCellLikeSelection(CGRect(x: 0, y: 0, width: 950, height: 680), within: viewport))
        XCTAssertFalse(CrosshairGeometry.isCellLikeSelection(CGRect(x: 10, y: 10, width: 2, height: 2), within: viewport))
    }

    func testSettingsBackwardCompatibleDecodingDefaultsLaunchAtLoginFalse() throws {
        let legacyJSON = Data(#"{"enabled":true,"highlightStyle":"light-blue","appearanceMode":"auto","trackedApps":[]}"#.utf8)
        let decoded = try JSONDecoder().decode(CrosshairSettings.self, from: legacyJSON)
        XCTAssertFalse(decoded.launchAtLogin)

        var updated = decoded
        updated.launchAtLogin = true
        let encoded = try JSONEncoder().encode(updated)
        let roundTripped = try JSONDecoder().decode(CrosshairSettings.self, from: encoded)
        XCTAssertTrue(roundTripped.launchAtLogin)
    }

    func testUnionRectsAndRowColumnIntersectionAndClickAnchorFallback() {
        let merged = CrosshairGeometry.unionRects([
            CGRect(x: 100, y: 100, width: 80, height: 22),
            CGRect(x: 180, y: 122, width: 80, height: 22)
        ])
        XCTAssertEqual(merged, CGRect(x: 100, y: 100, width: 160, height: 44))

        let hit = CrosshairGeometry.intersectRowAndColumn(
            row: CGRect(x: 50, y: 200, width: 800, height: 22),
            column: CGRect(x: 300, y: 80, width: 96, height: 500)
        )
        XCTAssertEqual(hit, CGRect(x: 300, y: 200, width: 96, height: 22))

        let viewport = CGRect(x: 50, y: 100, width: 900, height: 600)
        let anchor = CrosshairGeometry.clickAnchorCell(at: CGPoint(x: 350, y: 250), within: viewport)
        XCTAssertEqual(anchor, CGRect(x: 302, y: 239, width: 96, height: 22))
        XCTAssertNil(CrosshairGeometry.clickAnchorCell(at: CGPoint(x: 10, y: 10), within: viewport))
    }

    func testSpreadsheetWindowPolicyBlocksGalleriesChoosersNonCalcAndDialogs() {
        XCTAssertFalse(SpreadsheetWindowPolicy.isSpreadsheetDocumentWindow(title: "Microsoft Excel", subrole: "AXStandardWindow"))
        XCTAssertFalse(SpreadsheetWindowPolicy.isSpreadsheetDocumentWindow(title: "Template Chooser", subrole: "AXStandardWindow"))
        XCTAssertFalse(SpreadsheetWindowPolicy.isSpreadsheetDocumentWindow(title: "Choose a Template", subrole: "AXDialog"))
        XCTAssertFalse(SpreadsheetWindowPolicy.isSpreadsheetDocumentWindow(title: "Colours", subrole: "AXFloatingWindow"))
        XCTAssertFalse(SpreadsheetWindowPolicy.isSpreadsheetDocumentWindow(title: "Untitled 1 — LibreOffice Writer", subrole: "AXStandardWindow"))
        XCTAssertFalse(SpreadsheetWindowPolicy.isSpreadsheetDocumentWindow(title: "Book1", subrole: "AXDialog"))

        XCTAssertTrue(SpreadsheetWindowPolicy.isSpreadsheetDocumentWindow(title: "", subrole: "AXUnknown"))
        XCTAssertTrue(SpreadsheetWindowPolicy.isSpreadsheetDocumentWindow(title: "Book1", subrole: "AXStandardWindow"))
        XCTAssertTrue(SpreadsheetWindowPolicy.isSpreadsheetDocumentWindow(title: "Untitled", subrole: "AXStandardWindow"))
        XCTAssertTrue(SpreadsheetWindowPolicy.isSpreadsheetDocumentWindow(title: "Budget 2026.xlsx", subrole: "AXStandardWindow"))

        XCTAssertFalse(SpreadsheetWindowPolicy.isAllowedFocusedRole("AXButton"))
        XCTAssertFalse(SpreadsheetWindowPolicy.isAllowedFocusedRole("AXList"))
        XCTAssertTrue(SpreadsheetWindowPolicy.isAllowedFocusedRole("AXCell"))
        XCTAssertTrue(SpreadsheetWindowPolicy.isAllowedFocusedRole("AXLayoutArea"))
        XCTAssertTrue(SpreadsheetWindowPolicy.isAllowedFocusedRole("AXScrollArea"))
    }

    func testSingleForegroundAppAndSingleWindowExclusivityWithSelectionSnapshot() {
        var state = WindowInteractionState()
        let excelPID: Int32 = 1001
        let numbersPID: Int32 = 2002

        // Brand-new blank Excel workbook opens at initial snapshot "excel:A1" -> must NOT highlight yet
        state.activateForegroundApp(pid: excelPID, now: 10.0)
        XCTAssertFalse(state.observeSelectionSnapshot(signature: "excel:A1", forPID: excelPID, windowToken: 500, now: 10.0))
        XCTAssertFalse(state.canRender(forPID: excelPID, windowToken: 500))

        // User moves selection to E14 -> unlocks rendering strictly on (excelPID, windowToken 500)
        XCTAssertTrue(state.observeSelectionSnapshot(signature: "excel:E14", forPID: excelPID, windowToken: 500, now: 11.0))
        XCTAssertTrue(state.canRender(forPID: excelPID, windowToken: 500))
        // A second workbook window (501) in the same app is NOT active
        XCTAssertFalse(state.canRender(forPID: excelPID, windowToken: 501))
        // Background Numbers app (2002) is NOT active
        XCTAssertFalse(state.canRender(forPID: numbersPID, windowToken: 600))

        // User brings Numbers to foreground (blank new window 600) -> Excel loses active ownership immediately
        state.activateForegroundApp(pid: numbersPID, now: 14.0)
        XCTAssertFalse(state.canRender(forPID: excelPID, windowToken: 500))
        XCTAssertFalse(state.observeSelectionSnapshot(signature: "none", forPID: numbersPID, windowToken: 600, now: 14.0))
        XCTAssertFalse(state.canRender(forPID: numbersPID, windowToken: 600))

        // Clicking cell D10 in Numbers activates Numbers window 600 exclusively
        state.recordUserClick(pid: numbersPID, windowToken: 600, timestamp: 15.0)
        XCTAssertTrue(state.canRender(forPID: numbersPID, windowToken: 600))
        XCTAssertFalse(state.canRender(forPID: excelPID, windowToken: 500))

        // Cmd+Tab back to Excel window 500 restores Excel window 500 while disabling Numbers
        state.activateForegroundApp(pid: excelPID, now: 20.0)
        XCTAssertFalse(state.canRender(forPID: numbersPID, windowToken: 600))
        XCTAssertTrue(state.observeSelectionSnapshot(signature: "excel:E14", forPID: excelPID, windowToken: 500, now: 20.0))
        XCTAssertTrue(state.canRender(forPID: excelPID, windowToken: 500))

        // Opening a brand-new blank Excel workbook (window 502) stays clean until user interacts
        XCTAssertFalse(state.observeSelectionSnapshot(signature: "excel:A1", forPID: excelPID, windowToken: 502, now: 22.0))
        XCTAssertFalse(state.canRender(forPID: excelPID, windowToken: 502))
    }

    func testExcelGridDetectorFindsExactActiveColumnAndRowFromRetinaHeaderBars() throws {
        // Build a synthetic 2x Retina Excel container image: 800x500 px = 400x250 pt
        let imgW = 800
        let imgH = 500
        var pixels = [UInt8](repeating: 255, count: imgW * imgH * 4)

        // Paint dark-mode header bars (top 46px = 23pt, left 58px = 29pt) dark grey RGB(38, 38, 38)
        for y in 0..<46 {
            for x in 0..<imgW {
                let o = (y * imgW + x) * 4
                pixels[o] = 38; pixels[o + 1] = 38; pixels[o + 2] = 38; pixels[o + 3] = 255
            }
        }
        for y in 46..<imgH {
            for x in 0..<58 {
                let o = (y * imgW + x) * 4
                pixels[o] = 38; pixels[o + 1] = 38; pixels[o + 2] = 38; pixels[o + 3] = 255
            }
        }

        // Paint Excel active column underline at y = 44..45 px, x = 300..439 px (150..220 pt -> width 70 pt)
        for y in 44...45 {
            for x in 300...439 {
                let o = (y * imgW + x) * 4
                pixels[o] = 71; pixels[o + 1] = 130; pixels[o + 2] = 96; pixels[o + 3] = 255
            }
        }

        // Paint Excel active row bar at x = 56..57 px, y = 240..279 px (120..140 pt -> height 20 pt)
        for y in 240...279 {
            for x in 56...57 {
                let o = (y * imgW + x) * 4
                pixels[o] = 71; pixels[o + 1] = 130; pixels[o + 2] = 96; pixels[o + 3] = 255
            }
        }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let ctx = try XCTUnwrap(
            CGContext(
                data: &pixels,
                width: imgW,
                height: imgH,
                bitsPerComponent: 8,
                bytesPerRow: imgW * 4,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            )
        )
        let cgImg = try XCTUnwrap(ctx.makeImage())

        let detected = try XCTUnwrap(
            ExcelGridDetector.detectActiveGridAndCell(
                in: cgImg,
                containerSizePt: CGSize(width: 400, height: 250)
            )
        )
        XCTAssertEqual(detected.gridOriginPt.x, 29.0, accuracy: 0.5)
        XCTAssertEqual(detected.gridOriginPt.y, 23.0, accuracy: 0.5)
        XCTAssertEqual(detected.cellRectPt.origin.x, 150.0, accuracy: 0.5)
        XCTAssertEqual(detected.cellRectPt.origin.y, 120.0, accuracy: 0.5)
        XCTAssertEqual(detected.cellRectPt.width, 70.0, accuracy: 0.5)
        XCTAssertEqual(detected.cellRectPt.height, 20.0, accuracy: 0.5)
    }

    func testZeroDefaultShortcutsAndShortcutMappingValidationAndConflictResolution() throws {
        // 1. Zero shortcuts assigned by default (and when decoding legacy JSON without shortcutMappings)
        var settings = CrosshairSettings.default
        XCTAssertTrue(settings.shortcutMappings.isEmpty)
        XCTAssertEqual(ShortcutAction.allCases.count, 22)
        for action in ShortcutAction.allCases {
            XCTAssertNil(settings.shortcut(for: action))
        }

        let legacyJSON = Data(#"{"enabled":true,"highlightStyle":"light-blue","appearanceMode":"auto","trackedApps":[]}"#.utf8)
        let legacyDecoded = try JSONDecoder().decode(CrosshairSettings.self, from: legacyJSON)
        XCTAssertTrue(legacyDecoded.shortcutMappings.isEmpty)

        // 2. Rejects plain letters, Shift-only letters, and standalone modifiers so typing is never hijacked
        XCTAssertNil(ShortcutBinding.fromKeyEvent(keyCode: 8, charactersIgnoringModifiers: "c", control: false, option: false, shift: false, command: false))
        XCTAssertNil(ShortcutBinding.fromKeyEvent(keyCode: 8, charactersIgnoringModifiers: "c", control: false, option: false, shift: true, command: false))
        XCTAssertNil(ShortcutBinding.fromKeyEvent(keyCode: 55, charactersIgnoringModifiers: nil, control: false, option: false, shift: false, command: true))

        // 3. Accepts modifier combinations (⌘, ⌥, ⌃) and standalone Function keys (F1-F19)
        let optShiftC = try XCTUnwrap(
            ShortcutBinding.fromKeyEvent(keyCode: 8, charactersIgnoringModifiers: "c", control: false, option: true, shift: true, command: false)
        )
        XCTAssertEqual(optShiftC.displayString, "⌥⇧C")
        XCTAssertEqual(optShiftC.menuKeyEquivalent, "c")

        let f5Binding = try XCTUnwrap(
            ShortcutBinding.fromKeyEvent(keyCode: 96, charactersIgnoringModifiers: nil, control: false, option: false, shift: false, command: false)
        )
        XCTAssertEqual(f5Binding.displayString, "F5")
        XCTAssertTrue(f5Binding.isValidShortcut)

        // 4. Assigns, auto-resolves duplicate conflicts across actions, persists, and clears cleanly
        XCTAssertNil(settings.setShortcut(optShiftC, for: .toggleCrosshair))
        XCTAssertEqual(settings.shortcut(for: .toggleCrosshair), optShiftC)

        let displaced = settings.setShortcut(optShiftC, for: .cycleHighlightStyle)
        XCTAssertEqual(displaced, .toggleCrosshair)
        XCTAssertNil(settings.shortcut(for: .toggleCrosshair))
        XCTAssertEqual(settings.shortcut(for: .cycleHighlightStyle), optShiftC)

        settings.setShortcut(f5Binding, for: .openShortcutMapping)
        XCTAssertEqual(settings.shortcutMappings.count, 2)

        let encoded = try JSONEncoder().encode(settings)
        let roundTripped = try JSONDecoder().decode(CrosshairSettings.self, from: encoded)
        XCTAssertEqual(roundTripped.shortcut(for: .cycleHighlightStyle), optShiftC)
        XCTAssertEqual(roundTripped.shortcut(for: .openShortcutMapping), f5Binding)

        settings.clearAllShortcuts()
        XCTAssertTrue(settings.shortcutMappings.isEmpty)
    }
}
