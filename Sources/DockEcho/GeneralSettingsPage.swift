import SwiftUI

@MainActor
struct GeneralSettingsPage: View {
    let settings: DockEchoSettings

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
