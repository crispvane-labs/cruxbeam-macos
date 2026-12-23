import AppKit
import CoreImage
import CruxbeamCore
import Foundation
@preconcurrency import ScreenCaptureKit

@MainActor
final class CrosshairOverlayView: NSView {
    private var strips: CrosshairStrips?
    private var highlightStyle: HighlightStyle = .systemLightBlue
    private var invertedBackdropImage: CGImage?
    private var backdropDrawRect: CGRect = .zero
    private var showFallbackWithoutBackdrop: Bool = false
    private var drawStripOutline: Bool = false

    override var isOpaque: Bool { false }

    func update(
        strips: CrosshairStrips?,
        style: HighlightStyle,
        invertedBackdrop: CGImage? = nil,
        backdropRect: CGRect = .zero,
        showFallbackWithoutBackdrop: Bool = false,
        drawStripOutline: Bool = false
    ) {
        self.strips = strips
        self.highlightStyle = style
        self.invertedBackdropImage = invertedBackdrop
        self.backdropDrawRect = backdropRect
        self.showFallbackWithoutBackdrop = showFallbackWithoutBackdrop
        self.drawStripOutline = drawStripOutline
        self.needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        dirtyRect.fill()

        guard let strips else { return }
        let rects = [strips.top, strips.bottom, strips.left, strips.right].filter {
            $0.width > 0.5 && $0.height > 0.5
        }
        guard !rects.isEmpty else { return }

        switch highlightStyle {
        case .systemLightBlue:
            NSColor.systemBlue.withAlphaComponent(0.22).setFill()
            for rect in rects {
                rect.fill()
            }

        case .blackHighlightWhiteText:
            if let cgImg = invertedBackdropImage, let ctx = NSGraphicsContext.current?.cgContext {
                let targetRect = backdropDrawRect.width > 0 ? backdropDrawRect : bounds
                for rect in rects {
                    ctx.saveGState()
                    ctx.clip(to: rect)
                    ctx.draw(cgImg, in: targetRect)
                    ctx.restoreGState()
                }
            } else if showFallbackWithoutBackdrop {
                NSColor.black.setStroke()
                for rect in rects {
                    let path = NSBezierPath(rect: rect.insetBy(dx: 1.0, dy: 1.0))
                    path.lineWidth = 2.0
                    path.stroke()
                }
            }

        case .whiteHighlightBlackText:
            if let cgImg = invertedBackdropImage, let ctx = NSGraphicsContext.current?.cgContext {
                let targetRect = backdropDrawRect.width > 0 ? backdropDrawRect : bounds
                for rect in rects {
                    ctx.saveGState()
                    ctx.clip(to: rect)
                    ctx.draw(cgImg, in: targetRect)
                    ctx.restoreGState()
                    if drawStripOutline {
                        NSColor.black.setStroke()
                        let path = NSBezierPath(rect: rect.insetBy(dx: 0.75, dy: 0.75))
                        path.lineWidth = 1.5
                        path.stroke()
                    }
                }
            } else if showFallbackWithoutBackdrop {
                NSColor.black.setStroke()
                for rect in rects {
                    let path = NSBezierPath(rect: rect.insetBy(dx: 1.0, dy: 1.0))
                    path.lineWidth = 2.0
                    path.stroke()
                }
            }
        }
    }
}

@MainActor
final class CrosshairOverlayPanel: NSPanel {
    private let overlayView = CrosshairOverlayView()
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private var captureTask: Task<Void, Never>?
    private var latestRequestID: UInt64 = 0
    private var cachedBackdrop: CGImage?
    private var cachedBackdropRect: CGRect = .zero
    private var cachedDrawOutline: Bool = false
    private var cachedWindowID: CGWindowID = 0
    private var cachedPID: pid_t = 0
    private var cachedViewportSize: CGSize = .zero
    private var cachedExcelCellKey: String = ""
    private var cachedExcelDetected: ExcelGridDetector.DetectedCell?
    private var captureInFlight = false
    private var isParked = false

    /// Whether the panel already reflects, or is about to reflect, the last `show(...)` request.
    var isCurrent: Bool { isVisible || isParked || captureInFlight }

    var onCaptureHealth: (@MainActor (Bool, String) -> Void)?

    init() {
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        hidesOnDeactivate = false
        contentView = overlayView
        // Keep crosshair appearance constant regardless of Cruxbeam Settings Light/Dark mode.
        appearance = NSAppearance(named: .aqua)
    }

    func show(
        targetPID: pid_t,
        targetWindowID: CGWindowID,
        targetWindowQuartz: CGRect,
        viewportQuartz: CGRect,
        viewportCocoa: CGRect,
        selectionCocoa: CGRect,
        style: HighlightStyle,
        isExcelMode: Bool = false,
        excelCellRef: String? = nil,
        excelHasEstimate: Bool = false
    ) {
        // Invalidate any earlier capture upfront so stale frames can never repaint over this request.
        captureTask?.cancel()
        latestRequestID &+= 1
        captureInFlight = false
        isParked = false

        guard viewportCocoa.width > 50, viewportCocoa.height > 50 else {
            hideOverlay()
            return
        }

        let localViewport = CGRect(origin: .zero, size: viewportCocoa.size)
        let fallbackLocalSelection = CGRect(
            x: selectionCocoa.origin.x - viewportCocoa.origin.x,
            y: selectionCocoa.origin.y - viewportCocoa.origin.y,
            width: selectionCocoa.size.width,
            height: selectionCocoa.size.height
        )

        if isVisible && (cachedPID != targetPID || cachedWindowID != targetWindowID) {
            orderOut(nil)
        }

        if cachedPID != targetPID
            || cachedWindowID != targetWindowID
            || abs(cachedViewportSize.width - localViewport.width) > 2
            || abs(cachedViewportSize.height - localViewport.height) > 2 {
            cachedBackdrop = nil
            cachedDrawOutline = false
            cachedExcelDetected = nil
            cachedExcelCellKey = ""
            cachedPID = targetPID
            cachedWindowID = targetWindowID
            cachedViewportSize = localViewport.size
        }

        let excelKey = "\(targetPID):\(targetWindowID):\(excelCellRef ?? "")"
        let screenCapturePermitted = CGPreflightScreenCaptureAccess()
        let initialStrips: CrosshairStrips? = {
            if isExcelMode {
                return excelStrips(
                    detected: nil,
                    captureSucceeded: false,
                    cacheKey: excelKey,
                    estimate: excelHasEstimate && !screenCapturePermitted ? fallbackLocalSelection : nil,
                    viewport: localViewport
                )
            }
            return CrosshairGeometry.computeStrips(viewport: localViewport, selection: fallbackLocalSelection)
        }()

        setFrame(viewportCocoa, display: true)
        overlayView.frame = localViewport

        if style == .systemLightBlue && !isExcelMode {
            guard let strips = initialStrips else {
                hideOverlay()
                return
            }
            overlayView.update(
                strips: strips,
                style: style,
                invertedBackdrop: nil,
                showFallbackWithoutBackdrop: false
            )
            orderFrontRegardless()
            onCaptureHealth?(true, "System Light Blue ✓")
            return
        }

        if !screenCapturePermitted {
            guard let strips = initialStrips else {
                hideOverlay()
                return
            }
            overlayView.update(
                strips: strips,
                style: style,
                invertedBackdrop: nil,
                showFallbackWithoutBackdrop: true
            )
            orderFrontRegardless()
            onCaptureHealth?(false, "Grant Screen Recording for pixel-exact highlight")
            return
        }

        if let strips = initialStrips, (cachedBackdrop != nil || style == .systemLightBlue) {
            overlayView.update(
                strips: strips,
                style: style,
                invertedBackdrop: style == .systemLightBlue ? nil : cachedBackdrop,
                backdropRect: cachedBackdropRect,
                showFallbackWithoutBackdrop: false,
                drawStripOutline: cachedDrawOutline
            )
            orderFrontRegardless()
        }

        let requestID = latestRequestID
        let scale = max(1.0, self.backingScaleFactor)
        let context = self.ciContext

        captureInFlight = true
        captureTask = Task { [weak self] in
            let outcome = await Self.captureSingleSpreadsheetWindow(
                targetPID: targetPID,
                targetWindowID: targetWindowID,
                targetWindowQuartz: targetWindowQuartz,
                viewportQuartz: viewportQuartz,
                localViewportSize: localViewport.size,
                scale: scale,
                style: style,
                isExcelMode: isExcelMode,
                ciContext: context
            )
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, self.latestRequestID == requestID else { return }
                self.captureInFlight = false

                let resolvedStrips: CrosshairStrips? = {
                    if isExcelMode {
                        if let detected = outcome.excelDetected {
                            self.cachedExcelDetected = detected
                            self.cachedExcelCellKey = excelKey
                        }
                        return self.excelStrips(
                            detected: outcome.excelDetected,
                            captureSucceeded: outcome.captured,
                            cacheKey: excelKey,
                            estimate: excelHasEstimate ? fallbackLocalSelection : nil,
                            viewport: localViewport
                        )
                    }
                    return CrosshairGeometry.computeStrips(viewport: localViewport, selection: fallbackLocalSelection)
                }()

                guard let strips = resolvedStrips else {
                    self.hideOverlay()
                    self.isParked = true
                    if case let .deniedOrFailed(reason) = outcome.visual {
                        self.onCaptureHealth?(false, reason)
                    } else {
                        self.onCaptureHealth?(true, "Active cell is outside the visible grid")
                    }
                    return
                }

                switch outcome.visual {
                case .lightBlueReady:
                    self.cachedBackdrop = nil
                    self.cachedDrawOutline = false
                    self.overlayView.update(
                        strips: strips,
                        style: .systemLightBlue,
                        invertedBackdrop: nil,
                        showFallbackWithoutBackdrop: false
                    )
                    self.orderFrontRegardless()
                    self.onCaptureHealth?(true, isExcelMode ? "Excel Header Lock ✓" : "System Light Blue ✓")

                case let .inverted(img, drawRect):
                    self.cachedBackdrop = img
                    self.cachedBackdropRect = drawRect
                    self.cachedDrawOutline = false
                    self.overlayView.update(
                        strips: strips,
                        style: style,
                        invertedBackdrop: img,
                        backdropRect: drawRect,
                        showFallbackWithoutBackdrop: false,
                        drawStripOutline: false
                    )
                    self.orderFrontRegardless()
                    self.onCaptureHealth?(true, isExcelMode ? "Excel Live Invert ✓" : "Live Window Invert ✓")

                case let .capturedLightSheet(img, drawRect):
                    self.cachedBackdrop = img
                    self.cachedBackdropRect = drawRect
                    self.cachedDrawOutline = true
                    self.overlayView.update(
                        strips: strips,
                        style: style,
                        invertedBackdrop: img,
                        backdropRect: drawRect,
                        showFallbackWithoutBackdrop: false,
                        drawStripOutline: true
                    )
                    self.orderFrontRegardless()
                    self.onCaptureHealth?(true, "White/Black Frame ✓")

                case let .deniedOrFailed(reason):
                    self.cachedBackdrop = nil
                    self.cachedDrawOutline = false
                    self.overlayView.update(
                        strips: strips,
                        style: style,
                        invertedBackdrop: nil,
                        showFallbackWithoutBackdrop: true
                    )
                    self.orderFrontRegardless()
                    self.onCaptureHealth?(false, reason)
                }
            }
        }
    }

    func hideOverlay() {
        captureTask?.cancel()
        latestRequestID &+= 1
        captureInFlight = false
        isParked = false
        cachedBackdrop = nil
        cachedDrawOutline = false
        overlayView.update(strips: nil, style: .systemLightBlue, invertedBackdrop: nil)
        if isVisible {
            orderOut(nil)
        }
    }

    private func excelStrips(
        detected: ExcelGridDetector.DetectedCell?,
        captureSucceeded: Bool,
        cacheKey: String,
        estimate: CGRect?,
        viewport: CGRect
    ) -> CrosshairStrips? {
        let cached = cacheKey == cachedExcelCellKey ? cachedExcelDetected : nil
        switch ExcelPlacement.resolve(
            captureSucceeded: captureSucceeded,
            hasDetectedCell: detected != nil,
            cacheMatchesCell: cached != nil,
            hasEstimate: estimate != nil
        ) {
        case .detected:
            return detected.flatMap { Self.computeExcelStrips(detected: $0, containerSize: viewport.size) }
        case .cached:
            return cached.flatMap { Self.computeExcelStrips(detected: $0, containerSize: viewport.size) }
        case .estimate:
            return estimate.flatMap { CrosshairGeometry.computeStrips(viewport: viewport, selection: $0) }
        case .hide:
            return nil
        }
    }

    private static func computeExcelStrips(
        detected: ExcelGridDetector.DetectedCell,
        containerSize: CGSize
    ) -> CrosshairStrips? {
        let gridViewportLocal = CGRect(
            x: detected.gridOriginPt.x,
            y: 0,
            width: max(0, containerSize.width - detected.gridOriginPt.x),
            height: max(0, containerSize.height - detected.gridOriginPt.y)
        )
        let cellLocal = CGRect(
            x: detected.cellRectPt.minX,
            y: containerSize.height - detected.cellRectPt.maxY,
            width: detected.cellRectPt.width,
            height: detected.cellRectPt.height
        )
        return CrosshairGeometry.computeStrips(viewport: gridViewportLocal, selection: cellLocal)
    }

    private enum VisualOutcome: Sendable {
        case lightBlueReady
        case inverted(CGImage, CGRect)
        case capturedLightSheet(CGImage, CGRect)
        case deniedOrFailed(String)
    }

    private struct CaptureResult: Sendable {
        var captured = false
        let visual: VisualOutcome
        let excelDetected: ExcelGridDetector.DetectedCell?
    }

    /// Captures EXCLUSIVELY the single active foreground spreadsheet window via `desktopIndependentWindow`,
    /// failing closed if ScreenCaptureKit cannot match the exact window ID.
    private nonisolated static func captureSingleSpreadsheetWindow(
        targetPID: pid_t,
        targetWindowID: CGWindowID,
        targetWindowQuartz: CGRect,
        viewportQuartz: CGRect,
        localViewportSize: CGSize,
        scale: CGFloat,
        style: HighlightStyle,
        isExcelMode: Bool,
        ciContext: CIContext
    ) async -> CaptureResult {
        do {
            let shareable = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            let pidWindows = shareable.windows.filter {
                $0.owningApplication?.processID == targetPID && $0.isOnScreen && $0.windowLayer == 0
                    && $0.frame.width > 180 && $0.frame.height > 120
            }

            let candidates = pidWindows.map {
                SpreadsheetWindowPolicy.WindowCandidate(id: $0.windowID, frame: $0.frame)
            }
            let matchedWindowID = SpreadsheetWindowPolicy.resolveActiveWindowID(
                targetWindowID: targetWindowID,
                targetRect: targetWindowQuartz,
                candidates: candidates
            )
            guard let windowID = matchedWindowID,
                  let targetWindow = pidWindows.first(where: { $0.windowID == windowID }) else {
                return CaptureResult(visual: .deniedOrFailed("Target spreadsheet window not found"), excelDetected: nil)
            }

            let clippedQuartz = viewportQuartz.intersection(targetWindow.frame)
            guard !clippedQuartz.isNull, !clippedQuartz.isEmpty,
                  clippedQuartz.width > 20, clippedQuartz.height > 20 else {
                return CaptureResult(visual: .deniedOrFailed("Viewport outside window bounds"), excelDetected: nil)
            }

            let relX = clippedQuartz.origin.x - targetWindow.frame.origin.x
            let relY = clippedQuartz.origin.y - targetWindow.frame.origin.y
            let relW = clippedQuartz.width
            let relH = clippedQuartz.height

            let filter = SCContentFilter(desktopIndependentWindow: targetWindow)
            let config = SCStreamConfiguration()
            config.sourceRect = CGRect(x: relX, y: relY, width: relW, height: relH)
            config.width = max(1, Int((relW * scale).rounded()))
            config.height = max(1, Int((relH * scale).rounded()))
            config.showsCursor = false
            config.capturesAudio = false

            let rawImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)

            let excelCell: ExcelGridDetector.DetectedCell? = isExcelMode
                ? ExcelGridDetector.detectActiveGridAndCell(
                    in: rawImage,
                    containerSizePt: CGSize(width: relW, height: relH)
                ).map { det in
                    let dx = clippedQuartz.origin.x - viewportQuartz.origin.x
                    let dy = clippedQuartz.origin.y - viewportQuartz.origin.y
                    return ExcelGridDetector.DetectedCell(
                        gridOriginPt: CGPoint(x: det.gridOriginPt.x + dx, y: det.gridOriginPt.y + dy),
                        cellRectPt: det.cellRectPt.offsetBy(dx: dx, dy: dy)
                    )
                }
                : nil

            if style == .systemLightBlue {
                return CaptureResult(captured: true, visual: .lightBlueReady, excelDetected: excelCell)
            }

            let drawX = clippedQuartz.origin.x - viewportQuartz.origin.x
            let drawY = localViewportSize.height - (clippedQuartz.origin.y - viewportQuartz.origin.y) - relH
            let drawRect = CGRect(x: drawX, y: drawY, width: relW, height: relH)

            let ciInput = CIImage(cgImage: rawImage)
            if style == .whiteHighlightBlackText && !isImageMostlyDark(ciInput, ciContext: ciContext) {
                return CaptureResult(captured: true, visual: .capturedLightSheet(rawImage, drawRect), excelDetected: excelCell)
            }

            guard let invertFilter = CIFilter(name: "CIColorInvert") else {
                return CaptureResult(captured: true, visual: .deniedOrFailed("CIColorInvert unavailable"), excelDetected: excelCell)
            }
            invertFilter.setValue(ciInput, forKey: kCIInputImageKey)
            guard let invertedCI = invertFilter.outputImage,
                  let outCG = ciContext.createCGImage(invertedCI, from: invertedCI.extent) else {
                return CaptureResult(captured: true, visual: .deniedOrFailed("CoreImage render failed"), excelDetected: excelCell)
            }

            return CaptureResult(captured: true, visual: .inverted(outCG, drawRect), excelDetected: excelCell)
        } catch {
            return CaptureResult(
                visual: .deniedOrFailed(
                    CGPreflightScreenCaptureAccess()
                        ? "Screen capture failed — retrying"
                        : "Screen Recording denied — toggle Cruxbeam in System Settings"
                ),
                excelDetected: nil
            )
        }
    }

    private nonisolated static func isImageMostlyDark(_ image: CIImage, ciContext: CIContext) -> Bool {
        guard let avgFilter = CIFilter(name: "CIAreaAverage") else { return false }
        avgFilter.setValue(image, forKey: kCIInputImageKey)
        avgFilter.setValue(CIVector(cgRect: image.extent), forKey: kCIInputExtentKey)
        guard let out = avgFilter.outputImage else { return false }
        var pixel = [UInt8](repeating: 255, count: 4)
        ciContext.render(
            out,
            toBitmap: &pixel,
            rowBytes: 4,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )
        let luminance = (0.2126 * Double(pixel[0]) + 0.7152 * Double(pixel[1]) + 0.0722 * Double(pixel[2])) / 255.0
        return luminance < 0.45
    }
}
