import SwiftUI

/// The host owns navigation, margins, scrolling and the defaults domain.
struct AppShortcutSettingsPage: View {
    @AppStorage(AppShortcutConstants.enabledKey) private var enabled = AppShortcutConstants.enabledDefault
    @AppStorage(AppShortcutConstants.profilesKey) private var profiles = AppShortcutConstants.profilesDefault

    var body: some View {
        SettingsGroup(AppShortcutSettingsText.title) {
            SettingsToggle(AppShortcutSettingsText.enabled, detail: AppShortcutSettingsText.enabledDetail,
                           isOn: $enabled)
            Divider()
            SettingsToggle(AppShortcutSettingsText.profiles, detail: AppShortcutSettingsText.profilesDetail,
                           isOn: $profiles)
                .disabled(!enabled)
        }
    }
}
