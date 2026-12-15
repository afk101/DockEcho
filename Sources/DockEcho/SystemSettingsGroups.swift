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
            IdleSleepSettingsGroup()
            ShortcutSettingsGroup(shortcuts: shortcuts)
        }
    }
}

private struct WindowSearchSettingsGroup: View {
    @AppStorage(WindowSearchDefaults.enabled) private var enabled = WindowSearchDefaults.enabledByDefault
    @AppStorage(WindowSearchDefaults.frontOnly) private var frontOnly = WindowSearchDefaults.frontOnlyByDefault
    @AppStorage(WindowSearchDefaults.rankMatches) private var rank = WindowSearchDefaults.rankByDefault
    @AppStorage(WindowSearchDefaults.highlightMatches) private var highlight = WindowSearchDefaults.highlightByDefault
    @AppStorage(WindowSearchDefaults.location) private var location = WindowSearchLocationMode.off
    @AppStorage(WindowSearchDefaults.moveHere) private var moveHere = WindowSearchDefaults.moveHereByDefault
    @AppStorage(WindowSearchDefaults.minimize) private var minimize = WindowSearchDefaults.minimizeByDefault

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
            Divider()
            SettingsToggle(WindowSearchDefaults.rankTitle, detail: WindowSearchDefaults.rankHelp, isOn: $rank)
                .disabled(!enabled)
            Divider()
            SettingsToggle(WindowSearchDefaults.highlightTitle, detail: WindowSearchDefaults.highlightHelp, isOn: $highlight)
                .disabled(!enabled)
            Divider()
            SettingsRow(WindowSearchDefaults.locationTitle, detail: WindowSearchDefaults.locationHelp) {
                Picker(WindowSearchDefaults.locationTitle, selection: $location) {
                    ForEach(WindowSearchLocationMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
                .disabled(!enabled)
                .accessibilityHint(WindowSearchDefaults.locationHelp)
            }
            Divider()
            SettingsToggle(WindowSearchDefaults.moveTitle, detail: WindowSearchDefaults.moveHelp, isOn: $moveHere)
                .disabled(!enabled)
            Divider()
            SettingsToggle(WindowSearchDefaults.minimizeTitle, detail: WindowSearchDefaults.minimizeHelp, isOn: $minimize)
                .disabled(!enabled)
        }
    }
}

struct IdleSleepSettingsGroup: View {
    @AppStorage(IdleSleepDefaults.enabled) private var enabled = IdleSleepDefaults.enabledByDefault
    @AppStorage(IdleSleepDefaults.duration) private var minutes = IdleSleepDefaults.defaultMinutes

    var body: some View {
        SettingsGroup("睡眠") {
            SettingsToggle("在菜单栏显示“\(IdleSleepDefaults.title)”",
                           detail: "从菜单栏手动开始，防止 Mac 因空闲而睡眠。屏幕仍可熄灭和锁定。关闭入口会立即结束。",
                           isOn: $enabled)
            Divider()
            SettingsRow("保持唤醒时长", detail: "更改对下次生效。") {
                Picker("保持唤醒时长", selection: Binding(get: { IdleSleepDefaults.validated(minutes) },
                                                       set: { minutes = $0 })) {
                    ForEach(IdleSleepDefaults.minutes, id: \.self) { value in
                        Text("\(value) 分钟").tag(value)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
                .disabled(!enabled)
            }
        }
    }
}

@MainActor
struct ShortcutSettingsGroup: View {
    private typealias Move = FocusedWindowMoveDefaults
    private typealias Tools = ToolShortcutSettings
    @ObservedObject var shortcuts: DockEchoShortcuts
    @AppStorage(Move.target) private var target = FocusedWindowTarget.next
    @AppStorage(Move.shrink) private var shrink = Move.shrinkByDefault
    @AppStorage(ToolPreferences.shortcutDestinationKey) private var toolDestination = ToolDestination.top
    @AppStorage(ShortcutConstants.chooseKey) private var chooseWindow = ShortcutConstants.chooseByDefault

    var body: some View {
        SettingsGroup("全局快捷键") {
            row(.toggleCopies)
            Divider()
            recordedRow(.browseCopy, key: ShortcutConstants.browseKey)
                .environment(\.settingsSearchPage, nil)
            Divider()
            SettingsToggle(ShortcutConstants.chooseTitle, detail: ShortcutConstants.chooseHelp, isOn: $chooseWindow)
            Divider()
            recordedRow(.enablePresentationProtection, key: ShortcutConstants.presentationShortcutKey)
                .environment(\.settingsSearchPage, nil)
            Divider()
            row(.openFileTray)
            Divider()
            row(.openWindowSearch)
            Divider()
            // A recorded shortcut has two sibling views, but only one search target.
            VStack(alignment: .leading, spacing: 0) {
                row(.openWindowPins)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(ShortcutConstants.windowPinShortcutID)
            .environment(\.settingsSearchPage, nil)
            .background {
                // 录制后两行一起高亮。关闭固定窗口时仍可删除，但搜索应指向启用开关。
                SettingsSearchTarget(key: "window-pin-shortcut")
                    .padding(.horizontal, -SettingsSearchStyle.inset)
                    .disabled(!shortcuts.canRecord(.openWindowPins))
            }
            Divider()
            recordedRow(.cycleSameScreen, key: ShortcutConstants.cycleKey)
                .environment(\.settingsSearchPage, nil)
            Divider()
            recordedRow(.previousWindow, key: ShortcutConstants.previousKey)
                .environment(\.settingsSearchPage, nil)
            Divider()
            focusedWindowSettings
            Divider()
            directionRows(title: ShortcutConstants.focusGroup, help: ShortcutConstants.focusHelp,
                          action: \.focusAction, key: \.focusSearchKey)
                .environment(\.settingsSearchPage, nil)
            Divider()
            toolSettings
            Divider()
            Text(ShortcutConstants.recordingHint + "录制时按 Esc 取消。")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, SettingsWindowLayout.rowSpacing)
            Divider()
            SettingsRow("本屏固定应用", detail: pinDetail) {
                Picker("本屏固定应用", selection: Binding(get: { shortcuts.pinModifiers }, set: shortcuts.setPinModifiers)) {
                    Text("关闭").tag(UInt32?.none)
                    ForEach(ShortcutConstants.pinModifierChoices, id: \.self) { mask in
                        Text(ShortcutKey.modifierLabel(mask) + " + 1–9").tag(Optional(mask))
                    }
                }
                .labelsHidden()
                .fixedSize()
                .disabled(!shortcuts.pinsAvailable || shortcuts.recording != nil)
            }
        }
        .onDisappear(perform: shortcuts.cancelRecording)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            shortcuts.cancelRecording()
        }
    }

    private func recordedRow(_ command: ShortcutAction, key: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            row(command)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(SettingsSearchStyle.prefix + key)
        .background {
            SettingsSearchTarget(key: key)
                .padding(.horizontal, -SettingsSearchStyle.inset)
                .disabled(!shortcuts.canRecord(command))
        }
    }

    private var toolSettings: some View {
        VStack(alignment: .leading, spacing: 0) {
            recordedRow(.openTools, key: Tools.shortcutKey)
            VStack(alignment: .leading, spacing: 0) {
                Divider()
                SettingsRow(Tools.destinationTitle, detail: Tools.destinationHelp) {
                    Picker(Tools.destinationLabel, selection: $toolDestination) {
                        ForEach(ToolDestination.allCases, id: \.self) { choice in
                            Text(choice.title).tag(choice)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityHint(Tools.destinationHelp)
                }
                .settingsSearchTarget(Tools.destinationKey)
            }
            .padding(.leading, SettingsWindowLayout.rowInset)
            .disabled(!shortcuts.canRecord(.openTools) || shortcuts.recording != nil)
        }
        .environment(\.settingsSearchPage, nil)
    }

    private var focusedWindowSettings: some View {
        VStack(alignment: .leading, spacing: 0) {
            recordedRow(.moveFocusedWindow, key: Move.shortcutKey)
            VStack(alignment: .leading, spacing: 0) {
                Divider()
                SettingsRow(Move.targetTitle, detail: target == .next ? Move.nextHelp : Move.pointerHelp) {
                    Picker(Move.targetLabel, selection: $target) {
                        Text("下一屏").tag(FocusedWindowTarget.next)
                        Text("指针所在屏").tag(FocusedWindowTarget.pointer)
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                }
                .settingsSearchTarget(Move.targetKey)
                Divider()
                SettingsRow(Move.fitTitle) {
                    Picker(Move.fitLabel, selection: $shrink) {
                        Text("跳过").tag(false)
                        Text("必要时缩小").tag(true)
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                }
                .settingsSearchTarget(Move.fitKey)
            }
            .padding(.leading, SettingsWindowLayout.rowInset)
            .disabled(shortcuts.recording != nil)
            Divider()
            directionRows(title: Move.directionTitle, help: Move.directionHelp, action: \.action, key: \.searchKey)
                .padding(.leading, SettingsWindowLayout.rowInset)
        }
        .environment(\.settingsSearchPage, nil)
    }

    private func directionRows(title: String, help: String, action: KeyPath<WindowMoveDirection, ShortcutAction>,
                               key: KeyPath<WindowMoveDirection, String>) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: SettingsWindowLayout.labelGap) {
                Text(title).fontWeight(.medium).accessibilityAddTraits(.isHeader)
                Text(help).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, SettingsWindowLayout.rowSpacing)
            ForEach(WindowMoveDirection.allCases, id: \.self) { direction in
                if direction != .left { Divider() }
                recordedRow(direction[keyPath: action], key: direction[keyPath: key])
            }
        }
    }

    private var pinDetail: String {
        guard shortcuts.pinsAvailable else { return "需在“显示器与外观”启用固定工具集。演示保护期间暂停。" }
        return shortcuts.pinFeedback ?? "按指针所在屏的工具集顺序打开应用。失效项仍占原编号。"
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
        if shortcuts.recording == command { return "请按组合键，或按 Esc 取消。" }
        // Even when a feature is paused, the user can still try to delete its shortcut.
        if let feedback = shortcuts.feedback[command] { return feedback }
        if command == .browseCopy {
            return shortcuts.canRecord(command) ? ShortcutConstants.browseHelp : ShortcutConstants.browsePaused
        }
        if command == .cycleSameScreen {
            return shortcuts.canRecord(command) ? ShortcutConstants.cycleHelp : Move.pausedHelp
        }
        if command == .previousWindow {
            return shortcuts.canRecord(command) ? ShortcutConstants.previousHelp : Move.pausedHelp
        }
        if command == .enablePresentationProtection { return ShortcutConstants.presentationShortcutHelp }
        if command == .openFileTray && !shortcuts.trayEnabled {
            return shortcuts.choices[command] == nil ? "请先开启文件暂存。" : "文件暂存已关闭，保留原快捷键。"
        }
        if command == .openWindowSearch && !shortcuts.searchEnabled {
            return shortcuts.choices[command] == nil ? "请先启用窗口搜索。" : "窗口搜索已关闭，保留原快捷键。"
        }
        if command == .openWindowPins && !shortcuts.canRecord(command) {
            return "需在“窗口预览”启用固定窗口。演示保护期间暂停，保留快捷键。"
        }
        if !shortcuts.canRecord(command) &&
            (command == .moveFocusedWindow || WindowMoveDirection.allCases.contains {
                $0.action == command || $0.focusAction == command
            }) {
            return Move.pausedHelp
        }
        if command == .openTools && !shortcuts.canRecord(command) { return Tools.pausedHelp }
        if command == .moveFocusedWindow { return Move.help }
        if command == .openTools { return Tools.help }
        return command == .openWindowPins ? "在指针所在屏打开列表，按回车在原屏唤起窗口。" : nil
    }
}
