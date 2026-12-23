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
        // Sorted alphabetically by displayName: Microsoft Excel, Numbers
        XCTAssertEqual(settings.trackedApps.map(\.displayName), ["Microsoft Excel", "Numbers"])
        XCTAssertTrue(settings.isTracking(bundleIdentifier: "com.microsoft.Excel"))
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
        XCTAssertTrue(settings.isTracking(bundleIdentifier: "com.apple.iWork.Numbers"))

        // Remove deletes app
        settings.removeApp(bundleIdentifier: "com.microsoft.Excel")
        XCTAssertEqual(settings.trackedApps.count, 1)
        XCTAssertEqual(settings.trackedApps.first?.id, "com.apple.iWork.Numbers")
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

    func testSpreadsheetWindowPolicyBlocksGalleriesChoosersAndDialogs() {
        XCTAssertFalse(SpreadsheetWindowPolicy.isSpreadsheetDocumentWindow(title: "Microsoft Excel", subrole: "AXStandardWindow"))
        XCTAssertFalse(SpreadsheetWindowPolicy.isSpreadsheetDocumentWindow(title: "Template Chooser", subrole: "AXStandardWindow"))
        XCTAssertFalse(SpreadsheetWindowPolicy.isSpreadsheetDocumentWindow(title: "Choose a Template", subrole: "AXDialog"))
        XCTAssertFalse(SpreadsheetWindowPolicy.isSpreadsheetDocumentWindow(title: "Book1", subrole: "AXDialog"))

        // Custom-toolbar document windows in Excel & Numbers may expose empty title or AXUnknown subrole
        XCTAssertTrue(SpreadsheetWindowPolicy.isSpreadsheetDocumentWindow(title: "", subrole: "AXUnknown"))
        XCTAssertTrue(SpreadsheetWindowPolicy.isSpreadsheetDocumentWindow(title: "Book1", subrole: "AXStandardWindow"))
        XCTAssertTrue(SpreadsheetWindowPolicy.isSpreadsheetDocumentWindow(title: "Untitled", subrole: "AXUnknown"))
        XCTAssertTrue(SpreadsheetWindowPolicy.isSpreadsheetDocumentWindow(title: "Budget 2026.xlsx", subrole: "AXStandardWindow"))

        XCTAssertFalse(SpreadsheetWindowPolicy.isAllowedFocusedRole("AXButton"))
        XCTAssertFalse(SpreadsheetWindowPolicy.isAllowedFocusedRole("AXList"))
        XCTAssertTrue(SpreadsheetWindowPolicy.isAllowedFocusedRole("AXCell"))
        XCTAssertTrue(SpreadsheetWindowPolicy.isAllowedFocusedRole("AXLayoutArea"))
    }

    func testWindowInteractionStateProtectsFocusClickAndResetsOnStaleSwitchOrNewBlankWindow() {
        var state = WindowInteractionState()
        XCTAssertFalse(state.canRender(forPID: 1001))

        // Focus-activating click at t = 10.0s is NOT wiped by async activation arriving at t = 10.1s
        state.recordUserClick(pid: 1001, windowToken: 500, timestamp: 10.0)
        state.resetForAppOrWindowChange(now: 10.1)
        XCTAssertTrue(state.canRender(forPID: 1001))

        // Opening a brand-new blank window (token 501) later at t = 15.0s resets interaction cleanly
        state.reconcileWindowToken(501, forPID: 1001, now: 15.0)
        XCTAssertFalse(state.canRender(forPID: 1001))

        // Clicking inside the new window re-enables rendering, and app switch after 2s resets cleanly
        state.recordUserClick(pid: 1001, windowToken: 501, timestamp: 16.0)
        XCTAssertTrue(state.canRender(forPID: 1001))
        state.resetForAppOrWindowChange(now: 18.0)
        XCTAssertFalse(state.canRender(forPID: 1001))
    }
}
