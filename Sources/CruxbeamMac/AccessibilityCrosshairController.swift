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
    private var standbyClickMonitor: Any?
    private var axObserver: AXObserver?
    private var observedPID: pid_t = 0
    private var refreshScheduled = false
    private var heartbeatTimer: Timer?
    private var activeTimerInterval: TimeInterval?

    private var interactionState = WindowInteractionState()
    private var pendingClick: (point: CGPoint, windowID: CGWindowID?, time: CFAbsoluteTime)?
    private var anchoredWindowToken = 0
    private var lastClickQuartz: CGPoint?
    private var lastKnownCellQuartz: CGRect?
    private static let defaultCellSize = CGSize(width: 96, height: 22)
    private var lastCellSize = AccessibilityCrosshairController.defaultCellSize
    /// Apps whose `AXEnhancedUserInterface` was examined; `true` when Cruxbeam switched it on.
    private var enhancedUserInterfaceApps: [pid_t: Bool] = [:]
    private var lastRenderedStateHash: String = ""
    private var latestCaptureNote: String = "Idle"

    init(appState: AppState) {
        self.appState = appState

        // A hung spreadsheet app must not freeze Cruxbeam; default AX timeout is several seconds.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.5)

        panel.onCaptureHealth = { [weak self] ok, note in
            guard let self else { return }
            self.latestCaptureNote = note
            if ok {
                if !self.appState.screenCaptureTrusted {
                    self.appState.screenCaptureTrusted = true
                }
            } else {
                let permitted = CGPreflightScreenCaptureAccess()
                if self.appState.screenCaptureTrusted != permitted {
                    self.appState.screenCaptureTrusted = permitted
                }
                self.appState.setDiagnosticLineIfChanged(note)
                if permitted {
                    self.lastRenderedStateHash = ""
                }
            }
        }

        // `@Published` emits on willSet; hop to main queue so handlers observe the updated value.
        appState.$settings
            .receive(on: DispatchQueue.main)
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

        let launchToken = nc.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.reconcileFrontmostApp()
            }
        }
        workspaceObservers.append(launchToken)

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
                    self.enhancedUserInterfaceApps[pid] = nil
                }
                self.reconcileFrontmostApp()
            }
        }
        workspaceObservers.append(terminateToken)

        reconcileFrontmostApp()
    }

    func stop() {
        stopHeartbeatTimer()
        detachAXObserver()
        detachEventMonitors()
        detachStandbyClickMonitor()
        restoreEnhancedUserInterface()
        for token in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(token)
        }
        workspaceObservers.removeAll()
        if appState.activeForegroundBundleID != nil {
            appState.activeForegroundBundleID = nil
        }
        panel.hideOverlay()
    }

    private func stopHeartbeatTimer() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
        activeTimerInterval = nil
    }

    private func configureRuntimeMode(_ mode: TrackingRuntimeMode) {
        if activeTimerInterval != mode.heartbeatInterval {
            stopHeartbeatTimer()
            if let interval = mode.heartbeatInterval {
                let timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        self?.heartbeatTick()
                    }
                }
                timer.tolerance = interval >= 1.0 ? 0.75 : 0.04
                heartbeatTimer = timer
                activeTimerInterval = interval
            }
        }

        if mode.attachesFullSpreadsheetMonitors {
            detachStandbyClickMonitor()
            attachEventMonitors()
        } else if mode.attachesStandbyClickMonitor {
            detachEventMonitors()
            attachStandbyClickMonitor()
        } else {
            detachEventMonitors()
            detachStandbyClickMonitor()
        }
    }

    private func currentRuntimeMode(accessibilityTrusted: Bool) -> TrackingRuntimeMode {
        let front = NSWorkspace.shared.frontmostApplication
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let isOwnFront = front?.processIdentifier == ownPID
        let frontBundleID = (front?.isActive == true) ? front?.bundleIdentifier : nil
        let runningIDs = NSWorkspace.shared.runningApplications.compactMap { app -> String? in
            guard app.processIdentifier != ownPID else { return nil }
            return app.bundleIdentifier
        }
        return TrackingRuntimePolicy.resolve(
            settings: appState.settings,
            accessibilityTrusted: accessibilityTrusted,
            frontmostBundleID: frontBundleID,
            isOwnProcessFrontmost: isOwnFront,
            runningBundleIDs: runningIDs
        )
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
        if appState.accessibilityTrusted != axTrusted {
            appState.accessibilityTrusted = axTrusted
            reconcileFrontmostApp()
            return
        }

        let mode = currentRuntimeMode(accessibilityTrusted: axTrusted)
        configureRuntimeMode(mode)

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

        if !appState.screenCaptureTrusted && latestCaptureNote == "Idle" && CGPreflightScreenCaptureAccess() {
            appState.screenCaptureTrusted = true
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
        if appState.accessibilityTrusted != trusted {
            appState.accessibilityTrusted = trusted
        }
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier {
            let sc = CGPreflightScreenCaptureAccess()
            if appState.screenCaptureTrusted != sc {
                appState.screenCaptureTrusted = sc
            }
        }

        let mode = currentRuntimeMode(accessibilityTrusted: trusted)
        configureRuntimeMode(mode)

        guard appState.settings.enabled else {
            if appState.activeForegroundBundleID != nil {
                appState.activeForegroundBundleID = nil
            }
            pendingClick = nil
            detachAXObserver()
            restoreEnhancedUserInterface()
            panel.hideOverlay()
            appState.setDiagnosticLineIfChanged("Paused — enable Crosshair to resume.")
            return
        }

        guard trusted else {
            if appState.activeForegroundBundleID != nil {
                appState.activeForegroundBundleID = nil
            }
            pendingClick = nil
            detachAXObserver()
            panel.hideOverlay()
            appState.setDiagnosticLineIfChanged("Action required: Grant Accessibility permission in System Settings.")
            return
        }

        let now = CFAbsoluteTimeGetCurrent()
        guard let front = singleForegroundSpreadsheetApp() else {
            if appState.activeForegroundBundleID != nil {
                appState.activeForegroundBundleID = nil
            }
            if let click = pendingClick, (now - click.time) > GridClickPolicy.maximumAge {
                pendingClick = nil
            }
            interactionState.activateForegroundApp(pid: nil, now: now)
            detachAXObserver()
            panel.hideOverlay()
            return
        }

        if appState.activeForegroundBundleID != front.bundleIdentifier {
            lastKnownCellQuartz = nil
            lastClickQuartz = nil
            anchoredWindowToken = 0
            lastRenderedStateHash = ""
        }
        appState.activeForegroundBundleID = front.bundleIdentifier
        interactionState.activateForegroundApp(pid: front.processIdentifier, now: now)

        enableEnhancedUserInterface(for: front.processIdentifier)
        attachAXObserver(for: front.processIdentifier)
        scheduleRefresh()
    }

    /// Requests full Accessibility tree once per process, remembering whether Cruxbeam turned it on.
    private func enableEnhancedUserInterface(for pid: pid_t) {
        guard enhancedUserInterfaceApps[pid] == nil else { return }
        let app = AXUIElementCreateApplication(pid)
        let attribute = "AXEnhancedUserInterface" as CFString
        var current: CFTypeRef?
        AXUIElementCopyAttributeValue(app, attribute, &current)
        if (current as? Bool) == true {
            enhancedUserInterfaceApps[pid] = false
            return
        }
        AXUIElementSetAttributeValue(app, attribute, kCFBooleanTrue)
        enhancedUserInterfaceApps[pid] = true
    }

    private func restoreEnhancedUserInterface() {
        for (pid, enabledByCruxbeam) in enhancedUserInterfaceApps where enabledByCruxbeam {
            AXUIElementSetAttributeValue(
                AXUIElementCreateApplication(pid),
                "AXEnhancedUserInterface" as CFString,
                kCFBooleanFalse
            )
        }
        enhancedUserInterfaceApps.removeAll()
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

    /// Registers two independent monitors:
    /// 1) Mouse-only monitor (zero Input Monitoring TCC dependency), resolving clicked window at mouse-down time.
    /// 2) Separate optional keyboard monitor.
    private func attachEventMonitors() {
        if mouseMonitor == nil {
            let mouseMasks: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp, .scrollWheel]
            mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: mouseMasks) { [weak self] event in
                let eventType = event.type
                // Resolve clicked document window synchronously at mouse-down so gallery "Create" clicks
                // are tied to the gallery window ID and never unlock the newly opened blank workbook.
                let clickPoint = eventType == .leftMouseDown ? event.cgEvent?.location : nil
                let clickedWindowID = clickPoint.flatMap { Self.spreadsheetWindowID(at: $0) }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if eventType == .leftMouseDown || eventType == .leftMouseUp {
                        if let clickPoint {
                            self.pendingClick = (clickPoint, clickedWindowID, CFAbsoluteTimeGetCurrent())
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
                       self.anchoredWindowToken != 0,
                       self.interactionState.canRender(
                           forPID: front.processIdentifier,
                           windowToken: self.anchoredWindowToken
                       ) {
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

    /// Lightweight mouse-down-only monitor attached solely while a tracked spreadsheet app is open
    /// in the background, capturing first-click cell activation without intercepting Spotlight keys or scrolling.
    private func attachStandbyClickMonitor() {
        guard standbyClickMonitor == nil else { return }
        standbyClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
            guard let clickPoint = event.cgEvent?.location,
                  let clickedWindowID = Self.spreadsheetWindowID(at: clickPoint) else {
                return
            }
            let clickTime = CFAbsoluteTimeGetCurrent()
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.pendingClick = (clickPoint, clickedWindowID, clickTime)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
                    self?.lastRenderedStateHash = ""
                    self?.reconcileFrontmostApp()
                }
            }
        }
    }

    private func detachStandbyClickMonitor() {
        if let standbyClickMonitor {
            NSEvent.removeMonitor(standbyClickMonitor)
            self.standbyClickMonitor = nil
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

        // Require strictly AXFocusedWindow so an unfocused document behind a modal sheet/dialog is never highlighted.
        guard let focusedWindow = copyElementAttribute(appElement, kAXFocusedWindowAttribute as CFString),
              let winRect = copyRect(focusedWindow) else {
            panel.hideOverlay()
            appState.setDiagnosticLineIfChanged("\(appName): No active foreground spreadsheet window.")
            return
        }

        let winTitle = copyStringAttribute(focusedWindow, kAXTitleAttribute as CFString)
        let winSubrole = copyStringAttribute(focusedWindow, kAXSubroleAttribute as CFString)
        let hasDocument = copyStringAttribute(focusedWindow, kAXDocumentAttribute as CFString)?.isEmpty == false
        guard SpreadsheetWindowPolicy.isSpreadsheetDocumentWindow(
            title: winTitle,
            subrole: winSubrole,
            hasDocument: hasDocument,
            bundleIdentifier: bundleID
        ) else {
            panel.hideOverlay()
            appState.setDiagnosticLineIfChanged("\(appName): Suppressed on non-sheet window (\(winTitle ?? winSubrole ?? "dialog")).")
            return
        }

        // Verify focusedWindow matches the single frontmost on-screen layer-0 window of `pid`.
        guard let frontmostWinID = frontmostLayerZeroWindowID(forPID: pid, matchingRect: winRect),
              frontmostWinID != 0 else {
            panel.hideOverlay()
            appState.setDiagnosticLineIfChanged("\(appName): Waiting for single active foreground document window.")
            return
        }

        let windowToken = Int(frontmostWinID)
        if anchoredWindowToken != windowToken {
            anchoredWindowToken = windowToken
            lastClickQuartz = nil
            lastKnownCellQuartz = nil
            lastCellSize = Self.defaultCellSize
        }

        let focused = copyElementAttribute(appElement, kAXFocusedUIElementAttribute as CFString)
        let focusedRole = focused.flatMap { copyStringAttribute($0, kAXRoleAttribute as CFString) }
        guard SpreadsheetWindowPolicy.isAllowedFocusedRole(focusedRole) else {
            panel.hideOverlay()
            appState.diagnosticLine = "\(appName): Paused while toolbar/control (\(focusedRole ?? "UI")) is focused."
            return
        }

        let isExcel = SpreadsheetAppCatalog.isMicrosoftExcel(bundleIdentifier: bundleID)
        let isNumbers = SpreadsheetAppCatalog.isAppleNumbers(bundleIdentifier: bundleID)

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
                return excelContext.nameBoxRef.map { "excel:\($0)" } ?? "none"
            }
            if let numbersContext {
                if let cell = numbersContext.selectedCellRect {
                    return SelectionSignature.relative("numbers", cell: cell, to: numbersContext.tableOriginQuartz)
                }
                return "none"
            }
            if let focused, let r = copyRect(focused), r.width < winRect.width * 0.8 {
                return SelectionSignature.relative("ax", cell: r, to: winRect.origin)
            }
            return "none"
        }()

        let now = CFAbsoluteTimeGetCurrent()
        let gridViewport = excelContext?.sheetContainerQuartz
            ?? numbersContext?.tableViewportQuartz
            ?? findGenericViewport(focused: focused, window: focusedWindow)

        if let click = pendingClick {
            if let gridViewport, GridClickPolicy.unlocksGrid(
                clickPoint: click.point,
                clickedWindowID: click.windowID,
                clickAge: now - click.time,
                frontmostWindowID: frontmostWinID,
                gridViewport: gridViewport
            ) {
                interactionState.recordUserClick(pid: pid, windowToken: windowToken, timestamp: click.time)
                lastClickQuartz = click.point
                lastKnownCellQuartz = nil
                pendingClick = nil
            } else if now - click.time > GridClickPolicy.maximumAge {
                pendingClick = nil
            }
        }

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

        let excelEstimate = excelContext.flatMap {
            resolveExcelFallbackSelection(focused: focused, container: $0.sheetContainerQuartz)
        }
        if isExcel && excelEstimate == nil && !CGPreflightScreenCaptureAccess() {
            panel.hideOverlay()
            appState.diagnosticLine = "\(appName): Click a cell, or grant Screen Recording for exact tracking."
            return
        }

        let resolved: (viewportQuartz: CGRect, selectionQuartz: CGRect, label: String, excelRef: String?)? = {
            if let excelContext {
                let container = excelContext.sheetContainerQuartz
                // Without an estimate the panel waits for captured header bars and never draws this placeholder.
                let selection = excelEstimate ?? CGRect(x: container.minX + 36, y: container.minY + 26, width: 72, height: 20)
                return (container, selection, "Excel(\(excelContext.nameBoxRef ?? "Grid"))", excelContext.nameBoxRef)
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

        guard let rawTarget = resolved,
              let clippedSelection = CrosshairGeometry.clipSelection(rawTarget.selectionQuartz, to: rawTarget.viewportQuartz),
              CrosshairGeometry.isCellLikeSelection(clippedSelection, within: rawTarget.viewportQuartz) else {
            panel.hideOverlay()
            appState.diagnosticLine = "\(appName): Select a cell inside the active spreadsheet grid."
            return
        }

        if !isExcel || excelEstimate != nil {
            lastKnownCellQuartz = clippedSelection
        }
        lastCellSize = CGSize(
            width: max(36, min(220, clippedSelection.width)),
            height: max(16, min(48, clippedSelection.height))
        )

        let stateHash = "\(pid)|\(windowToken)|\(appState.settings.highlightStyle.rawValue)|\(selectionSignature)|\(Int(rawTarget.viewportQuartz.origin.x)),\(Int(rawTarget.viewportQuartz.origin.y)),\(Int(rawTarget.viewportQuartz.width)),\(Int(rawTarget.viewportQuartz.height))|\(Int(clippedSelection.origin.x)),\(Int(clippedSelection.origin.y)),\(Int(clippedSelection.width)),\(Int(clippedSelection.height))"
        if stateHash == lastRenderedStateHash && panel.isCurrent {
            return
        }
        lastRenderedStateHash = stateHash

        appState.diagnosticLine = "Active: \(appName) • \(rawTarget.label) • \(latestCaptureNote)"

        let viewportCocoa = CoordinateConverter.quartzToCocoa(rect: rawTarget.viewportQuartz, primaryScreenHeight: primaryHeight)
        let selectionCocoa = CoordinateConverter.quartzToCocoa(rect: clippedSelection, primaryScreenHeight: primaryHeight)
        panel.show(
            targetPID: pid,
            targetWindowID: frontmostWinID,
            targetWindowQuartz: winRect,
            viewportQuartz: rawTarget.viewportQuartz,
            viewportCocoa: viewportCocoa,
            selectionCocoa: selectionCocoa,
            style: appState.settings.highlightStyle,
            isExcelMode: isExcel,
            excelCellRef: rawTarget.excelRef,
            excelHasEstimate: excelEstimate != nil
        )
    }

    /// Confirms `matchingRect` belongs to the single frontmost on-screen layer-0 window of `pid`.
    private func frontmostLayerZeroWindowID(forPID pid: pid_t, matchingRect: CGRect) -> CGWindowID? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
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

    /// Returns the layer-0 document window receiving a click at `point`, or `nil` when a menu/popover/panel is in front.
    private nonisolated static func spreadsheetWindowID(at point: CGPoint) -> CGWindowID? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        var pidsWithPanelsAtPoint: Set<Int32> = []
        for info in list {
            guard let owner = info[kCGWindowOwnerPID as String] as? Int32,
                  let layer = info[kCGWindowLayer as String] as? Int,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict), bounds.contains(point),
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0 else {
                continue
            }
            if layer != 0 {
                pidsWithPanelsAtPoint.insert(owner)
                continue
            }
            return pidsWithPanelsAtPoint.contains(owner) ? nil : info[kCGWindowNumber as String] as? UInt32
        }
        return nil
    }

    // MARK: - Microsoft Excel Inspector

    private struct ExcelWindowContext {
        let sheetContainerQuartz: CGRect
        let nameBoxRef: String?
    }

    private func inspectExcelWindow(focusedWindow: AXUIElement, focused: AXUIElement?) -> ExcelWindowContext? {
        var nameBoxVal: String?
        if let nameBox = findDescendant(from: focusedWindow, maxDepth: 6, where: { el in
            guard copyStringAttribute(el, kAXRoleAttribute as CFString) == (kAXComboBoxRole as String) else {
                return false
            }
            let desc = (copyStringAttribute(el, kAXDescriptionAttribute as CFString) ?? "").lowercased()
            let title = (copyStringAttribute(el, kAXTitleAttribute as CFString) ?? "").lowercased()
            return desc == "name box" || title == "name box"
        }) {
            nameBoxVal = copyStringAttribute(nameBox, kAXValueAttribute as CFString)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let contentArea = findExcelContentArea(focused: focused, window: focusedWindow)
        guard let layoutEl = contentArea, let layoutRect = copyRect(layoutEl),
              layoutRect.width > 180, layoutRect.height > 100 else {
            return nil
        }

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
                if copyStringAttribute(el, kAXRoleAttribute as CFString) == "AXLayoutArea" {
                    return el
                }
                cur = copyElementAttribute(el, kAXParentAttribute as CFString)
            }
        }
        return findDescendant(from: window, maxDepth: 4) { el in
            copyStringAttribute(el, kAXRoleAttribute as CFString) == "AXLayoutArea"
        }
    }

    private func resolveExcelFallbackSelection(focused: AXUIElement?, container: CGRect) -> CGRect? {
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
        if let known = lastKnownCellQuartz,
           let clamped = CrosshairGeometry.clipSelection(known, to: container),
           CrosshairGeometry.isCellLikeSelection(clamped, within: container) {
            return clamped
        }
        return nil
    }

    // MARK: - Apple Numbers Inspector

    private struct NumbersWindowContext {
        let tableViewportQuartz: CGRect
        let selectedCellRect: CGRect?
        let tableOriginQuartz: CGPoint
    }

    private func inspectNumbersWindow(focusedWindow: AXUIElement, focused: AXUIElement?) -> NumbersWindowContext? {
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

        for table in candidateTables {
            let tableRect = copyRect(table)
            let tableOrigin = tableRect?.origin ?? scrollRect.origin
            let tableViewport: CGRect = {
                if let tr = tableRect,
                   let clipped = CrosshairGeometry.clipSelection(tr, to: scrollRect),
                   clipped.width > 80, clipped.height > 50 {
                    return clipped
                }
                return scrollRect
            }()

            if let items = copyElementArrayAttribute(table, kAXSelectedCellsAttribute as CFString), !items.isEmpty {
                let rects = items.compactMap { copyRect($0) }.filter {
                    CrosshairGeometry.isCellLikeSelection($0, within: tableViewport)
                }
                if let merged = CrosshairGeometry.unionRects(rects),
                   CrosshairGeometry.isCellLikeSelection(merged, within: tableViewport) {
                    return NumbersWindowContext(
                        tableViewportQuartz: tableViewport,
                        selectedCellRect: merged,
                        tableOriginQuartz: tableOrigin
                    )
                }
            }

            if let rows = copyElementArrayAttribute(table, kAXSelectedRowsAttribute as CFString),
               let cols = copyElementArrayAttribute(table, kAXSelectedColumnsAttribute as CFString),
               let rowRect = CrosshairGeometry.unionRects(rows.compactMap { copyRect($0) }),
               let colRect = CrosshairGeometry.unionRects(cols.compactMap { copyRect($0) }),
               let hit = CrosshairGeometry.intersectRowAndColumn(row: rowRect, column: colRect),
               CrosshairGeometry.isCellLikeSelection(hit, within: tableViewport) {
                return NumbersWindowContext(
                    tableViewportQuartz: tableViewport,
                    selectedCellRect: hit,
                    tableOriginQuartz: tableOrigin
                )
            }
        }

        let firstTableRect = copyRect(candidateTables[0])
        let fallbackViewport: CGRect = {
            if let tr = firstTableRect,
               let clipped = CrosshairGeometry.clipSelection(tr, to: scrollRect),
               clipped.width > 80, clipped.height > 50 {
                return clipped
            }
            return scrollRect
        }()
        return NumbersWindowContext(
            tableViewportQuartz: fallbackViewport,
            selectedCellRect: nil,
            tableOriginQuartz: firstTableRect?.origin ?? fallbackViewport.origin
        )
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

    // MARK: - Generic Spreadsheet Resolver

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
        if let known = lastKnownCellQuartz,
           let clamped = CrosshairGeometry.clipSelection(known, to: viewport),
           CrosshairGeometry.isCellLikeSelection(clamped, within: viewport) {
            return clamped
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
        guard AXUIElementCopyAttributeValue(element, attr, &value) == .success, let raw = value else {
            return nil
        }
        if let array = raw as? [AXUIElement] {
            return array
        }
        guard CFGetTypeID(raw) == CFArrayGetTypeID(), let nsArray = raw as? NSArray else {
            return nil
        }
        var bridged: [AXUIElement] = []
        bridged.reserveCapacity(nsArray.count)
        for item in nsArray {
            let obj = item as AnyObject
            guard CFGetTypeID(obj) == AXUIElementGetTypeID() else { continue }
            bridged.append(unsafeDowncast(obj, to: AXUIElement.self))
        }
        return bridged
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
