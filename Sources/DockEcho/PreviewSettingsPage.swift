import SwiftUI

/// Embed in the settings window's scrolling detail column with the live controller's preferences.
struct PreviewSettingsPage: View {
    @ObservedObject var preferences: PreviewPreferences

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsWindowLayout.sectionGap) {
            SettingsGroup {
                SettingsToggle("显示窗口预览", detail: "指向程序坞中的应用图标时显示。", isOn: $preferences.enabled)
                Divider()
                SettingsRow("显示延迟") {
                    Picker("显示延迟", selection: $preferences.delay) {
                        ForEach(PreviewDefaults.delays, id: \.self) { delay in
                            Text(delay == 0 ? "立即" : "\(delay.formatted()) 秒").tag(delay)
                        }
                    }
                    .disabled(!preferences.enabled)
                }
                Divider()
                SettingsToggle("只有一个窗口时跳过", isOn: $preferences.skipSingle)
                    .disabled(!preferences.enabled)
            }
            presentation.disabled(!preferences.enabled)
            crossDisplayActions.disabled(!preferences.enabled)
            SettingsGroup(WindowPinDefaults.title) {
                SettingsToggle("启用固定窗口",
                    detail: "在预览中右键固定，最多 \(WindowPinDefaults.capacity) 扇。关闭功能、切换桌面或退出会清空窗口和临时别名。",
                    isOn: $preferences.windowPinsEnabled)
                Divider()
                SettingsToggle("在副本中显示固定窗口",
                    detail: "隐藏图标后，仍可从菜单栏在原屏打开。",
                    isOn: $preferences.windowPinsOnCopies)
                    .disabled(!preferences.windowPinsEnabled)
            }
            SettingsGroup("双窗并排") {
                SettingsToggle("启用双窗并排",
                    detail: "右键点按预览，将所选窗口与当前窗口左右或上下排列。两扇窗口都要在本屏，且能移动和调整大小。",
                    isOn: $preferences.pairEnabled)
                Divider()
                SettingsRow(PreviewDefaults.pairSideTitle) {
                    Picker(PreviewDefaults.pairSideTitle, selection: $preferences.pairSide) {
                        ForEach(PairSide.allCases, id: \.self) { side in
                            Text(side.label(for: preferences.pairRatio)).tag(side)
                        }
                    }
                    .disabled(!preferences.pairEnabled)
                }
                Divider()
                SettingsRow(PreviewDefaults.pairRatioTitle) {
                    Picker(PreviewDefaults.pairRatioTitle, selection: $preferences.pairRatio) {
                        ForEach(PairRatio.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                    .accessibilityLabel(PreviewDefaults.pairRatioTitle)
                    .accessibilityHint(PreviewDefaults.pairRatioHelp)
                }
                .disabled(!preferences.pairEnabled)
                Text(PreviewDefaults.pairRatioHelp)
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, SettingsWindowLayout.rowSpacing)
            }
            .disabled(!preferences.enabled)
        }
        .pickerStyle(.menu)
        .labelsHidden()
    }

    private var presentation: some View {
        SettingsGroup("显示方式") {
            SettingsRow(PreviewDefaults.scopeTitle, detail: "本屏指触发预览的那块屏幕。") {
                Picker(PreviewDefaults.scopeTitle, selection: $preferences.scope) {
                    ForEach(PreviewScope.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .fixedSize()
                .accessibilityLabel("窗口预览范围")
            }
            Divider()
            SettingsRow("布局", detail: "自动模式在窗口多或空间不足时改用标题列表。") {
                Picker("布局", selection: $preferences.mode) {
                    ForEach(PreviewMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            }
            Divider()
            SettingsRow("缩略图大小") {
                Picker("缩略图大小", selection: $preferences.size) {
                    ForEach(PreviewSize.allCases, id: \.self) { size in
                        Text("\(size.title) · \(size.rawValue) 点").tag(size)
                    }
                }
            }
            .disabled(preferences.mode == .list)
            Divider()
            SettingsRow("组内排序", detail: "显示全部屏幕时，本屏的窗口排在前面。") {
                Picker("组内排序", selection: $preferences.sort) {
                    ForEach(PreviewSort.allCases, id: \.self) { Text($0.label).tag($0) }
                }
            }
            Divider()
            SettingsToggle(PreviewDefaults.minimizedLastTitle,
                detail: "只调整每块屏幕内的顺序。下次打开悬停预览时生效。",
                isOn: $preferences.minimizedLast)
            Divider()
            SettingsToggle("悬停放大", detail: "指向窗口可查看大图。需要屏幕录制权限。", isOn: $preferences.magnify)
            Divider()
            SettingsToggle(PreviewDefaults.refreshZoomTitle,
                detail: "仅更新指针下的窗口，移开即停。需要 macOS 14 或更高版本，并遵循预览隐私设置。",
                isOn: $preferences.refreshZoom)
                .disabled(!preferences.magnify)
            Divider()
            SettingsRow(PreviewDefaults.zoomRateTitle) {
                Picker(PreviewDefaults.zoomRateTitle, selection: $preferences.zoomRefreshRate) {
                    ForEach(PreviewRefreshRate.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .fixedSize()
                .accessibilityLabel(PreviewDefaults.zoomRateTitle)
            }
            .disabled(!preferences.magnify || !preferences.refreshZoom)
            Divider()
            minimizeButton
        }
    }

    private var minimizeButton: some View {
        VStack(alignment: .leading, spacing: SettingsWindowLayout.labelGap) {
            HStack(spacing: SettingsWindowLayout.controlGap) {
                SettingsButton(title: PreviewDefaults.minimizeTitle, checked: preferences.minimizeEnabled) {
                    preferences.minimizeEnabled.toggle()
                }.fixedSize()
                Spacer(minLength: 0)
                Picker("按钮显示方式", selection: $preferences.minimizeVisibility) {
                    Text("悬停显示").tag(PreviewMinimizeVisibility.hover)
                    Text("常显").tag(PreviewMinimizeVisibility.always)
                }
                .settingsSearchTarget("minimize-style")
                .disabled(!preferences.minimizeEnabled)
                .accessibilityLabel("最小化／还原按钮显示方式")
            }
            Text("在缩略图或标题列表中操作单扇窗口。还原时留在原屏。")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, SettingsWindowLayout.rowSpacing)
    }

    private var crossDisplayActions: some View {
        let alternate = preferences.originalFirst ? PreviewDefaults.moveHere : PreviewDefaults.switchInPlace
        let hint = "按住 Option 单击可\(alternate)。"
        return SettingsGroup(PreviewDefaults.crossDisplaySection) {
            SettingsToggle(PreviewDefaults.crossDisplayActionsTitle,
                detail: preferences.scope == .local ? "范围设为“仅本屏”时，不显示其他屏幕的窗口。"
                    : "悬停时标出单击结果，另一个动作可直接点按。",
                isOn: $preferences.showCrossDisplayActions)
            Divider()
            SettingsRow(PreviewDefaults.clickTitle, detail: hint) {
                Picker(PreviewDefaults.clickTitle, selection: $preferences.originalFirst) {
                    Text(PreviewDefaults.moveHere).tag(false)
                    Text(PreviewDefaults.switchInPlace).tag(true)
                }
                .pickerStyle(.segmented)
                .fixedSize()
                .accessibilityHint(hint)
            }
        }
    }
}
