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
            ShortcutSettingsGroup(shortcuts: shortcuts)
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
        if shortcuts.recording == command { return "请按组合键，或按 Esc 取消。" }
        return shortcuts.feedback[command]
    }
}
