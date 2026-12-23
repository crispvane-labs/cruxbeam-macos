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

    override var isOpaque: Bool { false }

    func update(strips: CrosshairStrips?, style: HighlightStyle, invertedBackdrop: CGImage? = nil) {
        self.strips = strips
        self.highlightStyle = style
        self.invertedBackdropImage = invertedBackdrop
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
                for rect in rects {
                    ctx.saveGState()
                    ctx.clip(to: rect)
                    ctx.draw(cgImg, in: bounds)
                    ctx.restoreGState()
                }
            } else {
                NSColor.black.setStroke()
                for rect in rects {
                    let path = NSBezierPath(rect: rect.insetBy(dx: 1.0, dy: 1.0))
                    path.lineWidth = 2.0
                    path.stroke()
                }
            }

        case .whiteHighlightBlackText:
            if let cgImg = invertedBackdropImage, let ctx = NSGraphicsContext.current?.cgContext {
                for rect in rects {
                    ctx.saveGState()
                    ctx.clip(to: rect)
                    ctx.draw(cgImg, in: bounds)
                    ctx.restoreGState()
                }
            } else {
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

        setFrame(viewportCocoa, display: true)
        overlayView.frame = localViewport

        if style == .systemLightBlue || !CGPreflightScreenCaptureAccess() {
            captureTask?.cancel()
            overlayView.update(strips: strips, style: style, invertedBackdrop: nil)
            orderFrontRegardless()
            return
        }

        latestRequestID &+= 1
        let requestID = latestRequestID
        let scale = self.backingScaleFactor
        let context = self.ciContext

        captureTask?.cancel()
        captureTask = Task { [weak self] in
            let inverted = await Self.captureInvertedWindowViewport(
                targetPID: targetPID,
                targetWindowQuartz: targetWindowQuartz,
                viewportQuartz: viewportQuartz,
                scale: scale,
                style: style,
                ciContext: context
            )
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, self.latestRequestID == requestID else { return }
                self.overlayView.update(strips: strips, style: style, invertedBackdrop: inverted)
                self.orderFrontRegardless()
            }
        }
    }

    func hideOverlay() {
        captureTask?.cancel()
        latestRequestID &+= 1
        overlayView.update(strips: nil, style: .systemLightBlue, invertedBackdrop: nil)
        if isVisible {
            orderOut(nil)
        }
    }

    /// Captures EXCLUSIVELY the single active spreadsheet window via `desktopIndependentWindow`,
    /// preventing Cmd+Tab app icons, desktop icons, or other apps' windows from ever appearing in the crosshair.
    private nonisolated static func captureInvertedWindowViewport(
        targetPID: pid_t,
        targetWindowQuartz: CGRect,
        viewportQuartz: CGRect,
        scale: CGFloat,
        style: HighlightStyle,
        ciContext: CIContext
    ) async -> CGImage? {
        do {
            let shareable = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            let pidWindows = shareable.windows.filter {
                $0.owningApplication?.processID == targetPID && $0.isOnScreen && $0.frame.width > 180 && $0.frame.height > 120
            }
            // Pick the window whose frame best matches targetWindowQuartz
            guard let targetWindow = pidWindows.min(by: { a, b in
                let da = abs(a.frame.origin.x - targetWindowQuartz.origin.x) + abs(a.frame.origin.y - targetWindowQuartz.origin.y)
                    + abs(a.frame.width - targetWindowQuartz.width) + abs(a.frame.height - targetWindowQuartz.height)
                let db = abs(b.frame.origin.x - targetWindowQuartz.origin.x) + abs(b.frame.origin.y - targetWindowQuartz.origin.y)
                    + abs(b.frame.width - targetWindowQuartz.width) + abs(b.frame.height - targetWindowQuartz.height)
                return da < db
            }) else {
                return nil
            }

            let filter = SCContentFilter(desktopIndependentWindow: targetWindow)
            let relX = max(0, viewportQuartz.origin.x - targetWindow.frame.origin.x)
            let relY = max(0, viewportQuartz.origin.y - targetWindow.frame.origin.y)
            let relW = min(viewportQuartz.width, targetWindow.frame.width - relX)
            let relH = min(viewportQuartz.height, targetWindow.frame.height - relY)
            guard relW > 20, relH > 20 else { return nil }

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
                    return nil
                }
            }

            guard let invertFilter = CIFilter(name: "CIColorInvert") else { return nil }
            invertFilter.setValue(ciInput, forKey: kCIInputImageKey)
            guard let invertedCI = invertFilter.outputImage else { return nil }
            return ciContext.createCGImage(invertedCI, from: invertedCI.extent)
        } catch {
            return nil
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
