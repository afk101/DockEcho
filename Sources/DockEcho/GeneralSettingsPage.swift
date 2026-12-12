import SwiftUI

struct GeneralSettingsPage: View {
    @AppStorage(GeneralPreferenceKey.includePrimaryScreen) private var includePrimary = false
    @AppStorage(GeneralPreferenceKey.openOnClickedDisplay) private var openHere = false
    @AppStorage(GeneralPreferenceKey.keepWindowsClearOfDock) private var keepClear = true
    @AppStorage(GeneralPreferenceKey.showWindowPreviews) private var previews = true

    var body: some View {
        VStack(spacing: SettingsWindowLayout.sectionGap) {
            SettingsGroup("多屏协作") {
                SettingsToggle("在系统程序坞所在屏幕也显示副本",
                               detail: "让这块屏幕也能使用 DockEcho 的图标操作。", isOn: $includePrimary)
                Divider()
                SettingsToggle("在点击图标的屏幕打开应用",
                               detail: "优先显示本屏窗口。本屏没有窗口时，将主窗口移过来。", isOn: $openHere)
                Divider()
                SettingsToggle("为程序坞留出空间",
                               detail: "自动调整贴边窗口，防止底部或侧边的内容被遮挡。", isOn: $keepClear)
            }
            SettingsGroup("窗口") {
                SettingsToggle("显示窗口预览",
                               detail: "将指针停在系统程序坞或副本的应用图标上，查看打开的窗口。", isOn: $previews)
            }
        }
    }
}
