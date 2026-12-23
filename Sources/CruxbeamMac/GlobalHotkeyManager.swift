import Carbon.HIToolbox
import CruxbeamCore
import Foundation

/// Dynamically registers user-assigned global shortcuts via Carbon `RegisterEventHotKey`
/// (zero Input Monitoring TCC required). Registers ZERO hotkeys by default.
@MainActor
final class GlobalHotkeyManager {
    private var eventHandlerRef: EventHandlerRef?
    private var registeredHotKeys: [UInt32: (ref: EventHotKeyRef, action: ShortcutAction)] = [:]
    private let onTrigger: @MainActor (ShortcutAction) -> Void

    var activeHotKeyCount: Int {
        registeredHotKeys.count
    }

    init(onTrigger: @escaping @MainActor (ShortcutAction) -> Void) {
        self.onTrigger = onTrigger
        installHandlerIfNeeded()
    }

    private func installHandlerIfNeeded() {
        guard eventHandlerRef == nil else { return }
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let callback: EventHandlerUPP = { _, event, userData in
            guard let event, let userData else { return noErr }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard status == noErr else { return noErr }
            let numericID = hotKeyID.id
            let manager = Unmanaged<GlobalHotkeyManager>.fromOpaque(userData).takeUnretainedValue()
            Task { @MainActor in
                if let entry = manager.registeredHotKeys[numericID] {
                    manager.onTrigger(entry.action)
                }
            }
            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventSpec,
            refcon,
            &eventHandlerRef
        )
    }

    /// Synchronizes active Carbon global hotkeys with `settings.shortcutMappings`.
    /// Returns the set of actions whose global hotkey macOS refused to register.
    @discardableResult
    func sync(with settings: CrosshairSettings) -> Set<ShortcutAction> {
        unregisterAllHotKeys()
        installHandlerIfNeeded()
        var rejected: Set<ShortcutAction> = []

        for action in ShortcutAction.allCases where action.scope == .globalAndMenu {
            guard let binding = settings.shortcut(for: action), binding.isValidShortcut else {
                continue
            }
            var carbonMods: UInt32 = 0
            if binding.command { carbonMods |= UInt32(cmdKey) }
            if binding.option { carbonMods |= UInt32(optionKey) }
            if binding.control { carbonMods |= UInt32(controlKey) }
            if binding.shift { carbonMods |= UInt32(shiftKey) }

            let hotKeyID = EventHotKeyID(signature: OSType(0x43525842), id: action.hotKeyNumericID)
            var ref: EventHotKeyRef?
            let err = RegisterEventHotKey(
                UInt32(binding.keyCode),
                carbonMods,
                hotKeyID,
                GetApplicationEventTarget(),
                0,
                &ref
            )
            if err == noErr, let validRef = ref {
                registeredHotKeys[action.hotKeyNumericID] = (validRef, action)
            } else {
                rejected.insert(action)
            }
        }
        return rejected
    }

    private func unregisterAllHotKeys() {
        for (_, entry) in registeredHotKeys {
            UnregisterEventHotKey(entry.ref)
        }
        registeredHotKeys.removeAll()
    }

    func unregister() {
        unregisterAllHotKeys()
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
    }
}
