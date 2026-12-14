import SwiftUI

/// The host supplies scrolling, margins and (for isolated settings) .defaultAppStorage.
struct MouseSettingsPage: View {
    @AppStorage(MouseShortcutConstants.chooseKey) private var chooseWindow = false
    @AppStorage(PreviewDefaults.enabled) private var previews = PreviewDefaults.enabledByDefault

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsWindowLayout.sectionGap) {
            SettingsGroup(MouseShortcutConstants.title) {
                MouseActionRow(.click)
                Divider()
                SettingsRow(MouseShortcutConstants.chooseTitle, detail: MouseShortcutConstants.chooseDetail) {
                    WindowChoiceSwitch(enabled: $chooseWindow).fixedSize()
                }
                .disabled(!previews)
                Divider()
                MouseActionRow(.activeClick)
                Divider()
                MouseActionRow(.doubleClick)
                Divider()
                MouseActionRow(.middleClick)
                Divider()
                MouseActionRow(.optionClick)
                Divider()
                MouseActionRow(.commandClick)
            }
            SettingsGroup(MouseShortcutConstants.wheelTitle) {
                MouseActionRow(.scrollUp)
                Divider()
                MouseActionRow(.scrollDown)
            }
        }
    }
}

/// The switch itself receives the keyboard focus and the accessible name after a search.
private struct WindowChoiceSwitch: NSViewRepresentable {
    @Binding var enabled: Bool

    func makeCoordinator() -> SettingsButton.Coordinator { .init() }

    func makeNSView(context: Context) -> NSSwitch {
        let control = NSSwitch()
        control.target = context.coordinator
        control.action = #selector(SettingsButton.Coordinator.press)
        control.setAccessibilityLabel(MouseShortcutConstants.chooseTitle)
        control.setAccessibilityHelp(MouseShortcutConstants.chooseDetail)
        return control
    }

    func updateNSView(_ control: NSSwitch, context: Context) {
        control.isEnabled = context.environment.isEnabled
        control.state = enabled ? .on : .off
        context.coordinator.action = { [weak control] in enabled = control?.state == .on }
    }
}

private struct MouseActionRow: View {
    let gesture: MouseGesture
    @AppStorage private var action: MouseAction

    init(_ gesture: MouseGesture) {
        self.gesture = gesture
        _action = AppStorage(wrappedValue: gesture.defaultAction, gesture.rawValue)
    }

    var body: some View {
        SettingsRow(gesture.title, detail: gesture.detail) {
            Picker(gesture.title, selection: $action) {
                ForEach(MouseAction.allCases, id: \.self) { Text($0.title) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
        }
    }
}
