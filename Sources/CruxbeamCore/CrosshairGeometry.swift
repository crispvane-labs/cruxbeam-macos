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

    /// Guards against drawing a crosshair around an entire window or tiny 1px artifact.
    public static func isCellLikeSelection(_ selection: CGRect, within viewport: CGRect) -> Bool {
        guard viewport.width > 50, viewport.height > 50 else { return false }
        guard selection.width >= 8, selection.height >= 8 else { return false }
        return selection.width <= viewport.width * 0.85 && selection.height <= viewport.height * 0.65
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
}
