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

/// Independent of the presets and browser profile list.
struct MenuSearchSettingsGroup: View {
    @AppStorage(MenuSearchDefaults.enabled) private var enabled = MenuSearchDefaults.enabledByDefault

    var body: some View {
        SettingsGroup("菜单命令") {
            SettingsToggle("启用菜单搜索",
                           detail: "从菜单栏查前台应用，或右键副本中的运行应用。只显示常用菜单的路径、快捷键和状态，不执行命令。需要辅助功能权限。",
                           isOn: $enabled)
        }
    }
}
