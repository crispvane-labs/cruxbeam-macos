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
                // True pixel-inverted Black Background (#000000) + White Text (#FFFFFF)
                // clipped strictly to the 4 crosshair strips!
                for rect in rects {
                    ctx.saveGState()
                    ctx.clip(to: rect)
                    ctx.draw(cgImg, in: bounds)
                    ctx.restoreGState()
                }
            } else {
                // Fallback when Screen Recording permission is not yet granted:
                // crisp black rails only (no grey fill covering text)
                NSColor.black.setStroke()
                for rect in rects {
                    let path = NSBezierPath(rect: rect.insetBy(dx: 1.0, dy: 1.0))
                    path.lineWidth = 2.0
                    path.stroke()
                }
            }

        case .whiteHighlightBlackText:
            // Pure transparent interior so light-sheet white bg + black text stay 100% crisp,
            // framed by a clean black outline (or inverted on dark sheets if backdrop is provided).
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

    func show(viewportQuartz: CGRect, viewportCocoa: CGRect, selectionCocoa: CGRect, style: HighlightStyle) {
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

        if style == .systemLightBlue {
            captureTask?.cancel()
            overlayView.update(strips: strips, style: style, invertedBackdrop: nil)
            orderFrontRegardless()
            return
        }

        // For Black Highlight / White Text (and dark-sheet White Highlight / Black Text),
        // render immediately with crisp rails and asynchronously composite true CIColorInvert backdrop
        // via ScreenCaptureKit when Screen Recording permission is granted.
        if !CGPreflightScreenCaptureAccess() {
            captureTask?.cancel()
            overlayView.update(strips: strips, style: style, invertedBackdrop: nil)
            orderFrontRegardless()
            return
        }

        latestRequestID &+= 1
        let requestID = latestRequestID
        let myWindowID = CGWindowID(self.windowNumber)
        let scale = self.backingScaleFactor
        let context = self.ciContext

        captureTask?.cancel()
        captureTask = Task { [weak self] in
            let inverted = await Self.captureInvertedViewport(
                viewportQuartz: viewportQuartz,
                scale: scale,
                excludingWindowID: myWindowID,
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

    private nonisolated static func captureInvertedViewport(
        viewportQuartz: CGRect,
        scale: CGFloat,
        excludingWindowID: CGWindowID,
        style: HighlightStyle,
        ciContext: CIContext
    ) async -> CGImage? {
        do {
            let shareable = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let center = CGPoint(x: viewportQuartz.midX, y: viewportQuartz.midY)
            guard let display = shareable.displays.first(where: { $0.frame.contains(center) }) ?? shareable.displays.first else {
                return nil
            }
            let excluded = shareable.windows.filter { $0.windowID == excludingWindowID }
            let filter = SCContentFilter(display: display, excludingWindows: excluded)

            let config = SCStreamConfiguration()
            // Source rect relative to the chosen display's origin
            let relRect = CGRect(
                x: max(0, viewportQuartz.origin.x - display.frame.origin.x),
                y: max(0, viewportQuartz.origin.y - display.frame.origin.y),
                width: min(viewportQuartz.width, display.frame.width),
                height: min(viewportQuartz.height, display.frame.height)
            )
            guard relRect.width > 10, relRect.height > 10 else { return nil }
            config.sourceRect = relRect
            config.width = max(1, Int((relRect.width * scale).rounded()))
            config.height = max(1, Int((relRect.height * scale).rounded()))
            config.showsCursor = false
            config.capturesAudio = false

            let rawImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            let ciInput = CIImage(cgImage: rawImage)

            // For White Highlight / Black Text on an already-white sheet, skip inversion (return nil -> crisp black frame on white)
            if style == .whiteHighlightBlackText {
                let isDark = isImageMostlyDark(ciInput, ciContext: ciContext)
                if !isDark {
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
