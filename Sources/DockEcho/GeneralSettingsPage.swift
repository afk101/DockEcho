import SwiftUI

@MainActor
struct GeneralSettingsPage: View {
    let settings: DockEchoSettings
    @AppStorage(MoveUndoDefaults.enabled) private var undoEnabled = MoveUndoDefaults.enabledByDefault
    @AppStorage(MoveUndoDefaults.duration) private var undoSeconds = MoveUndoDefaults.defaultSeconds

    var body: some View {
        VStack(spacing: SettingsWindowLayout.sectionGap) {
            SettingsGroup(SettingsWindowText.displaysGroup) {
                PreferenceToggle(.includePrimaryScreen) { settings.controller.includePrimaryScreen = $0 }
                Divider()
                PreferenceToggle(.openOnClickedDisplay, apply: settings.setMoveEnabled)
                Divider()
                PreferenceToggle(.keepWindowsClearOfDock)
            }
            SettingsGroup(SettingsWindowText.windowsGroup) {
                PreferenceToggle(.showWindowPreviews) { settings.previews.enabled = $0 }
            }
            SettingsGroup("跨屏移动") {
                SettingsToggle("允许撤销跨屏移动", detail: "DockEcho 移动窗口后，可从提示或菜单栏撤销最近一次移动。",
                               isOn: $undoEnabled)
                Divider()
                SettingsRow("撤销时限") {
                    Picker("撤销时限", selection: Binding(get: { MoveUndoDefaults.validated(undoSeconds) },
                                                         set: { undoSeconds = $0 })) {
                        ForEach(MoveUndoDefaults.seconds, id: \.self) { seconds in
                            Text("\(seconds) 秒").tag(seconds)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .disabled(!undoEnabled)
                }
            }
        }
    }
}

private struct PreferenceToggle: View {
    let preference: GeneralPreference
    @AppStorage private var isOn: Bool

    // Reuse the menu's setters for live changes, without running side effects merely on appearance.
    let apply: ((Bool) -> Void)?

    init(_ preference: GeneralPreference, apply: ((Bool) -> Void)? = nil) {
        self.apply = apply
        self.preference = preference
        _isOn = AppStorage(wrappedValue: preference.defaultValue, preference.key)
    }

    var body: some View {
        SettingsToggle(preference.title, detail: preference.detail, isOn: Binding(get: { isOn }, set: apply ?? { isOn = $0 }))
    }
}
