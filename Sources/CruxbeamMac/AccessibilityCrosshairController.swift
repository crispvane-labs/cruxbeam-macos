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
            NSWorkspace.didTerminateApplicationNotification
        ]
        for name in names {
            let token = nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.reconcileFrontmostApp()
                }
            }
            workspaceObservers.append(token)
        }

        reconcileFrontmostApp()
    }

    func stop() {
        detachAXObserver()
        detachEventMonitors()
        for token in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(token)
        }
        workspaceObservers.removeAll()
        panel.hideOverlay()
    }

    private func reconcileFrontmostApp() {
        guard appState.settings.enabled,
              let front = NSWorkspace.shared.frontmostApplication,
              appState.settings.isTracking(bundleIdentifier: front.bundleIdentifier) else {
            detachAXObserver()
            detachEventMonitors()
            panel.hideOverlay()
            return
        }

        let trusted = AXIsProcessTrusted()
        appState.accessibilityTrusted = trusted
        guard trusted else {
            detachAXObserver()
            detachEventMonitors()
            panel.hideOverlay()
            return
        }

        attachAXObserver(for: front.processIdentifier)
        attachEventMonitors()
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
            kAXFocusedWindowChangedNotification as CFString,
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
        let masks: NSEvent.EventTypeMask = [.leftMouseUp, .keyUp, .scrollWheel]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: masks, handler: { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.scheduleRefresh()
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
        guard let (viewportQuartz, selectionQuartz) = resolveViewportAndSelection(appElement: appElement) else {
            panel.hideOverlay()
            return
        }

        guard CrosshairGeometry.isCellLikeSelection(selectionQuartz, within: viewportQuartz) else {
            panel.hideOverlay()
            return
        }

        let viewportCocoa = CoordinateConverter.quartzToCocoa(rect: viewportQuartz, primaryScreenHeight: primaryHeight)
        let selectionCocoa = CoordinateConverter.quartzToCocoa(rect: selectionQuartz, primaryScreenHeight: primaryHeight)
        panel.show(
            viewportCocoa: viewportCocoa,
            selectionCocoa: selectionCocoa,
            style: appState.settings.highlightStyle
        )
    }

    private func resolveViewportAndSelection(appElement: AXUIElement) -> (CGRect, CGRect)? {
        guard let focused = copyElementAttribute(appElement, kAXFocusedUIElementAttribute as CFString) else {
            return nil
        }

        // Prefer selected cells when focus sits on an AXTable / AXOutline / AXGrid
        let selectionElement: AXUIElement
        if let cells = copyElementArrayAttribute(focused, kAXSelectedCellsAttribute as CFString), let first = cells.first {
            selectionElement = first
        } else if let children = copyElementArrayAttribute(focused, kAXSelectedChildrenAttribute as CFString),
                  let first = children.first,
                  let childRect = copyRect(first),
                  let parentRect = copyRect(focused),
                  CrosshairGeometry.isCellLikeSelection(childRect, within: parentRect) {
            selectionElement = first
        } else {
            selectionElement = focused
        }

        guard let selectionRect = copyRect(selectionElement) else {
            return nil
        }

        // Walk up parents to find the enclosing AXScrollArea, AXTable, or AXWindow viewport
        var current: AXUIElement? = selectionElement
        var bestViewport: CGRect?
        for _ in 0..<12 {
            guard let el = current,
                  let parent = copyElementAttribute(el, kAXParentAttribute as CFString) else {
                break
            }
            let role = copyStringAttribute(parent, kAXRoleAttribute as CFString) ?? ""
            if role == (kAXScrollAreaRole as String) || role == (kAXTableRole as String) {
                if let rect = copyRect(parent), rect.width > 120, rect.height > 120 {
                    bestViewport = rect
                    break
                }
            }
            if role == (kAXWindowRole as String), bestViewport == nil, let winRect = copyRect(parent) {
                // Trim standard titlebar/toolbar chrome (~96pt) when falling back to AXWindow
                bestViewport = CGRect(
                    x: winRect.origin.x,
                    y: winRect.origin.y + 96,
                    width: winRect.width,
                    height: max(0, winRect.height - 96)
                )
                break
            }
            current = parent
        }

        guard let viewportRect = bestViewport else { return nil }
        return (viewportRect, selectionRect)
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
