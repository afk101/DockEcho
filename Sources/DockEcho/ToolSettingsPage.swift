import SwiftUI

/// The settings host provides the page title, margins and scrolling.
struct ToolSettingsPage: View {
    @AppStorage(ToolPreferences.enabledKey) private var enabled = ToolPreferences.enabled
    @AppStorage(ToolPreferences.clockKey) private var clock = ToolPreferences.showsClock
    @AppStorage(ToolPreferences.secondsKey) private var seconds = ToolPreferences.showsSeconds

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsWindowLayout.sectionGap) {
            SettingsGroup {
                SettingsToggle("启用小工具", detail: "右键点按程序坞副本中的访达，选择“小工具…”。", isOn: $enabled)
            }
            SettingsGroup("时钟") {
                SettingsToggle("显示本地时间", detail: "跟随系统日期、时区和时间格式。", isOn: $clock)
                Divider()
                SettingsToggle("显示秒数", isOn: $seconds).disabled(!clock)
            }
        }
    }
}
