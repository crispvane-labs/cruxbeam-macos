import CoreGraphics
import CruxbeamCore
import XCTest

final class CruxbeamCoreTests: XCTestCase {
    // MARK: - Helper for Synthetic 2x Retina Excel Frame (800x500 px = 400x250 pt)

    private struct SyntheticExcelFrame {
        let width = 800
        let height = 500
        var pixels = [UInt8](repeating: 255, count: 800 * 500 * 4)

        init() {
            fill(0..<800, 0..<46, (38, 38, 38))
            fill(0..<58, 46..<500, (38, 38, 38))
        }

        mutating func fill(_ xs: Range<Int>, _ ys: Range<Int>, _ color: (UInt8, UInt8, UInt8)) {
            for y in ys {
                for x in xs {
                    let o = (y * width + x) * 4
                    pixels[o] = color.0
                    pixels[o + 1] = color.1
                    pixels[o + 2] = color.2
                    pixels[o + 3] = 255
                }
            }
        }

        mutating func addColumnBar() { fill(300..<440, 44..<46, (71, 130, 96)) }
        mutating func addRowBar() { fill(56..<58, 240..<280, (71, 130, 96)) }

        mutating func detect() throws -> ExcelGridDetector.DetectedCell? {
            let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            let image: CGImage? = pixels.withUnsafeMutableBytes { buffer in
                CGContext(
                    data: buffer.baseAddress,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: width * 4,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: info
                )?.makeImage()
            }
            return ExcelGridDetector.detectActiveGridAndCell(
                in: try XCTUnwrap(image),
                containerSizePt: CGSize(width: 400, height: 250)
            )
        }
    }

    // MARK: - Core Baseline & 4-Way Audit Regression Tests

    func testTrackedAppAddDeduplicateToggleAndRemove() {
        var settings = CrosshairSettings.default
        XCTAssertTrue(settings.trackedApps.isEmpty)

        settings.addOrUpdateApp(.microsoftExcelPreset)
        settings.addOrUpdateApp(.appleNumbersPreset)
        XCTAssertEqual(settings.trackedApps.count, 2)
        XCTAssertEqual(settings.trackedApps.map(\.displayName), ["Microsoft Excel", "Numbers"])
        XCTAssertTrue(settings.isTracking(bundleIdentifier: "com.microsoft.Excel"))
        XCTAssertTrue(settings.isTracking(bundleIdentifier: "com.apple.Numbers"))
        XCTAssertTrue(settings.isTracking(bundleIdentifier: "com.apple.iWork.Numbers"))

        settings.addOrUpdateApp(
            TrackedApp(
                bundleIdentifier: "COM.MICROSOFT.EXCEL",
                displayName: "Microsoft Excel",
                bundlePath: "/Applications/Microsoft Excel.app"
            )
        )
        XCTAssertEqual(settings.trackedApps.count, 2)

        // Toggle off pauses tracking; re-adding preserves Paused state (Grok M-01)
        settings.toggleApp(bundleIdentifier: "com.microsoft.Excel")
        XCTAssertFalse(settings.isTracking(bundleIdentifier: "com.microsoft.Excel"))
        settings.addOrUpdateApp(.microsoftExcelPreset)
        XCTAssertFalse(settings.isTracking(bundleIdentifier: "com.microsoft.Excel"))

        settings.removeApp(bundleIdentifier: "com.microsoft.Excel")
        XCTAssertEqual(settings.trackedApps.count, 1)
        XCTAssertEqual(settings.trackedApps.first?.id, "com.apple.Numbers")
    }

    func testExactPausedNumbersEntryOverridesEnabledAlias() {
        var settings = CrosshairSettings.default
        settings.addOrUpdateApp(TrackedApp(bundleIdentifier: "com.apple.Numbers", displayName: "Numbers", bundlePath: "", isEnabled: false))
        settings.addOrUpdateApp(TrackedApp(bundleIdentifier: "com.apple.iWork.Numbers", displayName: "Numbers", bundlePath: "", isEnabled: true))
        XCTAssertFalse(settings.isTracking(bundleIdentifier: "com.apple.Numbers"))
        XCTAssertTrue(settings.isTracking(bundleIdentifier: "com.apple.iWork.Numbers"))
    }

    func testNonSpreadsheetAppsNeverActivateAndTrackedAppNeverPersistsLocalPaths() throws {
        var settings = CrosshairSettings.default
        let safari = TrackedApp(
            bundleIdentifier: "com.apple.Safari",
            displayName: "Safari",
            bundlePath: "/Users/example/Applications/Safari.app",
            isEnabled: true
        )
        settings.addOrUpdateApp(safari)
        settings.addOrUpdateApp(.microsoftExcelPreset)
        XCTAssertFalse(settings.isTracking(bundleIdentifier: "com.apple.Safari"))
        settings.toggleApp(bundleIdentifier: "com.apple.Safari")
        XCTAssertFalse(settings.isTracking(bundleIdentifier: "com.apple.Safari"))

        let encoded = try JSONEncoder().encode(settings)
        let jsonString = try XCTUnwrap(String(data: encoded, encoding: .utf8))
        XCTAssertFalse(jsonString.contains("/Users/"))
        XCTAssertFalse(jsonString.contains("bundlePath"))

        let decoded = try JSONDecoder().decode(CrosshairSettings.self, from: encoded)
        XCTAssertFalse(decoded.isTracking(bundleIdentifier: "com.apple.Safari"))
        XCTAssertTrue(decoded.isTracking(bundleIdentifier: "com.microsoft.Excel"))
    }

    func testResilientPerFieldDecodingAndTamperedShortcutSanitization() throws {
        let corrupted = Data(#"{"enabled":true,"highlightStyle":"unknown-future-style","appearanceMode":"dark","trackedApps":[{"id":"com.apple.Safari","isEnabled":true},{"id":"com.microsoft.Excel","isEnabled":true}],"shortcutMappings":{"toggle_crosshair":{"keyCode":8,"keyDisplay":"C","menuKeyEquivalent":"c","control":false,"option":false,"shift":false,"command":false}}}"#.utf8)
        let decoded = try JSONDecoder().decode(CrosshairSettings.self, from: corrupted)
        // Corrupt highlightStyle falls back safely without wiping appearanceMode or trackedApps (Claude M3)
        XCTAssertEqual(decoded.highlightStyle, .systemLightBlue)
        XCTAssertEqual(decoded.appearanceMode, .dark)
        XCTAssertTrue(decoded.isTracking(bundleIdentifier: "com.microsoft.Excel"))
        XCTAssertFalse(decoded.isTracking(bundleIdentifier: "com.apple.Safari"))
        // Bare 'C' shortcut dropped on decode (Grok M-04)
        XCTAssertNil(decoded.shortcut(for: .toggleCrosshair))
        XCTAssertTrue(decoded.shortcutMappings.isEmpty)
    }

    func testButtonLabelFormatterAddsSingleActiveTick() {
        XCTAssertEqual(ButtonLabelFormatter.format("Auto mode", isSelected: true), "✓ Auto mode")
        XCTAssertEqual(ButtonLabelFormatter.format("✓ Auto mode", isSelected: true), "✓ Auto mode")
        XCTAssertEqual(ButtonLabelFormatter.format("✓ Auto mode", isSelected: false), "Auto mode")
    }

    func testHelpCatalogAlphabeticalAndBooleanSearch() {
        let titles = HelpCatalog.topics.map(\.title)
        XCTAssertEqual(titles, titles.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending })
        XCTAssertFalse(titles.contains("About"))
        XCTAssertFalse(titles.contains("Insert Search Operator"))
        XCTAssertTrue(HelpCatalog.search("excel and numbers").contains { $0.id == "features-and-usage" })
        XCTAssertFalse(HelpCatalog.search("cruxbeam not privacy").contains { $0.id == "privacy-and-security" })
    }

    func testCrosshairGeometryClippingFiniteChecksAndStrips() {
        let viewport = CGRect(x: 100, y: 100, width: 800, height: 600)
        let cell = CGRect(x: 300, y: 250, width: 100, height: 24)
        let strips = CrosshairGeometry.computeStrips(viewport: viewport, selection: cell)
        XCTAssertEqual(strips?.top, CGRect(x: 300, y: 100, width: 100, height: 150))
        XCTAssertEqual(strips?.bottom, CGRect(x: 300, y: 274, width: 100, height: 426))

        // Partial selection clips cleanly; non-finite or off-viewport rects return nil (Copilot #5)
        let partial = CGRect(x: 860, y: 250, width: 100, height: 24)
        XCTAssertEqual(CrosshairGeometry.clipSelection(partial, to: viewport), CGRect(x: 860, y: 250, width: 40, height: 24))
        XCTAssertNil(CrosshairGeometry.clipSelection(CGRect(x: CGFloat.nan, y: 200, width: 80, height: 20), to: viewport))
        XCTAssertNil(CrosshairGeometry.computeStrips(viewport: viewport, selection: CGRect(x: 1200, y: 200, width: 80, height: 20)))
    }

    func testCoordinateConverterQuartzToCocoa() {
        let quartzCell = CGRect(x: 200, y: 150, width: 100, height: 24)
        XCTAssertEqual(
            CoordinateConverter.quartzToCocoa(rect: quartzCell, primaryScreenHeight: 1080),
            CGRect(x: 200, y: 906, width: 100, height: 24)
        )
    }

    func testSpreadsheetWindowPolicyMultiDocSuitesAndTemplateWorkbookTitles() {
        // Galleries / dialogs remain blocked
        XCTAssertFalse(SpreadsheetWindowPolicy.isSpreadsheetDocumentWindow(title: "Microsoft Excel", subrole: "AXStandardWindow"))
        XCTAssertFalse(SpreadsheetWindowPolicy.isSpreadsheetDocumentWindow(title: "Template Chooser", subrole: "AXStandardWindow"))
        XCTAssertFalse(SpreadsheetWindowPolicy.isSpreadsheetDocumentWindow(title: "Book1", subrole: "AXDialog"))

        // Real workbooks with "Template" or "Gallery" in their filename/backing document ARE eligible (Claude M1 / Grok M-02)
        XCTAssertTrue(SpreadsheetWindowPolicy.isSpreadsheetDocumentWindow(title: "Budget Template.xlsx", subrole: "AXStandardWindow"))
        XCTAssertTrue(SpreadsheetWindowPolicy.isSpreadsheetDocumentWindow(title: "Art Gallery Sales", subrole: "AXStandardWindow", hasDocument: true))

        // Multi-document office suites require positive spreadsheet evidence and block Writer/Impress/PDF (Claude H5 / Grok M-03)
        XCTAssertFalse(SpreadsheetWindowPolicy.isSpreadsheetDocumentWindow(title: "Untitled 1 — LibreOffice Writer", subrole: "AXStandardWindow", bundleIdentifier: "org.libreoffice.script"))
        XCTAssertFalse(SpreadsheetWindowPolicy.isSpreadsheetDocumentWindow(title: "Report.docx — ONLYOFFICE", subrole: "AXStandardWindow", bundleIdentifier: "asc.onlyoffice.onlyoffice"))
        XCTAssertFalse(SpreadsheetWindowPolicy.isSpreadsheetDocumentWindow(title: "Document1 — WPS Writer", subrole: "AXStandardWindow", bundleIdentifier: "com.kingsoft.wpsoffice.mac"))
        XCTAssertTrue(SpreadsheetWindowPolicy.isSpreadsheetDocumentWindow(title: "Q4.ods — LibreOffice Calc", subrole: "AXStandardWindow", bundleIdentifier: "org.libreoffice.script"))
        XCTAssertTrue(SpreadsheetWindowPolicy.isSpreadsheetDocumentWindow(title: "Book1.xlsx — WPS Spreadsheets", subrole: "AXStandardWindow", bundleIdentifier: "com.kingsoft.wpsoffice.mac"))
    }

    func testResolveActiveWindowIDFailsClosedOnMissingOrAmbiguousMatch() {
        let targetRect = CGRect(x: 10, y: 30, width: 1200, height: 700)
        let sibling = SpreadsheetWindowPolicy.WindowCandidate(id: 200, frame: CGRect(x: 20, y: 40, width: 1200, height: 700))
        let exact = SpreadsheetWindowPolicy.WindowCandidate(id: 100, frame: targetRect)

        // When targetWindowID 100 is requested but missing, fail closed instead of capturing sibling 200 (Copilot #2 / Grok M-05)
        XCTAssertNil(SpreadsheetWindowPolicy.resolveActiveWindowID(targetWindowID: 100, targetRect: targetRect, candidates: [sibling]))
        XCTAssertEqual(SpreadsheetWindowPolicy.resolveActiveWindowID(targetWindowID: 100, targetRect: targetRect, candidates: [sibling, exact]), 100)
        // Ambiguous geometry when targetWindowID == 0 fails closed
        XCTAssertNil(SpreadsheetWindowPolicy.resolveActiveWindowID(targetWindowID: 0, targetRect: targetRect, candidates: [sibling, exact]))
    }

    func testSingleWindowExclusivityGridClickPolicyAndRelativeSelectionSignature() {
        var state = WindowInteractionState()
        let excelPID: Int32 = 1001
        let numbersPID: Int32 = 2002

        // Click with zero window token never unlocks any window (Grok H-01 / Claude H3)
        state.activateForegroundApp(pid: excelPID, now: 1.0)
        state.recordUserClick(pid: excelPID, windowToken: 0, timestamp: 1.1)
        XCTAssertFalse(state.canRender(forPID: excelPID, windowToken: 500))

        // Late default selection published after "none" becomes baseline and does NOT unlock blank workbook (Claude H3)
        XCTAssertFalse(state.observeSelectionSnapshot(signature: "none", forPID: excelPID, windowToken: 500, now: 1.2))
        XCTAssertFalse(state.observeSelectionSnapshot(signature: "excel:A1", forPID: excelPID, windowToken: 500, now: 1.3))
        XCTAssertFalse(state.canRender(forPID: excelPID, windowToken: 500))

        // Genuine selection change unlocks strictly window 500, never sibling 501 or background Numbers
        XCTAssertTrue(state.observeSelectionSnapshot(signature: "excel:E14", forPID: excelPID, windowToken: 500, now: 2.0))
        XCTAssertTrue(state.canRender(forPID: excelPID, windowToken: 500))
        XCTAssertFalse(state.canRender(forPID: excelPID, windowToken: 501))
        XCTAssertFalse(state.canRender(forPID: numbersPID, windowToken: 600))

        // GridClickPolicy rejects gallery/other-window clicks and outside-grid clicks
        let viewport = CGRect(x: 50, y: 200, width: 900, height: 500)
        XCTAssertFalse(GridClickPolicy.unlocksGrid(clickPoint: CGPoint(x: 200, y: 300), clickedWindowID: 499, clickAge: 0.1, frontmostWindowID: 500, gridViewport: viewport))
        XCTAssertFalse(GridClickPolicy.unlocksGrid(clickPoint: CGPoint(x: 200, y: 100), clickedWindowID: 500, clickAge: 0.1, frontmostWindowID: 500, gridViewport: viewport))
        XCTAssertTrue(GridClickPolicy.unlocksGrid(clickPoint: CGPoint(x: 200, y: 300), clickedWindowID: 500, clickAge: 0.1, frontmostWindowID: 500, gridViewport: viewport))

        // Relative SelectionSignature stays identical when Numbers window moves or scrolls (Claude H4)
        let sigBefore = SelectionSignature.relative("numbers", cell: CGRect(x: 453, y: 424, width: 122, height: 25), to: CGPoint(x: 83, y: 160))
        let sigAfterMove = SelectionSignature.relative("numbers", cell: CGRect(x: 553, y: 524, width: 122, height: 25), to: CGPoint(x: 183, y: 260))
        XCTAssertEqual(sigBefore, sigAfterMove)
    }

    func testExcelGridDetectorIgnoresGreenCellFillsAndExcelPlacementHidesWhenScrolledOut() throws {
        var frame = SyntheticExcelFrame()
        frame.addColumnBar()
        frame.addRowBar()
        // Paint thick green table header directly under row 1 and green cells in column A (Claude H1)
        frame.fill(58..<700, 46..<86, (16, 124, 65))
        frame.fill(58..<130, 86..<400, (16, 124, 65))

        let detected = try XCTUnwrap(frame.detect())
        XCTAssertEqual(detected.gridOriginPt.x, 29.0, accuracy: 0.5)
        XCTAssertEqual(detected.gridOriginPt.y, 23.0, accuracy: 0.5)
        XCTAssertEqual(detected.cellRectPt.origin.x, 150.0, accuracy: 0.5)
        XCTAssertEqual(detected.cellRectPt.origin.y, 120.0, accuracy: 0.5)
        XCTAssertEqual(detected.cellRectPt.width, 70.0, accuracy: 0.5)
        XCTAssertEqual(detected.cellRectPt.height, 20.0, accuracy: 0.5)

        // When active cell is scrolled off-screen (no header bars), ExcelPlacement hides instead of guessing (Claude H2)
        var scrolledOff = SyntheticExcelFrame()
        scrolledOff.fill(58..<700, 46..<86, (16, 124, 65))
        XCTAssertNil(try scrolledOff.detect())
        XCTAssertEqual(
            ExcelPlacement.resolve(captureSucceeded: true, hasDetectedCell: false, cacheMatchesCell: true, hasEstimate: true),
            .hide
        )
        XCTAssertEqual(
            ExcelPlacement.resolve(captureSucceeded: false, hasDetectedCell: false, cacheMatchesCell: true, hasEstimate: true),
            .cached
        )
    }

    func testZeroDefaultShortcutsAZERTYNavigationKeysAndConflictResolution() throws {
        var settings = CrosshairSettings.default
        XCTAssertTrue(settings.shortcutMappings.isEmpty)
        XCTAssertEqual(ShortcutAction.allCases.count, 22)

        // Reject bare letters, Shift-only letters, and private-use unprintable scalars
        XCTAssertNil(ShortcutBinding.fromKeyEvent(keyCode: 8, charactersIgnoringModifiers: "c", control: false, option: false, shift: false, command: false))
        XCTAssertNil(ShortcutBinding.fromKeyEvent(keyCode: 8, charactersIgnoringModifiers: "c", control: false, option: false, shift: true, command: false))
        XCTAssertNil(ShortcutBinding.fromKeyEvent(keyCode: 999, charactersIgnoringModifiers: "\u{F700}", control: false, option: true, shift: false, command: false))

        // AZERTY keyboard layout: hardware keyCode 0 produces "q" (Claude M4)
        let azertyQ = try XCTUnwrap(
            ShortcutBinding.fromKeyEvent(keyCode: 0, charactersIgnoringModifiers: "q", control: false, option: true, shift: true, command: false)
        )
        XCTAssertEqual(azertyQ.displayString, "⌥⇧Q")
        XCTAssertEqual(azertyQ.menuKeyEquivalent, "q")

        // Navigation & Delete key symbols (Claude L1)
        let cmdDelete = try XCTUnwrap(
            ShortcutBinding.fromKeyEvent(keyCode: 51, charactersIgnoringModifiers: "\u{7F}", control: false, option: false, shift: false, command: true)
        )
        XCTAssertEqual(cmdDelete.displayString, "⌘⌫")

        // Conflict auto-reassignment & clear all
        XCTAssertNil(settings.setShortcut(azertyQ, for: .toggleCrosshair))
        XCTAssertEqual(settings.setShortcut(azertyQ, for: .cycleHighlightStyle), .toggleCrosshair)
        XCTAssertNil(settings.shortcut(for: .toggleCrosshair))
        XCTAssertEqual(settings.shortcut(for: .cycleHighlightStyle), azertyQ)

        settings.clearAllShortcuts()
        XCTAssertTrue(settings.shortcutMappings.isEmpty)
    }

    func testTrackingRuntimePolicyStopsTimersAndGlobalMonitorsOutsideSpreadsheets() {
        var settings = CrosshairSettings.default
        settings.addOrUpdateApp(.microsoftExcelPreset)
        settings.addOrUpdateApp(.appleNumbersPreset)

        // 1. No spreadsheet running -> completely dormant (zero timers, zero global monitors)
        let dormant = TrackingRuntimePolicy.resolve(
            settings: settings,
            accessibilityTrusted: true,
            frontmostBundleID: "com.google.Chrome",
            isOwnProcessFrontmost: false,
            runningBundleIDs: ["com.google.Chrome", "com.apple.Spotlight"]
        )
        XCTAssertEqual(dormant, .dormantNoSpreadsheetRunning)
        XCTAssertNil(dormant.heartbeatInterval)
        XCTAssertFalse(dormant.attachesFullSpreadsheetMonitors)
        XCTAssertFalse(dormant.attachesStandbyClickMonitor)

        // 2. Excel running in background while Chrome/Spotlight is frontmost -> standby click-only (zero timers, zero keyboard/scroll monitors)
        let standby = TrackingRuntimePolicy.resolve(
            settings: settings,
            accessibilityTrusted: true,
            frontmostBundleID: "com.google.Chrome",
            isOwnProcessFrontmost: false,
            runningBundleIDs: ["com.google.Chrome", "com.microsoft.Excel"]
        )
        XCTAssertEqual(standby, .standbySpreadsheetRunning)
        XCTAssertNil(standby.heartbeatInterval)
        XCTAssertFalse(standby.attachesFullSpreadsheetMonitors)
        XCTAssertTrue(standby.attachesStandbyClickMonitor)

        // 3. Excel is frontmost -> full 0.20s (5 Hz) active tracking & keyboard/mouse/scroll monitors
        let active = TrackingRuntimePolicy.resolve(
            settings: settings,
            accessibilityTrusted: true,
            frontmostBundleID: "com.microsoft.Excel",
            isOwnProcessFrontmost: false,
            runningBundleIDs: ["com.google.Chrome", "com.microsoft.Excel"]
        )
        XCTAssertEqual(active, .activeSpreadsheetFrontmost)
        XCTAssertEqual(active.heartbeatInterval, 0.20)
        XCTAssertTrue(active.attachesFullSpreadsheetMonitors)
        XCTAssertFalse(active.attachesStandbyClickMonitor)

        // 4. Accessibility not yet trusted -> low-frequency 3.0s trust poll only, zero monitors
        let untrusted = TrackingRuntimePolicy.resolve(
            settings: settings,
            accessibilityTrusted: false,
            frontmostBundleID: "com.microsoft.Excel",
            isOwnProcessFrontmost: false,
            runningBundleIDs: ["com.microsoft.Excel"]
        )
        XCTAssertEqual(untrusted, .awaitingAccessibility)
        XCTAssertEqual(untrusted.heartbeatInterval, 3.0)
        XCTAssertFalse(untrusted.attachesFullSpreadsheetMonitors)
        XCTAssertFalse(untrusted.attachesStandbyClickMonitor)

        // 5. User paused Crosshair -> disabled (zero timers, zero monitors)
        settings.enabled = false
        let disabled = TrackingRuntimePolicy.resolve(
            settings: settings,
            accessibilityTrusted: true,
            frontmostBundleID: "com.microsoft.Excel",
            isOwnProcessFrontmost: false,
            runningBundleIDs: ["com.microsoft.Excel"]
        )
        XCTAssertEqual(disabled, .disabled)
        XCTAssertNil(disabled.heartbeatInterval)
        XCTAssertFalse(disabled.attachesFullSpreadsheetMonitors)
        XCTAssertFalse(disabled.attachesStandbyClickMonitor)
    }
}
