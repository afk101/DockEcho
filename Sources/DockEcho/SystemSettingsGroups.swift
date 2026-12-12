import SwiftUI

/// Embed in the settings detail scroll view. The application, not this page, owns the shortcut lifetime.
@MainActor
struct SystemSettingsGroups: View {
    let login: LoginItemSettings
    let updates: ReleaseSettings
    let shortcuts: DockEchoShortcuts

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsWindowLayout.sectionGap) {
            LoginItemSettingsGroup(login: login)
            ReleaseSettingsGroup(updates: updates)
            WindowSearchSettingsGroup()
            ShortcutSettingsGroup(shortcuts: shortcuts)
        }
    }
}

private struct WindowSearchSettingsGroup: View {
    @AppStorage(WindowSearchDefaults.enabled) private var enabled = WindowSearchDefaults.enabledByDefault
    @AppStorage(WindowSearchDefaults.frontOnly) private var frontOnly = WindowSearchDefaults.frontOnlyByDefault

    var body: some View {
        SettingsGroup("窗口搜索") {
            SettingsToggle("启用窗口搜索", detail: "从菜单栏或快捷键查找当前桌面的窗口。回车在原屏打开，遵守预览隐私设置。",
                           isOn: $enabled)
            Divider()
            SettingsRow("搜索范围") {
                Picker("搜索范围", selection: $frontOnly) {
                    Text("全部应用").tag(false)
                    Text("仅前台应用").tag(true)
                }
                .labelsHidden()
                .fixedSize()
                .disabled(!enabled)
            }
        }
    }
}

@MainActor
struct ShortcutSettingsGroup: View {
    @ObservedObject var shortcuts: DockEchoShortcuts

    var body: some View {
        SettingsGroup("全局快捷键") {
            row(.toggleCopies)
            Divider()
            row(.openFileTray)
            Divider()
            row(.openWindowSearch)
            Divider()
            Text(ShortcutConstants.recordingHint + "录制时按 Esc 取消。")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, SettingsWindowLayout.rowSpacing)
        }
        .onDisappear(perform: shortcuts.cancelRecording)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            shortcuts.cancelRecording()
        }
    }

    @ViewBuilder private func row(_ command: ShortcutAction) -> some View {
        let available = shortcuts.canRecord(command)
        if let choice = shortcuts.choices[command] {
            SettingsToggle(command.title, detail: detail(command), isOn: Binding(
                get: { shortcuts.choices[command]?.enabled == true },
                set: { shortcuts.setEnabled($0, for: command) }
            ))
            .disabled(!available || shortcuts.recording != nil)
            HStack(spacing: SettingsWindowLayout.iconGap) {
                Text(choice.key.label).font(.body.weight(.medium))
                Spacer()
                if available { ShortcutRecorder(command: command, shortcuts: shortcuts).fixedSize() }
                Button("删除") { shortcuts.delete(command) }
                    .accessibilityLabel("删除“\(command.title)”快捷键")
            }
            .padding(.bottom, SettingsWindowLayout.rowSpacing)
        } else {
            SettingsRow(command.title, detail: detail(command)) {
                if available { ShortcutRecorder(command: command, shortcuts: shortcuts).fixedSize() }
            }
        }
    }

    private func detail(_ command: ShortcutAction) -> String? {
        if command == .openFileTray && !shortcuts.trayEnabled {
            return shortcuts.choices[command] == nil ? "请先开启文件暂存。" : "文件暂存已关闭，保留原快捷键。"
        }
        if command == .openWindowSearch && !shortcuts.searchEnabled {
            return shortcuts.choices[command] == nil ? "请先启用窗口搜索。" : "窗口搜索已关闭，保留原快捷键。"
        }
        if shortcuts.recording == command { return "请按组合键，或按 Esc 取消。" }
        return shortcuts.feedback[command]
    }
}
