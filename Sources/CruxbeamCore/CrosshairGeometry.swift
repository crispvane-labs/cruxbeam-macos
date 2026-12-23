import CoreGraphics
import Foundation

public struct CrosshairStrips: Equatable, Sendable {
    public let top: CGRect
    public let bottom: CGRect
    public let left: CGRect
    public let right: CGRect

    public init(top: CGRect, bottom: CGRect, left: CGRect, right: CGRect) {
        self.top = top
        self.bottom = bottom
        self.left = left
        self.right = right
    }
}

public enum CrosshairGeometry {
    /// Computes 4 disjoint crosshair strips clipped strictly inside `viewport`,
    /// leaving `selection` unobstructed.
    public static func computeStrips(viewport: CGRect, selection: CGRect) -> CrosshairStrips? {
        guard viewport.width > 0, viewport.height > 0,
              selection.width > 0, selection.height > 0 else {
            return nil
        }

        let clamped = viewport.intersection(selection)
        guard !clamped.isNull, !clamped.isEmpty, clamped.width > 0, clamped.height > 0 else {
            return nil
        }

        let top = CGRect(
            x: clamped.minX,
            y: viewport.minY,
            width: clamped.width,
            height: max(0, clamped.minY - viewport.minY)
        )
        let bottom = CGRect(
            x: clamped.minX,
            y: clamped.maxY,
            width: clamped.width,
            height: max(0, viewport.maxY - clamped.maxY)
        )
        let left = CGRect(
            x: viewport.minX,
            y: clamped.minY,
            width: max(0, clamped.minX - viewport.minX),
            height: clamped.height
        )
        let right = CGRect(
            x: clamped.maxX,
            y: clamped.minY,
            width: max(0, viewport.maxX - clamped.maxX),
            height: clamped.height
        )

        return CrosshairStrips(top: top, bottom: bottom, left: left, right: right)
    }

    /// Computes the union bounding box of one or more valid positive rects.
    public static func unionRects(_ rects: [CGRect]) -> CGRect? {
        var result: CGRect?
        for r in rects where r.width > 0 && r.height > 0 {
            result = result.map { $0.union(r) } ?? r
        }
        return result
    }

    /// Computes the active cell intersection from selected row and column rects (AXTable).
    public static func intersectRowAndColumn(row: CGRect, column: CGRect) -> CGRect? {
        let hit = row.intersection(column)
        guard !hit.isNull, !hit.isEmpty, hit.width >= 6, hit.height >= 6 else {
            return nil
        }
        return hit
    }

    /// Builds a clean cell-sized anchor box around a user click inside a spreadsheet viewport
    /// when a target app's canvas does not expose individual AXCell frames.
    public static func clickAnchorCell(
        at point: CGPoint,
        within viewport: CGRect,
        cellWidth: CGFloat = 96,
        cellHeight: CGFloat = 22
    ) -> CGRect? {
        guard viewport.contains(point), viewport.width > 50, viewport.height > 50 else {
            return nil
        }
        let raw = CGRect(
            x: point.x - cellWidth / 2,
            y: point.y - cellHeight / 2,
            width: cellWidth,
            height: cellHeight
        )
        let clamped = viewport.intersection(raw)
        return (!clamped.isNull && !clamped.isEmpty) ? clamped : nil
    }

    /// Guards against drawing a crosshair around an entire window or tiny 1px artifact.
    public static func isCellLikeSelection(_ selection: CGRect, within viewport: CGRect) -> Bool {
        guard viewport.width > 50, viewport.height > 50 else { return false }
        guard selection.width >= 8, selection.height >= 8 else { return false }
        return selection.width <= viewport.width * 0.85 && selection.height <= viewport.height * 0.65
    }
}

public enum SpreadsheetWindowPolicy {
    private static let blockedTitles: Set<String> = [
        "microsoft excel",
        "workbook gallery",
        "gallery",
        "template chooser",
        "choose a template",
        "open",
        "save",
        "save as",
        "preferences",
        "settings",
        "colours",
        "colors",
        "fonts",
        "inspector",
        "about microsoft excel",
        "about numbers",
        "welcome to excel",
        "welcome to numbers"
    ]

    private static let blockedTitleSubstrings: [String] = [
        "template",
        "gallery",
        "chooser",
        "libreoffice writer",
        "libreoffice impress",
        "libreoffice draw",
        "libreoffice math",
        "libreoffice base",
        "openoffice writer",
        "openoffice impress"
    ]

    private static let blockedSubroles: Set<String> = [
        "AXDialog",
        "AXSystemDialog",
        "AXSheet",
        "AXFloatingWindow",
        "AXSystemFloatingWindow"
    ]

    private static let blockedFocusedRoles: Set<String> = [
        "AXButton",
        "AXPopUpButton",
        "AXMenuButton",
        "AXMenuItem",
        "AXMenu",
        "AXCheckBox",
        "AXRadioButton",
        "AXSlider",
        "AXImage",
        "AXToolbar",
        "AXTabGroup",
        "AXList",
        "AXCollection"
    ]

    /// Returns true when the window is a spreadsheet document window
    /// (excluding Home/Templates galleries, Template Choosers, non-Calc office modules, dialogs, and sheets).
    public static func isSpreadsheetDocumentWindow(title: String?, subrole: String?) -> Bool {
        if let sub = subrole, !sub.isEmpty, blockedSubroles.contains(sub) {
            return false
        }
        let normalized = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if blockedTitles.contains(normalized) {
            return false
        }
        for fragment in blockedTitleSubstrings where normalized.contains(fragment) {
            return false
        }
        return true
    }

    public static func isAllowedFocusedRole(_ role: String?) -> Bool {
        guard let role, !role.isEmpty else { return true }
        return !blockedFocusedRoles.contains(role)
    }
}

/// Enforces single-foreground-app & single-foreground-spreadsheet exclusivity while keeping
/// brand-new blank spreadsheets unhighlighted until the user clicks or changes cell selection.
public struct WindowInteractionState: Equatable, Sendable {
    public struct WindowKey: Hashable, Sendable {
        public let pid: Int32
        public let windowToken: Int

        public init(pid: Int32, windowToken: Int) {
            self.pid = pid
            self.windowToken = windowToken
        }
    }

    public private(set) var trackedPID: Int32 = 0
    public private(set) var trackedWindowToken: Int = 0
    public private(set) var hasUserInteracted: Bool = false
    public private(set) var lastClickTime: Double = -1000
    private var pendingClickPID: Int32 = 0
    private var interactedWindows: Set<WindowKey> = []
    private var initialSnapshots: [WindowKey: String] = [:]

    public init() {}

    /// Records a mouse click inside a foreground tracked spreadsheet app.
    public mutating func recordUserClick(pid: Int32, windowToken: Int = 0, timestamp: Double) {
        trackedPID = pid
        pendingClickPID = pid
        lastClickTime = timestamp
        hasUserInteracted = true
        if windowToken != 0 {
            trackedWindowToken = windowToken
            interactedWindows.insert(WindowKey(pid: pid, windowToken: windowToken))
        }
    }

    public mutating func bindWindowTokenIfUnset(_ windowToken: Int, forPID pid: Int32) {
        guard trackedPID == pid, trackedWindowToken == 0, windowToken != 0 else { return }
        trackedWindowToken = windowToken
        if hasUserInteracted {
            interactedWindows.insert(WindowKey(pid: pid, windowToken: windowToken))
        }
    }

    /// Enforces single-app exclusivity when switching foreground apps, preserving per-window history
    /// so returning via Cmd+Tab to an already-active spreadsheet restores cleanly without highlighting blank sheets.
    public mutating func activateForegroundApp(pid: Int32?, now: Double) {
        guard let pid, pid > 0 else {
            if (now - lastClickTime) >= 0.85 {
                trackedPID = 0
                trackedWindowToken = 0
                hasUserInteracted = false
            }
            return
        }
        if trackedPID != pid {
            if pendingClickPID == pid && (now - lastClickTime) < 0.85 {
                trackedPID = pid
                trackedWindowToken = 0
                hasUserInteracted = true
            } else {
                trackedPID = pid
                trackedWindowToken = 0
                hasUserInteracted = false
            }
        }
    }

    /// Legacy helper kept for existing call sites / tests: clears active foreground ownership
    /// unless protected by a focus-activating click within the last 0.85 seconds.
    public mutating func resetForAppOrWindowChange(now: Double) {
        if (now - lastClickTime) < 0.85 {
            return
        }
        trackedPID = 0
        trackedWindowToken = 0
        hasUserInteracted = false
    }

    /// Binds exclusively to the single active foreground spreadsheet window `windowToken` of `pid`.
    public mutating func reconcileWindowToken(_ windowToken: Int, forPID pid: Int32, now: Double) {
        guard windowToken != 0 else { return }
        let key = WindowKey(pid: pid, windowToken: windowToken)
        trackedPID = pid
        if pendingClickPID == pid && (now - lastClickTime) < 0.85 {
            trackedWindowToken = windowToken
            interactedWindows.insert(key)
            hasUserInteracted = true
            return
        }
        if trackedWindowToken != windowToken {
            trackedWindowToken = windowToken
            hasUserInteracted = interactedWindows.contains(key)
        } else {
            hasUserInteracted = hasUserInteracted || interactedWindows.contains(key)
        }
    }

    /// Evaluates Accessibility selection snapshot (`signature`, e.g. Excel Name Box `"E14"` or Numbers cell rect)
    /// so brand-new blank sheets stay clean at their initial open snapshot (`"A1"` / `"none"`),
    /// while moving selection via keyboard or mouse unlocks rendering even without Input Monitoring TCC.
    @discardableResult
    public mutating func observeSelectionSnapshot(
        signature: String?,
        forPID pid: Int32,
        windowToken: Int,
        now: Double
    ) -> Bool {
        guard pid > 0, windowToken != 0 else { return false }
        reconcileWindowToken(windowToken, forPID: pid, now: now)
        let key = WindowKey(pid: pid, windowToken: windowToken)
        if interactedWindows.contains(key) {
            hasUserInteracted = true
            return true
        }
        let cleanSig = (signature ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if let baseline = initialSnapshots[key] {
            if !cleanSig.isEmpty && cleanSig != "none" && cleanSig != baseline {
                interactedWindows.insert(key)
                hasUserInteracted = true
                return true
            }
            return false
        } else {
            initialSnapshots[key] = cleanSig.isEmpty ? "none" : cleanSig
            return false
        }
    }

    public mutating func pruneProcess(pid: Int32) {
        interactedWindows = interactedWindows.filter { $0.pid != pid }
        initialSnapshots = initialSnapshots.filter { $0.key.pid != pid }
        if trackedPID == pid {
            trackedPID = 0
            trackedWindowToken = 0
            hasUserInteracted = false
        }
    }

    public func canRender(forPID pid: Int32, windowToken: Int = 0) -> Bool {
        guard hasUserInteracted && trackedPID == pid else { return false }
        if windowToken != 0 && trackedWindowToken != 0 {
            return trackedWindowToken == windowToken
        }
        return true
    }
}

/// Detects Microsoft Excel's active column-header green underline and active row-header green bar
/// inside a captured single-window `CGImage` (`< 0.1 ms` 1D band scan), returning exact point bounds
/// for both the data grid origin (excluding row/column headers) and the active cell/range.
public enum ExcelGridDetector {
    public struct DetectedCell: Equatable, Sendable {
        public let gridOriginPt: CGPoint
        public let cellRectPt: CGRect

        public init(gridOriginPt: CGPoint, cellRectPt: CGRect) {
            self.gridOriginPt = gridOriginPt
            self.cellRectPt = cellRectPt
        }
    }

    @inline(__always)
    public static func isExcelActiveHeaderGreen(r: UInt8, g: UInt8, b: UInt8) -> Bool {
        let ri = Int(r), gi = Int(g), bi = Int(b)
        return gi >= 80 && (gi - ri) >= 18 && (gi - bi) >= 12 && ri <= 150
    }

    public static func detectActiveGridAndCell(
        in cgImage: CGImage,
        containerSizePt: CGSize
    ) -> DetectedCell? {
        let imgW = cgImage.width
        let imgH = cgImage.height
        guard imgW >= 120, imgH >= 80,
              containerSizePt.width >= 100, containerSizePt.height >= 60 else {
            return nil
        }

        let scaleX = CGFloat(imgW) / containerSizePt.width
        let scaleY = CGFloat(imgH) / containerSizePt.height
        guard scaleX >= 0.5, scaleY >= 0.5 else { return nil }

        let topBandH = min(imgH, max(24, Int((46.0 * scaleY).rounded())))
        let leftBandW = min(imgW, max(28, Int((78.0 * scaleX).rounded())))
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

        // 1. Render only the top column-header strip (imgW x topBandH) into canonical RGBA8
        var topBuf = [UInt8](repeating: 0, count: imgW * topBandH * 4)
        guard let topCropped = cgImage.cropping(to: CGRect(x: 0, y: 0, width: imgW, height: topBandH)),
              let topCtx = CGContext(
                  data: &topBuf,
                  width: imgW,
                  height: topBandH,
                  bitsPerComponent: 8,
                  bytesPerRow: imgW * 4,
                  space: colorSpace,
                  bitmapInfo: bitmapInfo
              ) else {
            return nil
        }
        topCtx.draw(topCropped, in: CGRect(x: 0, y: 0, width: imgW, height: topBandH))

        let minColScanX = min(imgW - 1, max(8, Int((14.0 * scaleX).rounded())))
        let minColRunPx = max(12, Int((16.0 * scaleX).rounded()))
        let maxColRunPx = Int((containerSizePt.width * 0.85 * scaleX).rounded())
        let maxGapX = max(2, Int((2.0 * scaleX).rounded()))
        let minTopScanY = min(topBandH - 1, max(6, Int((10.0 * scaleY).rounded())))

        var bestColRun: (y: Int, startX: Int, endX: Int, count: Int)?
        for y in minTopScanY..<topBandH {
            let rowBase = y * imgW * 4
            if let run = longestGreenRun1D(
                from: minColScanX,
                to: imgW,
                maxGap: maxGapX,
                pixelAt: { x in
                    let o = rowBase + x * 4
                    return isExcelActiveHeaderGreen(r: topBuf[o], g: topBuf[o + 1], b: topBuf[o + 2])
                }
            ) {
                let span = run.end - run.start + 1
                if span >= minColRunPx && span <= maxColRunPx {
                    // Prefer the lowest matching scanline of the header underline with strong density
                    if bestColRun == nil || run.count >= (bestColRun!.count - 4) {
                        bestColRun = (y, run.start, run.end, run.count)
                    }
                }
            }
        }

        guard let colHit = bestColRun else { return nil }

        // 2. Render only the left row-header strip (leftBandW x imgH) into canonical RGBA8
        var leftBuf = [UInt8](repeating: 0, count: leftBandW * imgH * 4)
        guard let leftCropped = cgImage.cropping(to: CGRect(x: 0, y: 0, width: leftBandW, height: imgH)),
              let leftCtx = CGContext(
                  data: &leftBuf,
                  width: leftBandW,
                  height: imgH,
                  bitsPerComponent: 8,
                  bytesPerRow: leftBandW * 4,
                  space: colorSpace,
                  bitmapInfo: bitmapInfo
              ) else {
            return nil
        }
        leftCtx.draw(leftCropped, in: CGRect(x: 0, y: 0, width: leftBandW, height: imgH))

        let minRowScanX = min(leftBandW - 1, max(6, Int((10.0 * scaleX).rounded())))
        let startRowY = min(imgH - 1, colHit.y + 1)
        let minRowRunPx = max(8, Int((10.0 * scaleY).rounded()))
        let maxRowRunPx = Int((containerSizePt.height * 0.65 * scaleY).rounded())
        let maxGapY = max(2, Int((2.0 * scaleY).rounded()))

        var bestRowRun: (x: Int, startY: Int, endY: Int, count: Int)?
        for x in minRowScanX..<leftBandW {
            if let run = longestGreenRun1D(
                from: startRowY,
                to: imgH,
                maxGap: maxGapY,
                pixelAt: { y in
                    let o = (y * leftBandW + x) * 4
                    return isExcelActiveHeaderGreen(r: leftBuf[o], g: leftBuf[o + 1], b: leftBuf[o + 2])
                }
            ) {
                let span = run.end - run.start + 1
                if span >= minRowRunPx && span <= maxRowRunPx {
                    if bestRowRun == nil || run.count >= (bestRowRun!.count - 2) {
                        bestRowRun = (x, run.start, run.end, run.count)
                    }
                }
            }
        }

        guard let rowHit = bestRowRun else { return nil }

        let gridLeftPt = CGFloat(rowHit.x + 1) / scaleX
        let gridTopPt = CGFloat(colHit.y + 1) / scaleY
        let rawMinX = max(gridLeftPt, CGFloat(colHit.startX) / scaleX)
        let rawMaxX = min(containerSizePt.width, CGFloat(colHit.endX + 1) / scaleX)
        let rawMinY = max(gridTopPt, CGFloat(rowHit.startY) / scaleY)
        let rawMaxY = min(containerSizePt.height, CGFloat(rowHit.endY + 1) / scaleY)

        guard rawMaxX - rawMinX >= 12, rawMaxY - rawMinY >= 8 else { return nil }

        return DetectedCell(
            gridOriginPt: CGPoint(x: gridLeftPt, y: gridTopPt),
            cellRectPt: CGRect(
                x: rawMinX,
                y: rawMinY,
                width: rawMaxX - rawMinX,
                height: rawMaxY - rawMinY
            )
        )
    }

    private static func longestGreenRun1D(
        from startIdx: Int,
        to endExclusive: Int,
        maxGap: Int,
        pixelAt: (Int) -> Bool
    ) -> (start: Int, end: Int, count: Int)? {
        guard startIdx < endExclusive else { return nil }
        var best: (start: Int, end: Int, count: Int)?
        var curStart = -1
        var curLastGreen = -1
        var curCount = 0
        var gap = 0

        for i in startIdx..<endExclusive {
            if pixelAt(i) {
                if curStart < 0 {
                    curStart = i
                    curCount = 1
                } else {
                    curCount += 1
                }
                curLastGreen = i
                gap = 0
            } else if curStart >= 0 {
                gap += 1
                if gap > maxGap {
                    if best == nil || curCount > best!.count {
                        best = (curStart, curLastGreen, curCount)
                    }
                    curStart = -1
                    curLastGreen = -1
                    curCount = 0
                    gap = 0
                }
            }
        }
        if curStart >= 0 && (best == nil || curCount > best!.count) {
            best = (curStart, curLastGreen, curCount)
        }
        return best
    }
}

public enum CoordinateConverter {
    /// Converts a Quartz/CG top-left-origin screen rect (as returned by AXUIElement)
    /// into a Cocoa bottom-left-origin screen rect (as expected by NSWindow/NSPanel).
    public static func quartzToCocoa(rect: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(
            x: rect.origin.x,
            y: primaryScreenHeight - rect.origin.y - rect.size.height,
            width: rect.size.width,
            height: rect.size.height
        )
    }

    /// Converts a Cocoa bottom-left-origin point (e.g., NSEvent.mouseLocation)
    /// into a Quartz/CG top-left-origin point (for AXUIElementCopyElementAtPosition).
    public static func cocoaPointToQuartz(_ point: CGPoint, primaryScreenHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: primaryScreenHeight - point.y)
    }
}
