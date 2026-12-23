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
        guard let clamped = clipSelection(selection, to: viewport) else {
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

    public static func clipSelection(_ selection: CGRect, to viewport: CGRect) -> CGRect? {
        guard isFinitePositiveRect(selection), isFinitePositiveRect(viewport) else {
            return nil
        }
        let clipped = viewport.intersection(selection)
        guard !clipped.isNull, !clipped.isEmpty,
              clipped.width > 0, clipped.height > 0 else {
            return nil
        }
        return clipped
    }

    /// Computes the union bounding box of one or more valid positive rects.
    public static func unionRects(_ rects: [CGRect]) -> CGRect? {
        var result: CGRect?
        for r in rects where isFinitePositiveRect(r) {
            result = result.map { $0.union(r) } ?? r
        }
        return result
    }

    /// Computes the active cell intersection from selected row and column rects (AXTable).
    public static func intersectRowAndColumn(row: CGRect, column: CGRect) -> CGRect? {
        guard isFinitePositiveRect(row), isFinitePositiveRect(column) else { return nil }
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
        guard point.x.isFinite, point.y.isFinite,
              isFinitePositiveRect(viewport),
              viewport.contains(point), viewport.width > 50, viewport.height > 50 else {
            return nil
        }
        let raw = CGRect(
            x: point.x - cellWidth / 2,
            y: point.y - cellHeight / 2,
            width: cellWidth,
            height: cellHeight
        )
        return clipSelection(raw, to: viewport)
    }

    /// Guards against drawing a crosshair around an entire window or tiny 1px artifact.
    public static func isCellLikeSelection(_ selection: CGRect, within viewport: CGRect) -> Bool {
        guard isFinitePositiveRect(selection), isFinitePositiveRect(viewport),
              viewport.width > 50, viewport.height > 50 else { return false }
        guard selection.width >= 8, selection.height >= 8 else { return false }
        return selection.width <= viewport.width * 0.85 && selection.height <= viewport.height * 0.65
    }

    private static func isFinitePositiveRect(_ rect: CGRect) -> Bool {
        rect.origin.x.isFinite && rect.origin.y.isFinite
            && rect.width.isFinite && rect.height.isFinite
            && rect.width > 0 && rect.height > 0
    }
}

public enum SpreadsheetWindowPolicy {
    public struct WindowCandidate: Equatable, Sendable {
        public let id: UInt32
        public let frame: CGRect

        public init(id: UInt32, frame: CGRect) {
            self.id = id
            self.frame = frame
        }
    }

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

    /// Gallery/chooser wording applied only when the window has no backing document file.
    private static let blockedGallerySubstrings: [String] = [
        "template",
        "gallery",
        "chooser"
    ]

    /// Non-spreadsheet modules of multi-document office suites. Always blocked.
    private static let blockedModuleSuffixes: [String] = [
        " writer", " writer/web", " impress", " draw", " math", " base",
        " wps writer", " wps presentation", " wps pdf",
        " onlyoffice document", " onlyoffice presentation"
    ]

    private static let spreadsheetExtensions: Set<String> = [
        "xlsx", "xlsm", "xlsb", "xls", "xltx", "xltm", "xlt",
        "ods", "fods", "ots", "csv", "tsv", "numbers", "et", "ett"
    ]

    private static let otherDocumentExtensions: Set<String> = [
        "doc", "docx", "docm", "dot", "dotx", "odt", "fodt", "ott", "rtf", "txt", "wps", "pages",
        "ppt", "pptx", "pptm", "pps", "ppsx", "odp", "fodp", "otp", "dps", "key", "odg", "pdf", "md", "html"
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
    /// (excluding galleries, template choosers, non-spreadsheet office modules, dialogs, and sheets).
    public static func isSpreadsheetDocumentWindow(
        title: String?,
        subrole: String?,
        hasDocument: Bool = false,
        bundleIdentifier: String? = nil
    ) -> Bool {
        if let sub = subrole, !sub.isEmpty, blockedSubroles.contains(sub) {
            return false
        }
        let normalized = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let extensions = documentExtensions(inTitle: normalized)
        let namesSpreadsheetFile = !extensions.isDisjoint(with: spreadsheetExtensions)

        if SpreadsheetAppCatalog.isMultiDocumentSuite(bundleIdentifier: bundleIdentifier) {
            if blockedModuleSuffixes.contains(where: normalized.hasSuffix) { return false }
            if !extensions.isDisjoint(with: otherDocumentExtensions) { return false }
            return namesSpreadsheetFile || normalized.hasSuffix(" calc") || normalized.hasSuffix(" spreadsheets")
        }

        if blockedModuleSuffixes.contains(where: normalized.hasSuffix) {
            return false
        }
        if hasDocument || namesSpreadsheetFile {
            return true
        }
        if blockedTitles.contains(normalized) {
            return false
        }
        return !blockedGallerySubstrings.contains(where: normalized.contains)
    }

    private static func documentExtensions(inTitle title: String) -> Set<String> {
        var parts = [title]
        for separator in [" — ", " – ", " - "] {
            parts = parts.flatMap { $0.components(separatedBy: separator) }
        }
        return Set(parts.compactMap { part in
            let name = part.trimmingCharacters(in: CharacterSet(charactersIn: " *•[]"))
            guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return nil }
            return String(name[name.index(after: dot)...])
        })
    }

    public static func isAllowedFocusedRole(_ role: String?) -> Bool {
        guard let role, !role.isEmpty else { return true }
        return !blockedFocusedRoles.contains(role)
    }

    /// Fails closed when ScreenCaptureKit cannot match the exact active window ID (and near geometry),
    /// or a unique near-geometry match when no window ID was supplied.
    public static func resolveActiveWindowID(
        targetWindowID: UInt32,
        targetRect: CGRect,
        candidates: [WindowCandidate]
    ) -> UInt32? {
        guard isFiniteRect(targetRect) else { return nil }
        if targetWindowID != 0 {
            guard let exact = candidates.first(where: { $0.id == targetWindowID }),
                  isNear(exact.frame, targetRect) else {
                return nil
            }
            return exact.id
        }
        let matches = candidates.filter { isNear($0.frame, targetRect) }
        return matches.count == 1 ? matches[0].id : nil
    }

    private static func isNear(_ candidate: CGRect, _ target: CGRect) -> Bool {
        guard isFiniteRect(candidate) else { return false }
        let delta = abs(candidate.origin.x - target.origin.x)
            + abs(candidate.origin.y - target.origin.y)
            + abs(candidate.width - target.width)
            + abs(candidate.height - target.height)
        return delta <= 40
    }

    private static func isFiniteRect(_ rect: CGRect) -> Bool {
        rect.origin.x.isFinite && rect.origin.y.isFinite
            && rect.width.isFinite && rect.height.isFinite
    }
}

/// Enforces single-foreground-app & single-foreground-spreadsheet exclusivity while keeping
/// brand-new blank spreadsheets unhighlighted until the user clicks inside the grid or changes cell selection.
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
    private var interactedWindows: Set<WindowKey> = []
    private var initialSnapshots: [WindowKey: String] = [:]

    public init() {}

    /// Records a click on the grid of exactly one window. A zero window token unlocks nothing.
    public mutating func recordUserClick(pid: Int32, windowToken: Int, timestamp: Double) {
        guard pid > 0, windowToken != 0 else { return }
        trackedPID = pid
        trackedWindowToken = windowToken
        interactedWindows.insert(WindowKey(pid: pid, windowToken: windowToken))
    }

    /// Enforces single-app exclusivity when switching foreground apps while keeping per-window history
    /// so Cmd+Tab back to an already-active workbook restores cleanly without highlighting blank sheets.
    public mutating func activateForegroundApp(pid: Int32?, now: Double) {
        let next = max(0, pid ?? 0)
        guard next == 0 || next != trackedPID else { return }
        trackedPID = next
        trackedWindowToken = 0
    }

    /// Evaluates Accessibility selection snapshot so brand-new blank sheets stay clean on their
    /// first real baseline selection, while genuine selection changes unlock rendering exclusively for `(pid, windowToken)`.
    @discardableResult
    public mutating func observeSelectionSnapshot(
        signature: String?,
        forPID pid: Int32,
        windowToken: Int,
        now: Double
    ) -> Bool {
        guard pid > 0, windowToken != 0 else { return false }
        trackedPID = pid
        trackedWindowToken = windowToken
        let key = WindowKey(pid: pid, windowToken: windowToken)
        if interactedWindows.contains(key) {
            return true
        }
        let trimmed = (signature ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let current = trimmed.isEmpty ? "none" : trimmed
        guard let baseline = initialSnapshots[key], baseline != "none" else {
            initialSnapshots[key] = current
            return false
        }
        guard current != "none", current != baseline else { return false }
        interactedWindows.insert(key)
        return true
    }

    public mutating func pruneProcess(pid: Int32) {
        interactedWindows = interactedWindows.filter { $0.pid != pid }
        initialSnapshots = initialSnapshots.filter { $0.key.pid != pid }
        if trackedPID == pid {
            trackedPID = 0
            trackedWindowToken = 0
        }
    }

    /// Requires both the tracker and (when provided) caller to name the exact same non-zero window.
    public func canRender(forPID pid: Int32, windowToken: Int = 0) -> Bool {
        guard pid > 0, trackedPID == pid, trackedWindowToken != 0 else { return false }
        guard windowToken == 0 || windowToken == trackedWindowToken else { return false }
        return interactedWindows.contains(WindowKey(pid: pid, windowToken: trackedWindowToken))
    }
}

/// Describes a selection relative to its enclosing table or window so moving or scrolling an untouched window
/// is never mistaken for a user selecting a different cell.
public enum SelectionSignature {
    public static func relative(_ prefix: String, cell: CGRect, to origin: CGPoint) -> String {
        let x = Int((cell.minX - origin.x).rounded())
        let y = Int((cell.minY - origin.y).rounded())
        return "\(prefix):\(x),\(y),\(Int(cell.width.rounded())),\(Int(cell.height.rounded()))"
    }
}

/// Decides which mouse-down click may unlock and anchor the crosshair.
public enum GridClickPolicy {
    public static let maximumAge: Double = 2.0

    public static func unlocksGrid(
        clickPoint: CGPoint,
        clickedWindowID: UInt32?,
        clickAge: Double,
        frontmostWindowID: UInt32,
        gridViewport: CGRect
    ) -> Bool {
        guard let clickedWindowID, clickedWindowID != 0, clickedWindowID == frontmostWindowID else { return false }
        return clickAge >= 0 && clickAge <= maximumAge && gridViewport.contains(clickPoint)
    }
}

/// Decides where an Excel crosshair may be drawn so a stale or invented cell is never highlighted.
public enum ExcelPlacement: Equatable, Sendable {
    case detected, cached, estimate, hide

    public static func resolve(
        captureSucceeded: Bool,
        hasDetectedCell: Bool,
        cacheMatchesCell: Bool,
        hasEstimate: Bool
    ) -> ExcelPlacement {
        if hasDetectedCell { return .detected }
        if captureSucceeded { return .hide }
        if cacheMatchesCell { return .cached }
        return hasEstimate ? .estimate : .hide
    }
}

/// Detects Microsoft Excel's active column-header green underline and active row-header green bar
/// inside a captured single-window `CGImage`, ignoring thick green cell fills in Row 1 or Column A.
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

        // 1. Top column-header band: find first thin green underline from the outer top edge.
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

        guard let colHit = firstHeaderBar(
            lines: minTopScanY..<topBandH,
            maxThickness: max(2, Int((4.0 * scaleY).rounded())),
            endTolerance: max(2, Int((3.0 * scaleX).rounded())),
            spanRange: minColRunPx...max(minColRunPx, maxColRunPx),
            runAt: { y in
                greenRun(from: minColScanX, to: imgW, maxGap: maxGapX) { x in
                    let o = (y * imgW + x) * 4
                    return (topBuf[o], topBuf[o + 1], topBuf[o + 2])
                }
            }
        ) else {
            return nil
        }

        // 2. Left row-header band: find first thin green vertical bar from the outer left edge.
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
        let startRowY = min(imgH - 1, colHit.line + 1)
        let minRowRunPx = max(8, Int((10.0 * scaleY).rounded()))
        let maxRowRunPx = Int((containerSizePt.height * 0.65 * scaleY).rounded())
        let maxGapY = max(2, Int((2.0 * scaleY).rounded()))

        guard let rowHit = firstHeaderBar(
            lines: minRowScanX..<leftBandW,
            maxThickness: max(2, Int((4.0 * scaleX).rounded())),
            endTolerance: max(2, Int((3.0 * scaleY).rounded())),
            spanRange: minRowRunPx...max(minRowRunPx, maxRowRunPx),
            runAt: { x in
                greenRun(from: startRowY, to: imgH, maxGap: maxGapY) { y in
                    let o = (y * leftBandW + x) * 4
                    return (leftBuf[o], leftBuf[o + 1], leftBuf[o + 2])
                }
            }
        ) else {
            return nil
        }

        let gridLeftPt = CGFloat(rowHit.line + 1) / scaleX
        let gridTopPt = CGFloat(colHit.line + 1) / scaleY
        let rawMinX = max(gridLeftPt, CGFloat(colHit.start) / scaleX)
        let rawMaxX = min(containerSizePt.width, CGFloat(colHit.end + 1) / scaleX)
        let rawMinY = max(gridTopPt, CGFloat(rowHit.start) / scaleY)
        let rawMaxY = min(containerSizePt.height, CGFloat(rowHit.end + 1) / scaleY)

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

    private struct GreenRun {
        var start: Int
        var end: Int
        var count = 0
        var sum = (r: 0, g: 0, b: 0)

        func colorDistance(to other: GreenRun) -> Int {
            abs(sum.r / count - other.sum.r / other.count)
                + abs(sum.g / count - other.sum.g / other.count)
                + abs(sum.b / count - other.sum.b / other.count)
        }
    }

    private struct HeaderBar {
        let line: Int
        let start: Int
        let end: Int
    }

    private static func greenRun(
        from startIdx: Int,
        to endExclusive: Int,
        maxGap: Int,
        pixelAt: (Int) -> (UInt8, UInt8, UInt8)
    ) -> GreenRun? {
        var best: GreenRun?
        var current: GreenRun?
        for i in startIdx..<max(startIdx, endExclusive) {
            let (r, g, b) = pixelAt(i)
            if isExcelActiveHeaderGreen(r: r, g: g, b: b) {
                var run = current ?? GreenRun(start: i, end: i)
                run.end = i
                run.count += 1
                run.sum.r += Int(r)
                run.sum.g += Int(g)
                run.sum.b += Int(b)
                current = run
            } else if let run = current, i - run.end > maxGap {
                if run.count > (best?.count ?? 0) { best = run }
                current = nil
            }
        }
        if let run = current, run.count > (best?.count ?? 0) { best = run }
        return best
    }

    private static func firstHeaderBar(
        lines: Range<Int>,
        maxThickness: Int,
        endTolerance: Int,
        spanRange: ClosedRange<Int>,
        runAt: (Int) -> GreenRun?
    ) -> HeaderBar? {
        var segments: [(first: Int, last: Int, run: GreenRun)] = []
        for line in lines {
            guard let run = runAt(line), spanRange.contains(run.end - run.start + 1) else { continue }
            if let previous = segments.last, previous.last == line - 1,
               abs(previous.run.start - run.start) <= endTolerance,
               abs(previous.run.end - run.end) <= endTolerance,
               previous.run.colorDistance(to: run) <= 30 {
                segments[segments.count - 1].last = line
            } else {
                segments.append((line, line, run))
            }
        }

        func isThin(_ index: Int) -> Bool {
            segments[index].last - segments[index].first < maxThickness && segments[index].last < lines.upperBound - 1
        }

        guard let firstThin = segments.indices.first(where: isThin) else {
            guard let header = segments.first, header.first == lines.lowerBound, header.last < lines.upperBound - 1 else {
                return nil
            }
            return HeaderBar(line: header.last, start: header.run.start, end: header.run.end)
        }
        var last = firstThin
        while last + 1 < segments.count, isThin(last + 1),
              segments[last + 1].first == segments[last].last + 1,
              abs(segments[last + 1].run.start - segments[last].run.start) <= endTolerance,
              abs(segments[last + 1].run.end - segments[last].run.end) <= endTolerance,
              segments[last + 1].last - segments[firstThin].first < maxThickness {
            last += 1
        }
        return HeaderBar(line: segments[last].last, start: segments[last].run.start, end: segments[last].run.end)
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
