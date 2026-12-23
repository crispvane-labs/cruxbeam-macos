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
    // Only block known non-spreadsheet gallery/chooser/dialog titles.
    // Note: empty title ("") and "AXUnknown" subrole are intentionally allowed because
    // custom-toolbar windows in Excel and Numbers can omit top-level kAXTitleAttribute or subrole.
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
        "about microsoft excel",
        "about numbers",
        "welcome to excel",
        "welcome to numbers"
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
    /// (excluding Home/Templates galleries, Template Choosers, dialogs, and sheets).
    public static func isSpreadsheetDocumentWindow(title: String?, subrole: String?) -> Bool {
        if let sub = subrole, !sub.isEmpty, blockedSubroles.contains(sub) {
            return false
        }
        let normalized = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if blockedTitles.contains(normalized) {
            return false
        }
        if normalized.contains("template") || normalized.contains("gallery") || normalized.contains("chooser") {
            return false
        }
        return true
    }

    public static func isAllowedFocusedRole(_ role: String?) -> Bool {
        guard let role, !role.isEmpty else { return true }
        return !blockedFocusedRoles.contains(role)
    }
}

/// Pure, unit-tested state machine governing when a crosshair is allowed to render.
/// Keeps blank new spreadsheets clean until the user clicks a cell, while protecting
/// focus-activating clicks (`< 0.85s` old) from being wiped by async app/window activation notifications.
public struct WindowInteractionState: Equatable, Sendable {
    public private(set) var trackedPID: Int32 = 0
    public private(set) var trackedWindowToken: Int = 0
    public private(set) var hasUserInteracted: Bool = false
    public private(set) var lastClickTime: Double = -1000

    public init() {}

    public mutating func recordUserClick(pid: Int32, windowToken: Int = 0, timestamp: Double) {
        trackedPID = pid
        if windowToken != 0 {
            trackedWindowToken = windowToken
        }
        hasUserInteracted = true
        lastClickTime = timestamp
    }

    public mutating func bindWindowTokenIfUnset(_ windowToken: Int, forPID pid: Int32) {
        guard trackedPID == pid, trackedWindowToken == 0, windowToken != 0 else { return }
        trackedWindowToken = windowToken
    }

    /// Resets interaction state on app switch or new window creation, EXCEPT when a fresh
    /// focus-activating click just occurred within the last 0.85 seconds.
    public mutating func resetForAppOrWindowChange(now: Double) {
        if (now - lastClickTime) < 0.85 {
            return
        }
        trackedPID = 0
        trackedWindowToken = 0
        hasUserInteracted = false
    }

    /// Detects switching to a newly opened blank window within the same app (e.g. Cmd+N)
    /// without wiping edits that merely change the window title ("Untitled" -> "Untitled — Edited").
    public mutating func reconcileWindowToken(_ windowToken: Int, forPID pid: Int32, now: Double) {
        guard windowToken != 0 else { return }
        if trackedPID == pid, trackedWindowToken != 0, trackedWindowToken != windowToken {
            if (now - lastClickTime) < 0.85 {
                trackedWindowToken = windowToken
            } else {
                trackedWindowToken = windowToken
                hasUserInteracted = false
            }
        } else if trackedPID == pid, trackedWindowToken == 0 {
            trackedWindowToken = windowToken
        }
    }

    public func canRender(forPID pid: Int32) -> Bool {
        hasUserInteracted && trackedPID == pid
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
