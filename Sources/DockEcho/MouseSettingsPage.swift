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
                    SettingsSwitch(title: MouseShortcutConstants.chooseTitle, detail: MouseShortcutConstants.chooseDetail,
                                   isOn: $chooseWindow).fixedSize()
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
