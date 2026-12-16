import SwiftUI

/// Place below the existing quantity editor. The host supplies scrolling, margins and the defaults domain.
struct ProjectMenuSettingsPage: View {
    @AppStorage(ProjectMenuPreference.pinningKey) private var pinning = ProjectMenuPreference.pinningDefault
    @AppStorage(ProjectQuickPickDefaults.enabled) private var quickPick = false
    @AppStorage(ProjectQuickPickDefaults.nameOnly) private var nameOnly = false
    @AppStorage(ProjectQuickPickDefaults.newWindow) private var newWindow = ProjectQuickPickDefaults.newWindowByDefault

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsWindowLayout.sectionGap) {
            VStack(alignment: .leading, spacing: SettingsWindowLayout.iconGap) {
                SettingsGroup(ProjectMenuSettingsText.recent) {
                    ForEach(ProjectMenuPreference.recentOptions) { option in
                        if option.id != ProjectMenuPreference.recentOptions.first?.id { Divider() }
                        ProjectRecentToggle(option)
                    }
                }
                Text(ProjectMenuSettingsText.limitHint)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            SettingsGroup(ProjectMenuSettingsText.pins) {
                SettingsToggle(ProjectMenuSettingsText.pinTitle, detail: ProjectMenuSettingsText.pinDetail,
                               isOn: $pinning)
            }
            SettingsGroup("项目查找") {
                SettingsButton(title: "在副本右键菜单中显示“\(ProjectQuickPickDefaults.menuTitle)”", checked: quickPick) {
                    quickPick.toggle()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, SettingsWindowLayout.rowSpacing)
                Divider()
                SettingsRow("匹配范围", detail: "只查找该应用菜单中的固定项和最近项目。") {
                    Picker("匹配范围", selection: $nameOnly) {
                        Text("名称和路径").tag(false)
                        Text("仅名称").tag(true)
                    }
                    .labelsHidden().pickerStyle(.segmented)
                    .fixedSize()
                    .disabled(!quickPick)
                }
                Divider()
                SettingsRow(ProjectQuickPickDefaults.newWindowTitle, detail: ProjectQuickPickDefaults.newWindowDetail) {
                    SettingsSwitch(title: ProjectQuickPickDefaults.newWindowTitle, detail: ProjectQuickPickDefaults.newWindowDetail,
                                   isOn: $newWindow).fixedSize()
                }
                .disabled(!quickPick)
            }
        }
    }
}

private struct ProjectRecentToggle: View {
    let option: ProjectMenuPreference.RecentOption
    @AppStorage private var isOn: Bool

    init(_ option: ProjectMenuPreference.RecentOption) {
        self.option = option
        _isOn = AppStorage(wrappedValue: ProjectMenuPreference.recentDefault(for: option.id),
                           ProjectMenuPreference.recentPrefix + option.id)
    }

    var body: some View {
        SettingsToggle(option.title, detail: option.detail, isOn: $isOn)
    }
}
