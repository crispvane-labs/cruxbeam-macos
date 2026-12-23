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

    override var isOpaque: Bool { false }

    func update(
        strips: CrosshairStrips?,
        style: HighlightStyle,
        invertedBackdrop: CGImage? = nil,
        backdropRect: CGRect = .zero
    ) {
        self.strips = strips
        self.highlightStyle = style
        self.invertedBackdropImage = invertedBackdrop
        self.backdropDrawRect = backdropRect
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
            } else {
                // High-visibility fallback while async capture settles or if Screen Recording is denied
                NSColor.black.withAlphaComponent(0.30).setFill()
                NSColor.black.setStroke()
                for rect in rects {
                    rect.fill()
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
                }
            } else {
                NSColor.white.withAlphaComponent(0.18).setFill()
                NSColor.black.setStroke()
                for rect in rects {
                    rect.fill()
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
    private var cachedPID: pid_t = 0
    private var cachedViewportSize: CGSize = .zero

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
    }

    func show(
        targetPID: pid_t,
        targetWindowQuartz: CGRect,
        viewportQuartz: CGRect,
        viewportCocoa: CGRect,
        selectionCocoa: CGRect,
        style: HighlightStyle
    ) {
        guard viewportCocoa.width > 50, viewportCocoa.height > 50 else {
            hideOverlay()
            return
        }

        let localViewport = CGRect(origin: .zero, size: viewportCocoa.size)
        let localSelection = CGRect(
            x: selectionCocoa.origin.x - viewportCocoa.origin.x,
            y: selectionCocoa.origin.y - viewportCocoa.origin.y,
            width: selectionCocoa.size.width,
            height: selectionCocoa.size.height
        )

        guard let strips = CrosshairGeometry.computeStrips(viewport: localViewport, selection: localSelection) else {
            hideOverlay()
            return
        }

        if cachedPID != targetPID || abs(cachedViewportSize.width - localViewport.width) > 2 || abs(cachedViewportSize.height - localViewport.height) > 2 {
            cachedBackdrop = nil
            cachedPID = targetPID
            cachedViewportSize = localViewport.size
        }

        setFrame(viewportCocoa, display: true)
        overlayView.frame = localViewport

        if style == .systemLightBlue {
            captureTask?.cancel()
            overlayView.update(strips: strips, style: style, invertedBackdrop: nil)
            orderFrontRegardless()
            onCaptureHealth?(true, "System Light Blue (no capture needed)")
            return
        }

        // CRITICAL FIX: Render and order front SYNCHRONOUSLY immediately using cached backdrop
        // (or visible fallback) so rapid mouse/AX events never starve visibility!
        overlayView.update(
            strips: strips,
            style: style,
            invertedBackdrop: cachedBackdrop,
            backdropRect: cachedBackdropRect
        )
        orderFrontRegardless()

        latestRequestID &+= 1
        let requestID = latestRequestID
        let scale = max(1.0, self.backingScaleFactor)
        let context = self.ciContext

        captureTask?.cancel()
        captureTask = Task { [weak self] in
            let outcome = await Self.captureInvertedWindowViewport(
                targetPID: targetPID,
                targetWindowQuartz: targetWindowQuartz,
                viewportQuartz: viewportQuartz,
                localViewportSize: localViewport.size,
                scale: scale,
                style: style,
                ciContext: context
            )
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, self.latestRequestID == requestID else { return }
                switch outcome {
                case let .inverted(img, drawRect):
                    self.cachedBackdrop = img
                    self.cachedBackdropRect = drawRect
                    self.overlayView.update(
                        strips: strips,
                        style: style,
                        invertedBackdrop: img,
                        backdropRect: drawRect
                    )
                    self.orderFrontRegardless()
                    self.onCaptureHealth?(true, "Live Window Invert ✓")
                case .lightSheetNoInvertNeeded:
                    self.cachedBackdrop = nil
                    self.overlayView.update(strips: strips, style: style, invertedBackdrop: nil)
                    self.orderFrontRegardless()
                    self.onCaptureHealth?(true, "White/Black Frame ✓")
                case let .deniedOrFailed(reason):
                    self.cachedBackdrop = nil
                    self.overlayView.update(strips: strips, style: style, invertedBackdrop: nil)
                    self.orderFrontRegardless()
                    self.onCaptureHealth?(false, reason)
                }
            }
        }
    }

    func hideOverlay() {
        captureTask?.cancel()
        latestRequestID &+= 1
        cachedBackdrop = nil
        overlayView.update(strips: nil, style: .systemLightBlue, invertedBackdrop: nil)
        if isVisible {
            orderOut(nil)
        }
    }

    private enum CaptureOutcome: Sendable {
        case inverted(CGImage, CGRect)
        case lightSheetNoInvertNeeded
        case deniedOrFailed(String)
    }

    /// Captures EXCLUSIVELY the single active spreadsheet window via `desktopIndependentWindow`.
    private nonisolated static func captureInvertedWindowViewport(
        targetPID: pid_t,
        targetWindowQuartz: CGRect,
        viewportQuartz: CGRect,
        localViewportSize: CGSize,
        scale: CGFloat,
        style: HighlightStyle,
        ciContext: CIContext
    ) async -> CaptureOutcome {
        do {
            let shareable = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            let pidWindows = shareable.windows.filter {
                $0.owningApplication?.processID == targetPID && $0.isOnScreen && $0.frame.width > 180 && $0.frame.height > 120
            }
            guard let targetWindow = pidWindows.min(by: { a, b in
                let da = abs(a.frame.origin.x - targetWindowQuartz.origin.x) + abs(a.frame.origin.y - targetWindowQuartz.origin.y)
                    + abs(a.frame.width - targetWindowQuartz.width) + abs(a.frame.height - targetWindowQuartz.height)
                let db = abs(b.frame.origin.x - targetWindowQuartz.origin.x) + abs(b.frame.origin.y - targetWindowQuartz.origin.y)
                    + abs(b.frame.width - targetWindowQuartz.width) + abs(b.frame.height - targetWindowQuartz.height)
                return da < db
            }) else {
                return .deniedOrFailed("Target window not found in ScreenCaptureKit")
            }

            let clippedQuartz = viewportQuartz.intersection(targetWindow.frame)
            guard !clippedQuartz.isNull, !clippedQuartz.isEmpty,
                  clippedQuartz.width > 20, clippedQuartz.height > 20 else {
                return .deniedOrFailed("Viewport outside window bounds")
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
            let ciInput = CIImage(cgImage: rawImage)

            if style == .whiteHighlightBlackText {
                if !isImageMostlyDark(ciInput, ciContext: ciContext) {
                    return .lightSheetNoInvertNeeded
                }
            }

            guard let invertFilter = CIFilter(name: "CIColorInvert") else {
                return .deniedOrFailed("CIColorInvert unavailable")
            }
            invertFilter.setValue(ciInput, forKey: kCIInputImageKey)
            guard let invertedCI = invertFilter.outputImage,
                  let outCG = ciContext.createCGImage(invertedCI, from: invertedCI.extent) else {
                return .deniedOrFailed("CoreImage render failed")
            }

            // Map clippedQuartz into local Cocoa overlayView coordinates (bottom-left origin)
            let drawX = clippedQuartz.origin.x - viewportQuartz.origin.x
            let drawY = localViewportSize.height - (clippedQuartz.origin.y - viewportQuartz.origin.y) - relH
            let drawRect = CGRect(x: drawX, y: drawY, width: relW, height: relH)
            return .inverted(outCG, drawRect)
        } catch {
            return .deniedOrFailed("Screen Recording denied by macOS — toggle Cruxbeam in System Settings")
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
