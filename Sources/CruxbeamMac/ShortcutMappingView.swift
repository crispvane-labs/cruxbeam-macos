import AppKit
import CruxbeamCore
import SwiftUI

@MainActor
final class ShortcutRecorderController: ObservableObject {
    @Published var recordingAction: ShortcutAction? = nil
    @Published var feedbackMessage: String = "No shortcuts are assigned by default. Click 'Assign Shortcut' on any function below to record a key combination." {
        didSet { announce(feedbackMessage) }
    }

    private var localKeyMonitor: Any? = nil
    private var resignKeyObserver: NSObjectProtocol?
    private weak var boundAppState: AppState?

    func attach(to appState: AppState) {
        self.boundAppState = appState
        guard localKeyMonitor == nil else { return }

        // Closing the window or switching apps ends recording so global hotkeys are never left suspended.
        resignKeyObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.recordingAction != nil, let appState = self.boundAppState else { return }
                self.cancelRecording(appState: appState)
            }
        }

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let targetAction = self.recordingAction, let appState = self.boundAppState else {
                return event
            }

            let keyCode = event.keyCode
            if ShortcutBinding.modifierOnlyKeyCodes.contains(keyCode) {
                return nil
            }

            if keyCode == 53 {
                self.recordingAction = nil
                appState.isRecordingShortcut = false
                self.feedbackMessage = "Cancelled shortcut recording for '\(targetAction.displayTitle)'."
                return nil
            }

            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let hasCmd = flags.contains(.command)
            let hasOpt = flags.contains(.option)
            let hasCtrl = flags.contains(.control)
            let hasShift = flags.contains(.shift)

            if (keyCode == 51 || keyCode == 117) && !hasCmd && !hasOpt && !hasCtrl && !hasShift {
                appState.settings.setShortcut(nil, for: targetAction)
                self.recordingAction = nil
                appState.isRecordingShortcut = false
                self.feedbackMessage = "Cleared shortcut for '\(targetAction.displayTitle)'."
                return nil
            }

            guard let binding = ShortcutBinding.fromKeyEvent(
                keyCode: keyCode,
                charactersIgnoringModifiers: event.charactersIgnoringModifiers,
                control: hasCtrl,
                option: hasOpt,
                shift: hasShift,
                command: hasCmd
            ) else {
                self.feedbackMessage = "Please include ⌘, ⌥, or ⌃ (or press F1–F19) so normal spreadsheet typing is never blocked."
                return nil
            }

            let displaced = appState.settings.setShortcut(binding, for: targetAction)
            self.recordingAction = nil
            appState.isRecordingShortcut = false
            if let displaced {
                self.feedbackMessage = "Assigned \(binding.displayString) to '\(targetAction.displayTitle)' (reassigned from '\(displaced.displayTitle)')."
            } else {
                self.feedbackMessage = "Assigned \(binding.displayString) to '\(targetAction.displayTitle)'."
            }
            return nil
        }
    }

    func beginRecording(_ action: ShortcutAction, appState: AppState) {
        attach(to: appState)
        appState.isRecordingShortcut = true
        recordingAction = action
        feedbackMessage = "Recording shortcut for '\(action.displayTitle)' — press your desired key combination (Esc to cancel, Delete to clear)."
    }

    func cancelRecording(appState: AppState) {
        if let current = recordingAction {
            feedbackMessage = "Cancelled shortcut recording for '\(current.displayTitle)'."
        }
        recordingAction = nil
        appState.isRecordingShortcut = false
    }

    private func announce(_ message: String) {
        let focusElement: Any = NSApplication.shared.mainWindow.map { $0 as Any } ?? NSApplication.shared
        NSAccessibility.post(
            element: focusElement,
            notification: .announcementRequested,
            userInfo: [
                .announcement: message,
                .priority: NSAccessibilityPriorityLevel.high.rawValue
            ]
        )
    }

    func detach() {
        recordingAction = nil
        boundAppState?.isRecordingShortcut = false
        if let monitor = localKeyMonitor {
            NSEvent.removeMonitor(monitor)
            localKeyMonitor = nil
        }
        if let observer = resignKeyObserver {
            NotificationCenter.default.removeObserver(observer)
            resignKeyObserver = nil
        }
    }
}

struct ShortcutMappingView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var appState: AppState
    @StateObject private var recorder = ShortcutRecorderController()
    @State private var filterText: String = ""

    private var windowBackground: Color {
        colorScheme == .dark ? .black : .white
    }

    private var textColor: Color {
        colorScheme == .dark ? .white : .black
    }

    private var preferredColorScheme: ColorScheme? {
        switch appState.settings.appearanceMode {
        case .auto: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    private func filteredActions(in category: ShortcutCategory) -> [ShortcutAction] {
        let query = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let base = ShortcutAction.actions(in: category)
        guard !query.isEmpty else { return base }
        return base.filter { action in
            let current = appState.settings.shortcut(for: action)?.displayString.lowercased() ?? "unassigned"
            return action.displayTitle.lowercased().contains(query)
                || category.rawValue.lowercased().contains(query)
                || action.scope.scopeDescription.lowercased().contains(query)
                || current.contains(query)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            headerSection
            filterAndResetBar
            feedbackBanner

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(ShortcutCategory.allCases, id: \.rawValue) { category in
                        let items = filteredActions(in: category)
                        if !items.isEmpty {
                            categorySection(category: category, actions: items)
                        }
                    }
                }
                .padding(.bottom, 8)
            }
        }
        .padding(20)
        .frame(minWidth: 560, idealWidth: 600, minHeight: 580)
        .background(windowBackground.ignoresSafeArea())
        .foregroundStyle(textColor)
        .preferredColorScheme(preferredColorScheme)
        .onAppear {
            recorder.attach(to: appState)
        }
        .onDisappear {
            recorder.detach()
        }
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Shortcut Mapping")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(textColor)
            Text("Assign custom shortcuts to Cruxbeam functions. Include ⌘, ⌥, or ⌃ (or press F1–F19). Press Esc to cancel or Delete to clear while recording.")
                .font(.system(size: 12))
                .foregroundStyle(textColor)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var filterAndResetBar: some View {
        HStack(spacing: 10) {
            TextField("Filter functions or shortcuts…", text: $filterText)
                .textFieldStyle(.plain)
                .padding(8)
                .foregroundStyle(textColor)
                .background(windowBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(textColor, lineWidth: 1.5)
                )

            if !appState.settings.shortcutMappings.isEmpty {
                MonochromeButton(
                    title: "Clear All (\(appState.settings.shortcutMappings.count))",
                    isSelected: false,
                    fullWidth: false
                ) {
                    recorder.cancelRecording(appState: appState)
                    appState.settings.clearAllShortcuts()
                    recorder.feedbackMessage = "Cleared all assigned shortcuts. Zero shortcuts are currently assigned."
                }
            }
        }
    }

    private var feedbackBanner: some View {
        Text(recorder.feedbackMessage)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(textColor)
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(textColor, lineWidth: 1)
            )
    }

    private func categorySection(category: ShortcutCategory, actions: [ShortcutAction]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(category.rawValue)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(textColor)

            ForEach(actions) { action in
                actionRow(for: action)
            }
        }
    }

    private func statusText(for action: ShortcutAction, binding: ShortcutBinding?) -> String {
        guard let binding else {
            return "\(action.scope.scopeDescription) • Unassigned"
        }
        let assigned = "\(action.scope.scopeDescription) • Assigned: \(binding.displayString)"
        guard appState.rejectedShortcuts.contains(action) else { return assigned }
        return assigned + " • Not active: macOS refused it, try another"
    }

    private func actionRow(for action: ShortcutAction) -> some View {
        let currentBinding = appState.settings.shortcut(for: action)
        let isRecordingThis = (recorder.recordingAction == action)

        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(action.displayTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(textColor)
                Text(statusText(for: action, binding: currentBinding))
                    .font(.system(size: 11))
                    .foregroundStyle(textColor)
            }

            Spacer()

            if isRecordingThis {
                MonochromeButton(
                    title: "Press Keys… (Esc)",
                    isSelected: true,
                    fullWidth: false
                ) {
                    recorder.cancelRecording(appState: appState)
                }
            } else if let binding = currentBinding {
                MonochromeButton(
                    title: binding.displayString,
                    isSelected: true,
                    fullWidth: false
                ) {
                    recorder.beginRecording(action, appState: appState)
                }
                .accessibilityLabel("Change shortcut for \(action.displayTitle), now \(binding.displayString)")
                MonochromeButton(
                    title: "Clear",
                    isSelected: false,
                    fullWidth: false
                ) {
                    appState.settings.setShortcut(nil, for: action)
                    recorder.feedbackMessage = "Cleared shortcut for '\(action.displayTitle)'."
                }
                .accessibilityLabel("Clear shortcut for \(action.displayTitle)")
            } else {
                MonochromeButton(
                    title: "Assign Shortcut",
                    isSelected: false,
                    fullWidth: false
                ) {
                    recorder.beginRecording(action, appState: appState)
                }
                .accessibilityLabel("Assign shortcut to \(action.displayTitle)")
            }
        }
        .padding(10)
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(textColor, lineWidth: isRecordingThis ? 2 : 1)
        )
    }
}
