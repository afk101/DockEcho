import SwiftUI

struct GeneralSettingsPage: View {
    var body: some View {
        VStack(spacing: SettingsWindowLayout.sectionGap) {
            SettingsGroup(SettingsWindowText.displaysGroup) {
                PreferenceToggle(.includePrimaryScreen)
                Divider()
                PreferenceToggle(.openOnClickedDisplay)
                Divider()
                PreferenceToggle(.keepWindowsClearOfDock)
            }
            SettingsGroup(SettingsWindowText.windowsGroup) {
                PreferenceToggle(.showWindowPreviews)
            }
        }
    }
}

private struct PreferenceToggle: View {
    let preference: GeneralPreference
    @AppStorage private var isOn: Bool

    init(_ preference: GeneralPreference) {
        self.preference = preference
        _isOn = AppStorage(wrappedValue: preference.defaultValue, preference.key)
    }

    var body: some View {
        SettingsToggle(preference.title, detail: preference.detail, isOn: $isOn)
    }
}
