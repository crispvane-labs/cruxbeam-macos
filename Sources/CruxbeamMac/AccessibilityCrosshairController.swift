import AppKit
import ApplicationServices
import Combine
import CruxbeamCore
import Foundation

@MainActor
final class AccessibilityCrosshairController {
    private let appState: AppState
    private let panel = CrosshairOverlayPanel()
    private var cancellables: Set<AnyCancellable> = []
    private var workspaceObservers: [NSObjectProtocol] = []
    private var eventMonitors: [Any] = []
    private var axObserver: AXObserver?
    private var observedPID: pid_t = 0
    private var refreshScheduled = false
    private var heartbeatTimer: Timer?

    private var activeWindowKey: String = ""
    private var hasUserInteractedInWindow: Bool = false
    private var lastClickQuartz: CGPoint?
    private var lastClickTimestamp: CFAbsoluteTime = 0
    private var lastKnownCellQuartz: CGRect?
    private var lastTrackedPID: pid_t = 0
    private var lastCellSize: CGSize = CGSize(width: 96, height: 22)

    init(appState: AppState) {
        self.appState = appState

        appState.$settings
            .sink { [weak self] _ in
                self?.reconcileFrontmostApp()
            }
            .store(in: &cancellables)

        let nc = NSWorkspace.shared.notificationCenter
        let names: [NSNotification.Name] = [
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didDeactivateApplicationNotification,
            NSWorkspace.didHideApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.didLaunchApplicationNotification
        ]
        for name in names {
            let token = nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.resetTransientSelection()
                    self?.reconcileFrontmostApp()
                }
            }
            workspaceObservers.append(token)
        }

        heartbeatTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.heartbeatTick()
            }
        }

        reconcileFrontmostApp()
    }

    func stop() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
        detachAXObserver()
        detachEventMonitors()
        for token in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(token)
        }
        workspaceObservers.removeAll()
        panel.hideOverlay()
    }

    private func resetTransientSelection() {
        lastKnownCellQuartz = nil
        lastClickQuartz = nil
        hasUserInteractedInWindow = false
        activeWindowKey = ""
        panel.hideOverlay()
    }

    private func heartbeatTick() {
        let axTrusted = AXIsProcessTrusted()
        let scTrusted = CGPreflightScreenCaptureAccess()
        if appState.accessibilityTrusted != axTrusted {
            appState.accessibilityTrusted = axTrusted
        }
        if appState.screenCaptureTrusted != scTrusted {
            appState.screenCaptureTrusted = scTrusted
        }

        guard appState.settings.enabled,
              let front = NSWorkspace.shared.frontmostApplication,
              appState.settings.isTracking(bundleIdentifier: front.bundleIdentifier),
              axTrusted else {
            return
        }

        if observedPID != front.processIdentifier || eventMonitors.isEmpty {
            reconcileFrontmostApp()
        }
    }

    private func reconcileFrontmostApp() {
        let trusted = AXIsProcessTrusted()
        appState.accessibilityTrusted = trusted
        appState.screenCaptureTrusted = CGPreflightScreenCaptureAccess()

        guard appState.settings.enabled else {
            detachAXObserver()
            detachEventMonitors()
            panel.hideOverlay()
            return
        }

        guard let front = NSWorkspace.shared.frontmostApplication,
              appState.settings.isTracking(bundleIdentifier: front.bundleIdentifier) else {
            detachAXObserver()
            detachEventMonitors()
            panel.hideOverlay()
            return
        }

        guard trusted else {
            detachAXObserver()
            detachEventMonitors()
            panel.hideOverlay()
            appState.statusMessage = "Accessibility permission required for \(front.localizedName ?? "spreadsheet app")."
            return
        }

        let appElement = AXUIElementCreateApplication(front.processIdentifier)
        AXUIElementSetAttributeValue(appElement, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)

        attachAXObserver(for: front.processIdentifier)
        attachEventMonitors()
        // Do not auto-draw on fresh switch or blank window until user interacts with a cell
        if hasUserInteractedInWindow {
            scheduleRefresh()
        }
    }

    private func attachAXObserver(for pid: pid_t) {
        guard pid != observedPID else { return }
        detachAXObserver()

        var observerRef: AXObserver?
        let callback: AXObserverCallback = { _, _, notification, refcon in
            guard let refcon else { return }
            let notifName = notification as String
            let controller = Unmanaged<AccessibilityCrosshairController>.fromOpaque(refcon).takeUnretainedValue()
            Task { @MainActor in
                if notifName == (kAXFocusedWindowChangedNotification as String)
                    || notifName == (kAXMainWindowChangedNotification as String)
                    || notifName == (kAXWindowCreatedNotification as String) {
                    controller.resetTransientSelection()
                }
                controller.scheduleRefresh()
            }
        }

        guard AXObserverCreate(pid, callback, &observerRef) == .success, let observer = observerRef else {
            return
        }

        let appElement = AXUIElementCreateApplication(pid)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let notifications: [CFString] = [
            kAXFocusedUIElementChangedNotification as CFString,
            kAXSelectedCellsChangedNotification as CFString,
            kAXSelectedRowsChangedNotification as CFString,
            kAXFocusedWindowChangedNotification as CFString,
            kAXMainWindowChangedNotification as CFString,
            kAXWindowCreatedNotification as CFString,
            kAXWindowMovedNotification as CFString,
            kAXWindowResizedNotification as CFString
        ]
        for notif in notifications {
            AXObserverAddNotification(observer, appElement, notif, refcon)
        }

        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        self.axObserver = observer
        self.observedPID = pid
    }

    private func detachAXObserver() {
        if let observer = axObserver {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
            axObserver = nil
        }
        observedPID = 0
    }

    private func attachEventMonitors() {
        guard eventMonitors.isEmpty else { return }
        let masks: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp, .keyDown, .keyUp, .scrollWheel]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: masks, handler: { [weak self] event in
            let mouseCocoa = NSEvent.mouseLocation
            let eventType = event.type
            let keyCode = event.keyCode
            let shiftPressed = event.modifierFlags.contains(.shift)
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard let primaryHeight = NSScreen.screens.first?.frame.height,
                      let front = NSWorkspace.shared.frontmostApplication,
                      self.appState.settings.isTracking(bundleIdentifier: front.bundleIdentifier) else {
                    return
                }

                if eventType == .leftMouseDown || eventType == .leftMouseUp {
                    self.hasUserInteractedInWindow = true
                    self.lastKnownCellQuartz = nil
                    self.lastClickQuartz = CoordinateConverter.cocoaPointToQuartz(
                        mouseCocoa,
                        primaryScreenHeight: primaryHeight
                    )
                    self.lastClickTimestamp = CFAbsoluteTimeGetCurrent()
                    self.lastTrackedPID = front.processIdentifier
                    if eventType == .leftMouseUp {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
                            self?.scheduleRefresh()
                        }
                    }
                } else if eventType == .keyDown, self.hasUserInteractedInWindow, self.lastTrackedPID == front.processIdentifier {
                    let dx: CGFloat
                    let dy: CGFloat
                    switch keyCode {
                    case 123: dx = -self.lastCellSize.width; dy = 0
                    case 124: dx = self.lastCellSize.width; dy = 0
                    case 125: dx = 0; dy = self.lastCellSize.height
                    case 126: dx = 0; dy = -self.lastCellSize.height
                    case 48:  dx = shiftPressed ? -self.lastCellSize.width : self.lastCellSize.width; dy = 0
                    case 36, 76: dx = 0; dy = shiftPressed ? -self.lastCellSize.height : self.lastCellSize.height
                    default: dx = 0; dy = 0
                    }
                    if dx != 0 || dy != 0 {
                        if let cell = self.lastKnownCellQuartz {
                            self.lastKnownCellQuartz = cell.offsetBy(dx: dx, dy: dy)
                        }
                        if let pt = self.lastClickQuartz {
                            self.lastClickQuartz = CGPoint(x: pt.x + dx, y: pt.y + dy)
                        }
                    }
                }
                self.scheduleRefresh()
            }
        }) {
            eventMonitors.append(monitor)
        }
    }

    private func detachEventMonitors() {
        for monitor in eventMonitors {
            NSEvent.removeMonitor(monitor)
        }
        eventMonitors.removeAll()
    }

    private func scheduleRefresh() {
        guard !refreshScheduled else { return }
        refreshScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.016) { [weak self] in
            guard let self else { return }
            self.refreshScheduled = false
            self.refreshNow()
        }
    }

    private func refreshNow() {
        guard appState.settings.enabled,
              let front = NSWorkspace.shared.frontmostApplication,
              appState.settings.isTracking(bundleIdentifier: front.bundleIdentifier),
              AXIsProcessTrusted(),
              let primaryHeight = NSScreen.screens.first?.frame.height else {
            panel.hideOverlay()
            return
        }

        let appElement = AXUIElementCreateApplication(front.processIdentifier)
        guard let focusedWindow = copyElementAttribute(appElement, kAXFocusedWindowAttribute as CFString)
            ?? copyElementAttribute(appElement, kAXMainWindowAttribute as CFString),
              let winRect = copyRect(focusedWindow) else {
            panel.hideOverlay()
            return
        }

        // Strict active spreadsheet document window gate (blocks Excel Home/Templates, Numbers Template Chooser, dialogs)
        let winTitle = copyStringAttribute(focusedWindow, kAXTitleAttribute as CFString)
        let winSubrole = copyStringAttribute(focusedWindow, kAXSubroleAttribute as CFString)
        guard SpreadsheetWindowPolicy.isSpreadsheetDocumentWindow(title: winTitle, subrole: winSubrole) else {
            panel.hideOverlay()
            return
        }

        let windowKey = "\(front.processIdentifier):\(winTitle ?? "")"
        if windowKey != activeWindowKey {
            activeWindowKey = windowKey
            hasUserInteractedInWindow = false
            lastKnownCellQuartz = nil
            lastClickQuartz = nil
            panel.hideOverlay()
            return
        }

        // Never draw a crosshair on a brand-new blank spreadsheet until the user clicks a cell
        guard hasUserInteractedInWindow else {
            panel.hideOverlay()
            return
        }

        let focused = copyElementAttribute(appElement, kAXFocusedUIElementAttribute as CFString)
        let focusedRole = focused.flatMap { copyStringAttribute($0, kAXRoleAttribute as CFString) }
        guard SpreadsheetWindowPolicy.isAllowedFocusedRole(focusedRole) else {
            panel.hideOverlay()
            return
        }

        guard let (viewportQuartz, selectionQuartz) = resolveViewportAndSelection(
            appElement: appElement,
            focused: focused,
            focusedWindow: focusedWindow,
            pid: front.processIdentifier,
            bundleID: front.bundleIdentifier ?? ""
        ) else {
            panel.hideOverlay()
            return
        }

        guard CrosshairGeometry.isCellLikeSelection(selectionQuartz, within: viewportQuartz) else {
            panel.hideOverlay()
            return
        }

        lastKnownCellQuartz = selectionQuartz
        lastTrackedPID = front.processIdentifier
        lastCellSize = CGSize(
            width: max(36, min(220, selectionQuartz.width)),
            height: max(16, min(48, selectionQuartz.height))
        )

        let viewportCocoa = CoordinateConverter.quartzToCocoa(rect: viewportQuartz, primaryScreenHeight: primaryHeight)
        let selectionCocoa = CoordinateConverter.quartzToCocoa(rect: selectionQuartz, primaryScreenHeight: primaryHeight)
        panel.show(
            targetPID: front.processIdentifier,
            targetWindowQuartz: winRect,
            viewportQuartz: viewportQuartz,
            viewportCocoa: viewportCocoa,
            selectionCocoa: selectionCocoa,
            style: appState.settings.highlightStyle
        )
    }

    private func resolveViewportAndSelection(
        appElement: AXUIElement,
        focused: AXUIElement?,
        focusedWindow: AXUIElement,
        pid: pid_t,
        bundleID: String
    ) -> (CGRect, CGRect)? {
        guard let viewportRect = findViewport(from: focused, window: focusedWindow, bundleID: bundleID) else {
            return nil
        }

        let clickFresh = (CFAbsoluteTimeGetCurrent() - lastClickTimestamp) < 0.6
        func matchesFreshClick(_ rect: CGRect) -> Bool {
            guard clickFresh, let clickPt = lastClickQuartz else { return true }
            return rect.insetBy(dx: -24, dy: -24).contains(clickPt)
        }

        // Strategy A: True AXSelectedCells only (never generic AXSelectedChildren, which caused 5x3 multi-element blocks)
        if let focused, let cellUnion = findSelectedCellsRect(startingAt: focused, within: viewportRect),
           matchesFreshClick(cellUnion) {
            return (viewportRect, cellUnion)
        }

        // Strategy B: Selected Row ∩ Selected Column intersection (Apple Numbers / AXTable)
        if let focused, let rowColHit = findRowColumnIntersection(startingAt: focused, within: viewportRect),
           matchesFreshClick(rowColHit) {
            return (viewportRect, rowColHit)
        }

        // Strategy C: Focused element itself if cell-sized (e.g., Excel inline cell editor)
        if let focused, let focusedRect = copyRect(focused),
           CrosshairGeometry.isCellLikeSelection(focusedRect, within: viewportRect),
           matchesFreshClick(focusedRect) {
            return (viewportRect, focusedRect)
        }

        // Strategy D: Direct AX hit-test at last click position
        if let clickPt = lastClickQuartz, lastTrackedPID == pid, viewportRect.contains(clickPt) {
            var hitRef: AXUIElement?
            if AXUIElementCopyElementAtPosition(appElement, Float(clickPt.x), Float(clickPt.y), &hitRef) == .success,
               let hit = hitRef {
                if let hitRect = copyRect(hit),
                   CrosshairGeometry.isCellLikeSelection(hitRect, within: viewportRect) {
                    return (viewportRect, hitRect)
                }
                if let parent = copyElementAttribute(hit, kAXParentAttribute as CFString),
                   let parentRect = copyRect(parent),
                   CrosshairGeometry.isCellLikeSelection(parentRect, within: viewportRect) {
                    return (viewportRect, parentRect)
                }
            }
        }

        // Strategy E: Persisted cell box (for Enter/Tab/Arrow steps; cleared on every mouse click)
        if let known = lastKnownCellQuartz, lastTrackedPID == pid {
            let clamped = viewportRect.intersection(known)
            if !clamped.isNull, !clamped.isEmpty,
               CrosshairGeometry.isCellLikeSelection(clamped, within: viewportRect) {
                return (viewportRect, clamped)
            }
        }

        // Strategy F: Click-anchor fallback when app renders grid onto an opaque canvas
        if let clickPt = lastClickQuartz, lastTrackedPID == pid,
           let anchorCell = CrosshairGeometry.clickAnchorCell(
               at: clickPt,
               within: viewportRect,
               cellWidth: lastCellSize.width,
               cellHeight: lastCellSize.height
           ) {
            return (viewportRect, anchorCell)
        }

        return nil
    }

    private func findViewport(from focused: AXUIElement?, window: AXUIElement, bundleID: String) -> CGRect? {
        let preferredRoles: Set<String> = [
            kAXScrollAreaRole as String,
            kAXTableRole as String,
            "AXLayoutArea"
        ]

        if let focused {
            var current: AXUIElement? = focused
            for _ in 0..<14 {
                guard let el = current else { break }
                let role = copyStringAttribute(el, kAXRoleAttribute as CFString) ?? ""
                if preferredRoles.contains(role), let rect = copyRect(el), rect.width > 180, rect.height > 120 {
                    if bundleID.caseInsensitiveCompare("com.microsoft.Excel") == .orderedSame,
                       let winRect = copyRect(window) {
                        let minGridTop = winRect.origin.y + min(195, winRect.height * 0.28)
                        if rect.origin.y < minGridTop && rect.maxY > minGridTop + 80 {
                            let delta = minGridTop - rect.origin.y
                            return CGRect(
                                x: rect.origin.x,
                                y: minGridTop,
                                width: rect.width,
                                height: rect.height - delta
                            )
                        }
                    }
                    return rect
                }
                current = copyElementAttribute(el, kAXParentAttribute as CFString)
            }
        }

        if let winRect = copyRect(window), winRect.width > 200, winRect.height > 200 {
            let topInset: CGFloat = bundleID.caseInsensitiveCompare("com.microsoft.Excel") == .orderedSame
                ? min(195, winRect.height * 0.28)
                : min(140, winRect.height * 0.25)
            return CGRect(
                x: winRect.origin.x,
                y: winRect.origin.y + topInset,
                width: winRect.width,
                height: max(0, winRect.height - topInset)
            )
        }

        return nil
    }

    private func findSelectedCellsRect(startingAt element: AXUIElement, within viewport: CGRect) -> CGRect? {
        var current: AXUIElement? = element
        for _ in 0..<6 {
            guard let el = current else { break }
            if let items = copyElementArrayAttribute(el, kAXSelectedCellsAttribute as CFString), !items.isEmpty {
                let rects = items.compactMap { copyRect($0) }.filter {
                    CrosshairGeometry.isCellLikeSelection($0, within: viewport)
                }
                if let merged = CrosshairGeometry.unionRects(rects),
                   CrosshairGeometry.isCellLikeSelection(merged, within: viewport) {
                    return merged
                }
            }
            current = copyElementAttribute(el, kAXParentAttribute as CFString)
        }
        return nil
    }

    private func findRowColumnIntersection(startingAt element: AXUIElement, within viewport: CGRect) -> CGRect? {
        var current: AXUIElement? = element
        for _ in 0..<6 {
            guard let el = current else { break }
            if let rows = copyElementArrayAttribute(el, kAXSelectedRowsAttribute as CFString),
               let cols = copyElementArrayAttribute(el, kAXSelectedColumnsAttribute as CFString),
               let rowRect = CrosshairGeometry.unionRects(rows.compactMap { copyRect($0) }),
               let colRect = CrosshairGeometry.unionRects(cols.compactMap { copyRect($0) }),
               let cell = CrosshairGeometry.intersectRowAndColumn(row: rowRect, column: colRect),
               CrosshairGeometry.isCellLikeSelection(cell, within: viewport) {
                return cell
            }
            current = copyElementAttribute(el, kAXParentAttribute as CFString)
        }
        return nil
    }

    private func copyElementAttribute(_ element: AXUIElement, _ attr: CFString) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr, &value) == .success, let raw = value else {
            return nil
        }
        guard CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(raw, to: AXUIElement.self)
    }

    private func copyElementArrayAttribute(_ element: AXUIElement, _ attr: CFString) -> [AXUIElement]? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr, &value) == .success,
              let array = value as? [AXUIElement] else {
            return nil
        }
        return array
    }

    private func copyStringAttribute(_ element: AXUIElement, _ attr: CFString) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attr, &value) == .success else {
            return nil
        }
        return value as? String
    }

    private func copyRect(_ element: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posVal = posRef, CFGetTypeID(posVal) == AXValueGetTypeID(),
              let sizeVal = sizeRef, CFGetTypeID(sizeVal) == AXValueGetTypeID() else {
            return nil
        }
        var point = CGPoint.zero
        var size = CGSize.zero
        let axPos = unsafeDowncast(posVal, to: AXValue.self)
        let axSize = unsafeDowncast(sizeVal, to: AXValue.self)
        guard AXValueGetValue(axPos, .cgPoint, &point),
              AXValueGetValue(axSize, .cgSize, &size) else {
            return nil
        }
        return CGRect(origin: point, size: size)
    }
}
