import SwiftUI

/// The settings host provides the page title, margins and scrolling.
struct ToolSettingsPage: View {
    @AppStorage(ToolPreferences.enabledKey) private var enabled = ToolPreferences.enabled
    @AppStorage(ToolPreferences.launcherKey) private var launcher = ToolPreferences.showsLauncher
    @AppStorage(ToolPreferences.musicKey) private var music = ToolPreferences.showsMusic
    @AppStorage(ToolPreferences.audioOutputKey) private var audioOutput = ToolPreferences.showsAudioOutput
    @AppStorage(ToolPreferences.weatherKey) private var weather = ToolPreferences.showsWeather
    @AppStorage(ToolPreferences.clockKey) private var clock = ToolPreferences.showsClock
    @AppStorage(ToolPreferences.secondsKey) private var seconds = ToolPreferences.showsSeconds

    var defaults: UserDefaults = .standard

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsWindowLayout.sectionGap) {
            SettingsGroup {
                SettingsToggle("启用小工具", detail: "从菜单栏或副本中访达的右键菜单选择“小工具…”。", isOn: $enabled)
            }
            SettingsGroup("时钟") {
                SettingsToggle("显示本地时间", detail: "跟随系统日期、时区和时间格式。", isOn: $clock)
                Divider()
                SettingsToggle("显示秒数", isOn: $seconds).disabled(!clock)
            }
            SettingsGroup("按需使用") {
                SettingsToggle("天气", detail: "只在查询时向 Open-Meteo 发送城市名称和所选城市的坐标。不使用定位。", isOn: $weather)
                Divider()
                SettingsToggle("音乐控制", detail: "仅控制已打开的系统“音乐”。第一次操作时可能需要“自动化”权限。", isOn: $music)
                Divider()
                SettingsToggle("声音输出", detail: "打开面板时显示可用设备。点“切换”才会更改系统默认输出。", isOn: $audioOutput)
                Divider()
                SettingsToggle("应用启动器", detail: "只打开你选择的应用，不替换为其他副本。", isOn: $launcher)
            }
            if launcher { LauncherCard(defaults: defaults, editing: true) }
        }
    }
}
