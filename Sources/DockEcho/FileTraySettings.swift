import SwiftUI

/// Embed this group in the settings page's existing scroll view.
struct FileTraySettings: View {
    @AppStorage(FileTrayConstants.openWithDropKey) private var openFiles = FileTrayConstants.openWithDropDefault
    @AppStorage(FileTrayConstants.enabledKey) private var enabled = FileTrayConstants.enabledDefault
    @AppStorage(DragWindowDefaults.enabled) private var reveal = DragWindowDefaults.enabledByDefault
    @AppStorage(DragWindowDefaults.delay) private var delay = DragWindowDefaults.defaultDelay

    var body: some View {
        SettingsGroup("文件拖放") {
            SettingsToggle("拖到应用图标打开",
                           detail: "在副本图标上松手，用该应用打开文件或文件夹。终端和 iTerm2 只接收文件夹。",
                           isOn: $openFiles)
            Divider()
            SettingsToggle("拖动悬停唤窗",
                           detail: "拖着文件，先停在副本图标上，再停在本屏窗口标题上。列表不收文件，请继续拖到窗口里再松手。",
                           isOn: $reveal)
            Divider()
            SettingsRow("每次停留", detail: "唤窗需要辅助功能权限，遵守预览隐私设置。") {
                Picker("每次停留", selection: $delay) {
                    ForEach(DragWindowDefaults.delays, id: \.self) { seconds in
                        Text("\(seconds.formatted()) 秒").tag(seconds)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .disabled(!reveal)
            }
            Divider()
            SettingsToggle("在副本中显示文件暂存",
                           detail: "各屏幕共用一份暂存列表。拖出时只复制，退出 DockEcho 后列表清空。",
                           isOn: $enabled)
        }
    }
}
