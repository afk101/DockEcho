import SwiftUI

/// Embed this group in the settings page's existing scroll view.
struct FileTraySettings: View {
    @AppStorage(FileTrayConstants.openWithDropKey) private var openFiles = FileTrayConstants.openWithDropDefault
    @AppStorage(FileTrayConstants.enabledKey) private var enabled = FileTrayConstants.enabledDefault

    var body: some View {
        SettingsGroup("文件拖放") {
            SettingsToggle("拖到应用图标打开",
                           detail: "用副本上的指定应用打开文件或文件夹。终端和 iTerm2 只接收文件夹。",
                           isOn: $openFiles)
            Divider()
            SettingsToggle("在副本中显示文件暂存",
                           detail: "各屏幕共用一份暂存列表。拖出时只复制，退出 DockEcho 后列表清空。",
                           isOn: $enabled)
        }
    }
}
