import AppKit
import CruxbeamCore
import Foundation

@MainActor
final class CrosshairOverlayView: NSView {
    private var strips: CrosshairStrips?
    private var highlightStyle: HighlightStyle = .systemLightBlue

    override var isOpaque: Bool { false }

    func update(strips: CrosshairStrips?, style: HighlightStyle) {
        self.strips = strips
        self.highlightStyle = style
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
            NSColor.systemBlue.withAlphaComponent(0.18).setFill()
            for rect in rects {
                rect.fill()
            }

        case .blackHighlightWhiteText:
            // Accessibility-only mode (zero Screen Recording permission):
            // crisp black rails + subtle dark tint keep underlying text 100% readable.
            NSColor.black.withAlphaComponent(0.12).setFill()
            NSColor.black.setStroke()
            for rect in rects {
                rect.fill()
                let path = NSBezierPath(rect: rect.insetBy(dx: 1.0, dy: 1.0))
                path.lineWidth = 2.0
                path.stroke()
            }

        case .whiteHighlightBlackText:
            // Accessibility-only mode: crisp white outer rails + hairline black inner frame
            // for clear visibility on both light and dark spreadsheet themes without hiding text.
            NSColor.white.withAlphaComponent(0.16).setFill()
            for rect in rects {
                rect.fill()
                NSColor.white.setStroke()
                let outer = NSBezierPath(rect: rect.insetBy(dx: 1.0, dy: 1.0))
                outer.lineWidth = 2.0
                outer.stroke()

                NSColor.black.setStroke()
                let inner = NSBezierPath(rect: rect.insetBy(dx: 2.5, dy: 2.5))
                inner.lineWidth = 1.0
                inner.stroke()
            }
        }
    }
}

@MainActor
final class CrosshairOverlayPanel: NSPanel {
    private let overlayView = CrosshairOverlayView()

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
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        contentView = overlayView
    }

    func show(viewportCocoa: CGRect, selectionCocoa: CGRect, style: HighlightStyle) {
        guard viewportCocoa.width > 50, viewportCocoa.height > 50 else {
            hideOverlay()
            return
        }

        // Convert screen-space rects into panel-local coordinates (origin = 0,0)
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

        setFrame(viewportCocoa, display: false)
        overlayView.frame = localViewport
        overlayView.update(strips: strips, style: style)
        if !isVisible {
            orderFrontRegardless()
        }
    }

    func hideOverlay() {
        overlayView.update(strips: nil, style: .systemLightBlue)
        if isVisible {
            orderOut(nil)
        }
    }
}
