import SwiftUI

extension UserDefaults {
    var canUseShiftTray: Bool {
        fileTrayAvailable && (object(forKey: FileTrayConstants.shiftKey) as? Bool ?? FileTrayConstants.shiftDefault)
    }

    var canUseTrayClipboard: Bool {
        fileTrayAvailable && (object(forKey: FileTrayConstants.clipboardKey) as? Bool ?? FileTrayConstants.clipboardDefault)
    }

    var canPreviewFromTray: Bool {
        fileTrayAvailable && (object(forKey: TrayPreviewDefaults.enabledKey) as? Bool ?? TrayPreviewDefaults.enabled)
    }

    var trayPreviewSelectionOnly: Bool {
        object(forKey: TrayPreviewDefaults.selectionOnlyKey) as? Bool ?? TrayPreviewDefaults.selectionOnly
    }
}

/// Embed this group in the settings page's existing scroll view.
struct FileTraySettings: View {
    @AppStorage(FileTrayConstants.openWithDropKey) private var openFiles = FileTrayConstants.openWithDropDefault
    @AppStorage(FileTrayConstants.enabledKey) private var enabled = FileTrayConstants.enabledDefault
    @AppStorage(FileTrayConstants.shiftKey) private var shift = FileTrayConstants.shiftDefault
    @AppStorage(FileTrayConstants.clipboardKey) private var clipboard = FileTrayConstants.clipboardDefault
    @AppStorage(TrayPreviewDefaults.enabledKey) private var preview = TrayPreviewDefaults.enabled
    @AppStorage(TrayPreviewDefaults.selectionOnlyKey) private var selectionOnly = TrayPreviewDefaults.selectionOnly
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
            Divider()
            SettingsToggle("空格预览",
                           detail: "在暂存列表中按空格查看本地图片和 PDF。再按空格或 Esc 返回原选区。",
                           isOn: $preview)
                .disabled(!enabled)
            Divider()
            SettingsToggle("仅浏览所选",
                           detail: "多选时，↑↓ 只切换选中的文件。关闭后可浏览整个暂存列表。",
                           isOn: $selectionOnly)
                .disabled(!enabled || !preview)
            Divider()
            SettingsRow(FileTrayConstants.shiftTitle, detail: FileTrayConstants.shiftDetail) {
                SettingsSwitch(title: FileTrayConstants.shiftTitle, detail: FileTrayConstants.shiftDetail,
                               isOn: $shift).fixedSize()
            }
            .disabled(!enabled)
            Divider()
            SettingsRow(FileTrayConstants.clipboardTitle, detail: FileTrayConstants.clipboardDetail) {
                SettingsSwitch(title: FileTrayConstants.clipboardTitle, detail: FileTrayConstants.clipboardDetail,
                               isOn: $clipboard).fixedSize()
            }
            .disabled(!enabled)
        }
    }
}
