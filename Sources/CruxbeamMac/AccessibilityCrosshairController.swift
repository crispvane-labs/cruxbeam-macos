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
    private var mouseMonitor: Any?
    private var keyboardMonitor: Any?
    private var axObserver: AXObserver?
    private var observedPID: pid_t = 0
    private var refreshScheduled = false
    private var heartbeatTimer: Timer?

    private var interactionState = WindowInteractionState()
    private var pendingClickQuartz: CGPoint?
    private var pendingClickTimestamp: CFAbsoluteTime = -1000
    private var lastClickQuartz: CGPoint?
    private var lastClickTimestamp: CFAbsoluteTime = -1000
    private var lastKnownCellQuartz: CGRect?
    private var lastCellSize: CGSize = CGSize(width: 96, height: 22)
    private var lastRenderedStateHash: String = ""
    private var latestCaptureNote: String = "Idle"

    init(appState: AppState) {
        self.appState = appState

        panel.onCaptureHealth = { [weak self] ok, note in
            guard let self else { return }
            self.latestCaptureNote = note
            if ok {
                if !self.appState.screenCaptureTrusted {
                    self.appState.screenCaptureTrusted = true
                }
            } else {
                self.appState.screenCaptureTrusted = false
                self.appState.diagnosticLine = note
            }
        }

        appState.$settings
            .sink { [weak self] _ in
                self?.lastRenderedStateHash = ""
                self?.reconcileFrontmostApp()
            }
            .store(in: &cancellables)

        let nc = NSWorkspace.shared.notificationCenter
        let activateToken = nc.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.lastRenderedStateHash = ""
                self.reconcileFrontmostApp()
            }
        }
        workspaceObservers.append(activateToken)

        let terminateToken = nc.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notif in
            let terminatedPID = (notif.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let pid = terminatedPID {
                    self.interactionState.pruneProcess(pid: pid)
                }
                self.reconcileFrontmostApp()
            }
        }
        workspaceObservers.append(terminateToken)

        // Lightweight 0.20s poll runs active selection sync ONLY when the single foreground app
        // is an eligible spreadsheet app (catches Excel Name Box / Arrow / Enter / Tab & Numbers updates).
        heartbeatTimer = Timer.scheduledTimer(withTimeInterval: 0.20, repeats: true) { [weak self] _ in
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
        appState.activeForegroundBundleID = nil
        panel.hideOverlay()
    }

    /// Strictly resolves the ONE foreground active spreadsheet app (or `nil` if any other app is foreground).
    private func singleForegroundSpreadsheetApp() -> NSRunningApplication? {
        guard appState.settings.enabled,
              let front = NSWorkspace.shared.frontmostApplication,
              front.isActive,
              front.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              appState.settings.isTracking(bundleIdentifier: front.bundleIdentifier) else {
            return nil
        }
        return front
    }

    private func heartbeatTick() {
        let axTrusted = AXIsProcessTrusted()
        let scPreflight = CGPreflightScreenCaptureAccess()
        if appState.accessibilityTrusted != axTrusted {
            appState.accessibilityTrusted = axTrusted
        }
        if scPreflight && !appState.screenCaptureTrusted && latestCaptureNote == "Idle" {
            appState.screenCaptureTrusted = true
        }

        if appState.settings.enabled && axTrusted {
            attachEventMonitors()
        } else {
            detachEventMonitors()
        }

        guard axTrusted, let front = singleForegroundSpreadsheetApp() else {
            if appState.activeForegroundBundleID != nil {
                appState.activeForegroundBundleID = nil
            }
            if panel.isVisible || observedPID != 0 {
                detachAXObserver()
                panel.hideOverlay()
            }
            return
        }

        if appState.activeForegroundBundleID != front.bundleIdentifier {
            appState.activeForegroundBundleID = front.bundleIdentifier
        }

        if observedPID != front.processIdentifier {
            reconcileFrontmostApp()
        } else {
            scheduleRefresh()
        }
    }

    private func reconcileFrontmostApp() {
        let trusted = AXIsProcessTrusted()
        appState.accessibilityTrusted = trusted

        guard appState.settings.enabled else {
            appState.activeForegroundBundleID = nil
            detachAXObserver()
            detachEventMonitors()
            panel.hideOverlay()
            appState.diagnosticLine = "Paused — enable Crosshair to resume."
            return
        }

        guard trusted else {
            appState.activeForegroundBundleID = nil
            detachAXObserver()
            detachEventMonitors()
            panel.hideOverlay()
            appState.diagnosticLine = "Action required: Grant Accessibility permission in System Settings."
            return
        }

        attachEventMonitors()

        let now = CFAbsoluteTimeGetCurrent()
        guard let front = singleForegroundSpreadsheetApp() else {
            appState.activeForegroundBundleID = nil
            interactionState.activateForegroundApp(pid: nil, now: now)
            detachAXObserver()
            panel.hideOverlay()
            return
        }

        appState.activeForegroundBundleID = front.bundleIdentifier
        interactionState.activateForegroundApp(pid: front.processIdentifier, now: now)

        let appElement = AXUIElementCreateApplication(front.processIdentifier)
        AXUIElementSetAttributeValue(appElement, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)

        attachAXObserver(for: front.processIdentifier)

        if let pendingPt = pendingClickQuartz, (now - pendingClickTimestamp) < 0.85 {
            interactionState.recordUserClick(pid: front.processIdentifier, timestamp: pendingClickTimestamp)
            lastClickQuartz = pendingPt
            lastClickTimestamp = pendingClickTimestamp
            pendingClickQuartz = nil
        }

        scheduleRefresh()
    }

    private func attachAXObserver(for pid: pid_t) {
        guard pid != observedPID else { return }
        detachAXObserver()

        var observerRef: AXObserver?
        let callback: AXObserverCallback = { _, _, _, refcon in
            guard let refcon else { return }
            let controller = Unmanaged<AccessibilityCrosshairController>.fromOpaque(refcon).takeUnretainedValue()
            Task { @MainActor in
                controller.lastRenderedStateHash = ""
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
            kAXSelectedChildrenChangedNotification as CFString,
            kAXSelectedRowsChangedNotification as CFString,
            kAXValueChangedNotification as CFString,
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

    /// Registers TWO independent monitors:
    /// 1) Mouse-only monitor (`.leftMouseDown`, `.leftMouseUp`, `.scrollWheel`) — zero Input Monitoring TCC needed!
    /// 2) Separate optional keyboard monitor (`.keyDown`, `.keyUp`) — never blocks mouse clicks if ListenEvent is absent.
    private func attachEventMonitors() {
        if mouseMonitor == nil {
            let mouseMasks: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp, .scrollWheel]
            mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: mouseMasks) { [weak self] event in
                let mouseCocoa = NSEvent.mouseLocation
                let eventType = event.type
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    guard let primaryHeight = NSScreen.screens.first?.frame.height else { return }
                    let now = CFAbsoluteTimeGetCurrent()

                    if eventType == .leftMouseDown || eventType == .leftMouseUp {
                        let clickQuartz = CoordinateConverter.cocoaPointToQuartz(
                            mouseCocoa,
                            primaryScreenHeight: primaryHeight
                        )
                        self.pendingClickQuartz = clickQuartz
                        self.pendingClickTimestamp = now

                        if let front = self.singleForegroundSpreadsheetApp() {
                            self.interactionState.recordUserClick(pid: front.processIdentifier, timestamp: now)
                            self.lastKnownCellQuartz = nil
                            self.lastClickQuartz = clickQuartz
                            self.lastClickTimestamp = now
                            self.pendingClickQuartz = nil
                        }

                        self.lastRenderedStateHash = ""
                        self.scheduleRefresh()

                        if eventType == .leftMouseUp {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                                self?.lastRenderedStateHash = ""
                                self?.reconcileFrontmostApp()
                            }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { [weak self] in
                                self?.lastRenderedStateHash = ""
                                self?.scheduleRefresh()
                            }
                        }
                    } else if eventType == .scrollWheel {
                        self.lastRenderedStateHash = ""
                        self.scheduleRefresh()
                    }
                }
            }
        }

        if keyboardMonitor == nil {
            let keyMasks: NSEvent.EventTypeMask = [.keyDown, .keyUp]
            keyboardMonitor = NSEvent.addGlobalMonitorForEvents(matching: keyMasks) { [weak self] event in
                let eventType = event.type
                let keyCode = event.keyCode
                let shiftPressed = event.modifierFlags.contains(.shift)
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if eventType == .keyDown,
                       let front = self.singleForegroundSpreadsheetApp(),
                       self.interactionState.canRender(forPID: front.processIdentifier) {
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
                    self.lastRenderedStateHash = ""
                    self.scheduleRefresh()
                }
            }
        }
    }

    private func detachEventMonitors() {
        if let mouseMonitor {
            NSEvent.removeMonitor(mouseMonitor)
            self.mouseMonitor = nil
        }
        if let keyboardMonitor {
            NSEvent.removeMonitor(keyboardMonitor)
            self.keyboardMonitor = nil
        }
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
        guard AXIsProcessTrusted(),
              let primaryHeight = NSScreen.screens.first?.frame.height,
              let front = singleForegroundSpreadsheetApp() else {
            panel.hideOverlay()
            return
        }

        let pid = front.processIdentifier
        let bundleID = front.bundleIdentifier ?? ""
        let appName = front.localizedName ?? "Spreadsheet"
        let appElement = AXUIElementCreateApplication(pid)

        // Strictly target ONLY the single active focused window (never background workbooks)
        guard let focusedWindow = copyElementAttribute(appElement, kAXFocusedWindowAttribute as CFString)
            ?? copyElementAttribute(appElement, kAXMainWindowAttribute as CFString),
              let winRect = copyRect(focusedWindow) else {
            panel.hideOverlay()
            appState.diagnosticLine = "\(appName): No active foreground spreadsheet window."
            return
        }

        let winTitle = copyStringAttribute(focusedWindow, kAXTitleAttribute as CFString)
        let winSubrole = copyStringAttribute(focusedWindow, kAXSubroleAttribute as CFString)
        guard SpreadsheetWindowPolicy.isSpreadsheetDocumentWindow(title: winTitle, subrole: winSubrole) else {
            panel.hideOverlay()
            appState.diagnosticLine = "\(appName): Suppressed on non-sheet window (\(winTitle ?? winSubrole ?? "dialog"))."
            return
        }

        // Verify focusedWindow matches the single frontmost on-screen layer-0 window of `pid`
        guard let frontmostWinID = frontmostLayerZeroWindowID(forPID: pid, matchingRect: winRect) else {
            panel.hideOverlay()
            appState.diagnosticLine = "\(appName): Waiting for single active foreground document window."
            return
        }

        let windowToken = frontmostWinID != 0 ? Int(frontmostWinID) : Int(bitPattern: CFHash(focusedWindow))
        let focused = copyElementAttribute(appElement, kAXFocusedUIElementAttribute as CFString)
        let focusedRole = focused.flatMap { copyStringAttribute($0, kAXRoleAttribute as CFString) }
        guard SpreadsheetWindowPolicy.isAllowedFocusedRole(focusedRole) else {
            panel.hideOverlay()
            appState.diagnosticLine = "\(appName): Paused while toolbar/control (\(focusedRole ?? "UI")) is focused."
            return
        }

        let isExcel = SpreadsheetAppCatalog.isMicrosoftExcel(bundleIdentifier: bundleID)
        let isNumbers = SpreadsheetAppCatalog.isAppleNumbers(bundleIdentifier: bundleID)

        // Structural verification + live selection snapshot
        let excelContext = isExcel ? inspectExcelWindow(focusedWindow: focusedWindow, focused: focused) : nil
        if isExcel && excelContext == nil {
            panel.hideOverlay()
            appState.diagnosticLine = "\(appName): Suppressed (no active worksheet grid in window)."
            return
        }

        let numbersContext = isNumbers ? inspectNumbersWindow(focusedWindow: focusedWindow, focused: focused) : nil
        if isNumbers && numbersContext == nil {
            panel.hideOverlay()
            appState.diagnosticLine = "\(appName): Suppressed (no active spreadsheet table in window)."
            return
        }

        let selectionSignature: String = {
            if let excelContext {
                return "excel:\(excelContext.nameBoxRef ?? "A1")"
            }
            if let numbersContext {
                if let cell = numbersContext.selectedCellRect {
                    return "numbers:\(Int(cell.origin.x)),\(Int(cell.origin.y)),\(Int(cell.width)),\(Int(cell.height))"
                }
                return "none"
            }
            if let focused, let r = copyRect(focused), r.width < winRect.width * 0.8 {
                return "ax:\(Int(r.origin.x)),\(Int(r.origin.y)),\(Int(r.width)),\(Int(r.height))"
            }
            return "none"
        }()

        let now = CFAbsoluteTimeGetCurrent()
        let allowedToRender = interactionState.observeSelectionSnapshot(
            signature: selectionSignature,
            forPID: pid,
            windowToken: windowToken,
            now: now
        )

        guard allowedToRender, interactionState.canRender(forPID: pid, windowToken: windowToken) else {
            panel.hideOverlay()
            appState.diagnosticLine = "\(appName) (\(winTitle ?? "Sheet")): Ready — select a cell to highlight."
            return
        }

        // Resolve viewport & selection for the single foreground spreadsheet
        let resolved: (viewportQuartz: CGRect, selectionQuartz: CGRect, label: String, excelRef: String?)? = {
            if let excelContext {
                let container = excelContext.sheetContainerQuartz
                let fallbackSel = resolveExcelFallbackSelection(
                    appElement: appElement,
                    focused: focused,
                    container: container
                )
                return (container, fallbackSel, "Excel(\(excelContext.nameBoxRef ?? "Grid"))", excelContext.nameBoxRef)
            }

            if let numbersContext {
                guard let sel = numbersContext.selectedCellRect
                    ?? resolveGenericFallbackSelection(appElement: appElement, focused: focused, viewport: numbersContext.tableViewportQuartz) else {
                    return nil
                }
                return (numbersContext.tableViewportQuartz, sel, "NumbersTable", nil)
            }

            guard let (vp, sel, lbl) = resolveGenericSpreadsheetSelection(
                appElement: appElement,
                focused: focused,
                focusedWindow: focusedWindow
            ) else {
                return nil
            }
            return (vp, sel, lbl, nil)
        }()

        guard let target = resolved,
              CrosshairGeometry.isCellLikeSelection(target.selectionQuartz, within: target.viewportQuartz) else {
            panel.hideOverlay()
            appState.diagnosticLine = "\(appName): Select a cell inside the active spreadsheet grid."
            return
        }

        lastKnownCellQuartz = target.selectionQuartz
        lastCellSize = CGSize(
            width: max(36, min(220, target.selectionQuartz.width)),
            height: max(16, min(48, target.selectionQuartz.height))
        )

        let stateHash = "\(pid)|\(windowToken)|\(appState.settings.highlightStyle.rawValue)|\(selectionSignature)|\(Int(target.viewportQuartz.origin.x)),\(Int(target.viewportQuartz.origin.y)),\(Int(target.viewportQuartz.width)),\(Int(target.viewportQuartz.height))|\(Int(target.selectionQuartz.origin.x)),\(Int(target.selectionQuartz.origin.y)),\(Int(target.selectionQuartz.width)),\(Int(target.selectionQuartz.height))"
        if stateHash == lastRenderedStateHash && panel.isVisible {
            return
        }
        lastRenderedStateHash = stateHash

        appState.diagnosticLine = "Active: \(appName) • \(target.label) • \(latestCaptureNote)"

        let viewportCocoa = CoordinateConverter.quartzToCocoa(rect: target.viewportQuartz, primaryScreenHeight: primaryHeight)
        let selectionCocoa = CoordinateConverter.quartzToCocoa(rect: target.selectionQuartz, primaryScreenHeight: primaryHeight)
        panel.show(
            targetPID: pid,
            targetWindowID: frontmostWinID,
            targetWindowQuartz: winRect,
            viewportQuartz: target.viewportQuartz,
            viewportCocoa: viewportCocoa,
            selectionCocoa: selectionCocoa,
            style: appState.settings.highlightStyle,
            isExcelMode: isExcel,
            excelCellRef: target.excelRef
        )
    }

    /// Confirms `matchingRect` belongs to the single frontmost on-screen layer-0 window of `pid`.
    private func frontmostLayerZeroWindowID(forPID pid: pid_t, matchingRect: CGRect) -> CGWindowID? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return 0
        }
        for info in list {
            guard let ownerPID = info[kCGWindowOwnerPID as String] as? Int32, ownerPID == pid else {
                continue
            }
            let layer = info[kCGWindowLayer as String] as? Int ?? -1
            guard layer == 0,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let cgRect = CGRect(dictionaryRepresentation: boundsDict),
                  cgRect.width > 180, cgRect.height > 120 else {
                continue
            }
            // The FIRST layer-0 window of `pid` in CGWindowList is the frontmost document window of `pid`.
            let delta = abs(cgRect.origin.x - matchingRect.origin.x)
                + abs(cgRect.origin.y - matchingRect.origin.y)
                + abs(cgRect.width - matchingRect.width)
                + abs(cgRect.height - matchingRect.height)
            if delta <= 40 {
                let wid = info[kCGWindowNumber as String] as? UInt32 ?? 0
                return CGWindowID(wid)
            }
            return nil
        }
        return nil
    }

    // MARK: - Microsoft Excel Inspector (`Content Area` + `Name Box` + Sheet-Tab Exclusion)

    private struct ExcelWindowContext {
        let sheetContainerQuartz: CGRect
        let nameBoxRef: String?
    }

    private func inspectExcelWindow(focusedWindow: AXUIElement, focused: AXUIElement?) -> ExcelWindowContext? {
        var nameBoxVal: String?
        if let topChildren = copyElementArrayAttribute(focusedWindow, kAXChildrenAttribute as CFString) {
            for child in topChildren {
                let role = copyStringAttribute(child, kAXRoleAttribute as CFString) ?? ""
                if role == (kAXComboBoxRole as String) {
                    let desc = (copyStringAttribute(child, kAXDescriptionAttribute as CFString) ?? "").lowercased()
                    if desc == "name box" {
                        nameBoxVal = copyStringAttribute(child, kAXValueAttribute as CFString)?
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        break
                    }
                }
            }
        }

        let contentArea = findExcelContentArea(focused: focused, window: focusedWindow)
        guard let layoutEl = contentArea, let layoutRect = copyRect(layoutEl),
              layoutRect.width > 180, layoutRect.height > 100 else {
            return nil
        }

        // Trim bottom Sheet-Tab bar buttons (`Sheet1`, `Insert sheet`, etc. at y ≈ 744)
        var bottomLimit = layoutRect.maxY
        if let children = copyElementArrayAttribute(layoutEl, kAXChildrenAttribute as CFString) {
            for child in children {
                let role = copyStringAttribute(child, kAXRoleAttribute as CFString) ?? ""
                if role == (kAXButtonRole as String), let btnRect = copyRect(child),
                   btnRect.minY > layoutRect.minY + 80, btnRect.height <= 42 {
                    bottomLimit = min(bottomLimit, btnRect.minY)
                }
            }
        }

        let cleanHeight = max(80, bottomLimit - layoutRect.minY)
        let container = CGRect(
            x: layoutRect.minX,
            y: layoutRect.minY,
            width: layoutRect.width,
            height: cleanHeight
        )
        return ExcelWindowContext(sheetContainerQuartz: container, nameBoxRef: nameBoxVal)
    }

    private func findExcelContentArea(focused: AXUIElement?, window: AXUIElement) -> AXUIElement? {
        if let focused {
            var cur: AXUIElement? = focused
            for _ in 0..<8 {
                guard let el = cur else { break }
                if (copyStringAttribute(el, kAXRoleAttribute as CFString) == "AXLayoutArea") {
                    return el
                }
                cur = copyElementAttribute(el, kAXParentAttribute as CFString)
            }
        }
        return findDescendant(from: window, maxDepth: 4) { el in
            copyStringAttribute(el, kAXRoleAttribute as CFString) == "AXLayoutArea"
        }
    }

    private func resolveExcelFallbackSelection(
        appElement: AXUIElement,
        focused: AXUIElement?,
        container: CGRect
    ) -> CGRect {
        if let focused, let r = copyRect(focused),
           CrosshairGeometry.isCellLikeSelection(r, within: container) {
            return r
        }
        if let clickPt = lastClickQuartz,
           let anchor = CrosshairGeometry.clickAnchorCell(
               at: clickPt,
               within: container,
               cellWidth: lastCellSize.width,
               cellHeight: lastCellSize.height
           ) {
            return anchor
        }
        if let known = lastKnownCellQuartz {
            let clamped = container.intersection(known)
            if !clamped.isNull, !clamped.isEmpty,
               CrosshairGeometry.isCellLikeSelection(clamped, within: container) {
                return clamped
            }
        }
        // Safe centered default cell box inside data grid while async ExcelGridDetector snaps to exact header bars
        return CGRect(
            x: container.minX + 36,
            y: container.minY + 26,
            width: min(72, container.width * 0.25),
            height: min(20, container.height * 0.15)
        )
    }

    // MARK: - Apple Numbers Inspector (Downward `AXScrollArea` -> `AXLayoutArea` -> `AXTable`)

    private struct NumbersWindowContext {
        let tableViewportQuartz: CGRect
        let selectedCellRect: CGRect?
    }

    private func inspectNumbersWindow(focusedWindow: AXUIElement, focused: AXUIElement?) -> NumbersWindowContext? {
        // 1. Locate the canvas AXScrollArea (either focused or descendant of window, excluding right-hand Formatter)
        let scrollAreaEl: AXUIElement? = {
            if let focused {
                var cur: AXUIElement? = focused
                for _ in 0..<8 {
                    guard let el = cur else { break }
                    if copyStringAttribute(el, kAXRoleAttribute as CFString) == (kAXScrollAreaRole as String) {
                        let title = (copyStringAttribute(el, kAXTitleAttribute as CFString) ?? "").lowercased()
                        if !title.contains("formatter") {
                            return el
                        }
                    }
                    cur = copyElementAttribute(el, kAXParentAttribute as CFString)
                }
            }
            return findDescendant(from: focusedWindow, maxDepth: 4) { el in
                guard copyStringAttribute(el, kAXRoleAttribute as CFString) == (kAXScrollAreaRole as String),
                      let r = copyRect(el), r.width > 240, r.height > 180 else {
                    return false
                }
                let title = (copyStringAttribute(el, kAXTitleAttribute as CFString) ?? "").lowercased()
                return !title.contains("formatter")
            }
        }()

        guard let scrollEl = scrollAreaEl, var scrollRect = copyRect(scrollEl) else {
            return nil
        }

        // Subtract visible horizontal/vertical scrollbars inside Numbers' AXScrollArea
        if let scrollChildren = copyElementArrayAttribute(scrollEl, kAXChildrenAttribute as CFString) {
            for child in scrollChildren where copyStringAttribute(child, kAXRoleAttribute as CFString) == (kAXScrollBarRole as String) {
                if let sbRect = copyRect(child) {
                    if sbRect.width > sbRect.height && sbRect.height <= 26 && sbRect.maxY >= scrollRect.maxY - 4 {
                        scrollRect.size.height = max(60, sbRect.minY - scrollRect.minY)
                    } else if sbRect.height > sbRect.width && sbRect.width <= 26 && sbRect.maxX >= scrollRect.maxX - 4 {
                        scrollRect.size.width = max(80, sbRect.minX - scrollRect.minX)
                    }
                }
            }
        }

        // 2. Find active AXTable inside scrollEl (checking upward from `focused` first, then downward via SelectedChildren / Children)
        var candidateTables: [AXUIElement] = []
        if let focused {
            var cur: AXUIElement? = focused
            for _ in 0..<6 {
                guard let el = cur else { break }
                if copyStringAttribute(el, kAXRoleAttribute as CFString) == (kAXTableRole as String) {
                    candidateTables.append(el)
                }
                cur = copyElementAttribute(el, kAXParentAttribute as CFString)
            }
        }
        collectTablesDownward(from: scrollEl, depth: 0, maxDepth: 3, into: &candidateTables)

        guard !candidateTables.isEmpty else {
            return nil
        }

        // Prefer the AXTable that currently has AXSelectedCells or AXSelectedRows∩AXSelectedColumns
        for table in candidateTables {
            let tableViewport: CGRect = {
                if let tr = copyRect(table) {
                    let clipped = scrollRect.intersection(tr)
                    if !clipped.isNull, !clipped.isEmpty, clipped.width > 80, clipped.height > 50 {
                        return clipped
                    }
                }
                return scrollRect
            }()

            if let items = copyElementArrayAttribute(table, kAXSelectedCellsAttribute as CFString), !items.isEmpty {
                let rects = items.compactMap { copyRect($0) }.filter {
                    CrosshairGeometry.isCellLikeSelection($0, within: tableViewport)
                }
                if let merged = CrosshairGeometry.unionRects(rects),
                   CrosshairGeometry.isCellLikeSelection(merged, within: tableViewport) {
                    return NumbersWindowContext(tableViewportQuartz: tableViewport, selectedCellRect: merged)
                }
            }

            if let rows = copyElementArrayAttribute(table, kAXSelectedRowsAttribute as CFString),
               let cols = copyElementArrayAttribute(table, kAXSelectedColumnsAttribute as CFString),
               let rowRect = CrosshairGeometry.unionRects(rows.compactMap { copyRect($0) }),
               let colRect = CrosshairGeometry.unionRects(cols.compactMap { copyRect($0) }),
               let hit = CrosshairGeometry.intersectRowAndColumn(row: rowRect, column: colRect),
               CrosshairGeometry.isCellLikeSelection(hit, within: tableViewport) {
                return NumbersWindowContext(tableViewportQuartz: tableViewport, selectedCellRect: hit)
            }
        }

        // Sheet has a valid AXTable, though no active cell is currently selected inside it
        let fallbackViewport: CGRect = {
            if let firstTableRect = copyRect(candidateTables[0]) {
                let clipped = scrollRect.intersection(firstTableRect)
                if !clipped.isNull, !clipped.isEmpty, clipped.width > 80, clipped.height > 50 {
                    return clipped
                }
            }
            return scrollRect
        }()
        return NumbersWindowContext(tableViewportQuartz: fallbackViewport, selectedCellRect: nil)
    }

    private func collectTablesDownward(
        from element: AXUIElement,
        depth: Int,
        maxDepth: Int,
        into tables: inout [AXUIElement]
    ) {
        if copyStringAttribute(element, kAXRoleAttribute as CFString) == (kAXTableRole as String) {
            tables.append(element)
            return
        }
        guard depth < maxDepth else { return }
        if let selected = copyElementArrayAttribute(element, kAXSelectedChildrenAttribute as CFString) {
            for child in selected {
                collectTablesDownward(from: child, depth: depth + 1, maxDepth: maxDepth, into: &tables)
            }
        }
        if let children = copyElementArrayAttribute(element, kAXChildrenAttribute as CFString) {
            for child in children.prefix(24) {
                let role = copyStringAttribute(child, kAXRoleAttribute as CFString) ?? ""
                if role == (kAXTableRole as String) || role == "AXLayoutArea" || role == (kAXGroupRole as String) || role == (kAXScrollAreaRole as String) {
                    collectTablesDownward(from: child, depth: depth + 1, maxDepth: maxDepth, into: &tables)
                }
            }
        }
    }

    // MARK: - Generic Spreadsheet Resolver (LibreOffice Calc / ONLYOFFICE / Tablecruncher / etc.)

    private func resolveGenericSpreadsheetSelection(
        appElement: AXUIElement,
        focused: AXUIElement?,
        focusedWindow: AXUIElement
    ) -> (CGRect, CGRect, String)? {
        guard let viewport = findGenericViewport(focused: focused, window: focusedWindow) else {
            return nil
        }
        if let focused {
            var cur: AXUIElement? = focused
            for _ in 0..<6 {
                guard let el = cur else { break }
                if let cells = copyElementArrayAttribute(el, kAXSelectedCellsAttribute as CFString),
                   let merged = CrosshairGeometry.unionRects(cells.compactMap { copyRect($0) }),
                   CrosshairGeometry.isCellLikeSelection(merged, within: viewport) {
                    return (viewport, merged, "AXSelectedCells")
                }
                cur = copyElementAttribute(el, kAXParentAttribute as CFString)
            }
        }
        if let sel = resolveGenericFallbackSelection(appElement: appElement, focused: focused, viewport: viewport) {
            return (viewport, sel, "SpreadsheetGrid")
        }
        return nil
    }

    private func findGenericViewport(focused: AXUIElement?, window: AXUIElement) -> CGRect? {
        let roles: Set<String> = [kAXTableRole as String, kAXScrollAreaRole as String, "AXLayoutArea"]
        if let focused {
            var cur: AXUIElement? = focused
            for _ in 0..<10 {
                guard let el = cur else { break }
                let role = copyStringAttribute(el, kAXRoleAttribute as CFString) ?? ""
                if roles.contains(role), let r = copyRect(el), r.width > 180, r.height > 120 {
                    return r
                }
                cur = copyElementAttribute(el, kAXParentAttribute as CFString)
            }
        }
        if let table = findDescendant(from: window, maxDepth: 4, where: {
            let role = copyStringAttribute($0, kAXRoleAttribute as CFString) ?? ""
            guard roles.contains(role), let r = copyRect($0) else { return false }
            return r.width > 180 && r.height > 120
        }), let r = copyRect(table) {
            return r
        }
        return nil
    }

    private func resolveGenericFallbackSelection(
        appElement: AXUIElement,
        focused: AXUIElement?,
        viewport: CGRect
    ) -> CGRect? {
        if let focused, let r = copyRect(focused),
           CrosshairGeometry.isCellLikeSelection(r, within: viewport) {
            return r
        }
        if let clickPt = lastClickQuartz, viewport.contains(clickPt) {
            var hitRef: AXUIElement?
            if AXUIElementCopyElementAtPosition(appElement, Float(clickPt.x), Float(clickPt.y), &hitRef) == .success,
               let hit = hitRef {
                if let r = copyRect(hit), CrosshairGeometry.isCellLikeSelection(r, within: viewport) {
                    return r
                }
                if let p = copyElementAttribute(hit, kAXParentAttribute as CFString),
                   let pr = copyRect(p), CrosshairGeometry.isCellLikeSelection(pr, within: viewport) {
                    return pr
                }
            }
            if let anchor = CrosshairGeometry.clickAnchorCell(
                at: clickPt,
                within: viewport,
                cellWidth: lastCellSize.width,
                cellHeight: lastCellSize.height
            ) {
                return anchor
            }
        }
        if let known = lastKnownCellQuartz {
            let clamped = viewport.intersection(known)
            if !clamped.isNull, !clamped.isEmpty,
               CrosshairGeometry.isCellLikeSelection(clamped, within: viewport) {
                return clamped
            }
        }
        return nil
    }

    private func findDescendant(
        from root: AXUIElement,
        maxDepth: Int,
        where predicate: (AXUIElement) -> Bool
    ) -> AXUIElement? {
        if predicate(root) { return root }
        guard maxDepth > 0,
              let children = copyElementArrayAttribute(root, kAXChildrenAttribute as CFString) else {
            return nil
        }
        for child in children.prefix(28) {
            if let hit = findDescendant(from: child, maxDepth: maxDepth - 1, where: predicate) {
                return hit
            }
        }
        return nil
    }

    // MARK: - Low-Level AX Helpers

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
